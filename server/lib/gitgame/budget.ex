defmodule GitGame.Budget do
  @moduledoc """
  How much of the database anyone may fill. Nothing in it is ever deleted to make room (a game is a record its
  players share), so every write that adds to it is paid for first, in bytes, out of three daily budgets: the
  player's, their address's and their network's (`config :gitgame, :budgets`; `GitGameWeb.Spending` says whose).

  A game pays for its whole life when it is made: its rules, every day it can last, every bot's pack and one pack a
  day from each person. So **a game under way never runs out**: the first pack of a day is always taken, and only
  sending it again, or starting something new, can be refused.

  Above the budgets is a ceiling for everyone together (`config :gitgame, :storage_mb`), against the size the
  database really has, plus all that the games still open may add in the days they have left. At the ceiling nothing
  new is taken, from anyone, and the games under way are played to their end.
  """
  use GenServer
  import Ecto.Query
  require Logger
  alias GitGame.{Counts, Repo, Rules}
  alias GitGame.Games.Record

  @day 24 * 3600
  @kb 1024
  @every :timer.seconds(15)

  # What each thing takes at its largest, with its indexes and the versions of it that Postgres keeps until a vacuum:
  # measured, then rounded up. A game's day is its closing and its jobs; a person's and a bot's are their packs.
  @days 12
  @game 14 * @kb
  @game_day 2 * @kb
  @person_day 2 * @kb
  @bot_day 1 * @kb

  def cost({:game, people, bots}),
    do: @game + @days * day(people, bots)

  def cost({:game, people, bots, _day_length}), do: cost({:game, people, bots})

  def cost(:player), do: 2 * @kb
  def cost(:room), do: 2 * @kb
  def cost(:room_change), do: 1 * @kb
  def cost(:pack_again), do: 2 * @kb
  def cost(:note), do: 10 * @kb
  def cost(:subscription), do: 6 * @kb
  def cost(:address), do: 2 * @kb
  def cost(:mark), do: 1 * @kb

  defp day(people, bots),
    do: @game_day + @person_day * min(people, 5) + @bot_day * min(bots, 5)

  @doc """
  Pays for `what` (`spend/2`) and runs `run`, which stores it. If nothing was stored, because it couldn't be done or
  had been already, the charge is given back: only what is really kept may use up a budget others share.
  """
  def paid(whose, what, run) do
    with :ok <- spend(whose, what) do
      try do
        run.()
      rescue
        # the database refused it; after any other failure, a lost connection too, something may have been kept
        e in [Postgrex.Error, Ecto.ConstraintError] ->
          give_back(whose, what)
          reraise e, __STACKTRACE__
      else
        result ->
          if nothing?(result), do: give_back(whose, what)
          result
      end
    end
  end

  defp nothing?({:ok, :already}), do: true
  defp nothing?(result), do: is_tuple(result) and elem(result, 0) == :error

  defp give_back(whose, what) do
    add_everyone(-cost(what))
    for who <- whose, do: Counts.take(who, cost(what), @day)
  end

  @doc "How many seconds until the budgets start again."
  def renewed_in, do: Counts.left(@day)

  @doc """
  Pays for `what` from the budget of each of `whose`: `{:network, n}`, `{:address, a}`, `{:player, id}`, and the same
  three as `:long_network`, `:long_address` and `:long_player` for a game with 24-hour days.
  """
  def spend(whose, what) do
    bytes = cost(what)

    if add_everyone(bytes) > ceiling() do
      add_everyone(-bytes)
      tell()
      {:error, :full, "fatal: the server has no room for anything new; games under way go on"}
    else
      with {:out, kind} <- pay(whose, bytes) do
        add_everyone(-bytes)
        {:error, :too_much, refusal(kind)}
      end
    end
  end

  defp refusal(kind) when kind in [:long_network, :long_address, :long_player],
    do:
      "fatal: too many games with 24-hour days from here today; shorter games can still start, and games under way go on"

  defp refusal(_), do: "fatal: too much from here today; games under way go on"

  # once an hour is enough for whoever reads the log
  defp tell do
    if Counts.add({:full, nil}, 1, 3600) == 1,
      do: Logger.error("no room for anything new: GitGame.Budget's ceiling is reached")
  end

  # added first and taken back if that was too much, so requests at the same moment can't all fit in what is left; and
  # whoever comes after one who can't pay isn't counted at all
  defp pay([], _bytes), do: :ok

  defp pay([{kind, _} = who | others], bytes) do
    limit = Application.fetch_env!(:gitgame, :budgets)[kind]
    paid = if Counts.add(who, bytes, @day) <= limit, do: pay(others, bytes), else: {:out, kind}
    if paid != :ok, do: Counts.add(who, -bytes, @day)
    paid
  end

  defp ceiling, do: Application.fetch_env!(:gitgame, :storage_mb) * @kb * @kb

  # what the database held at the last measure, with what the open games may add, and what was paid for since
  defp add_everyone(bytes),
    do: :ets.update_counter(__MODULE__, :used, {2, bytes}, {:used, 0})

  @doc false
  def measure do
    before = add_everyone(0)

    %{rows: [[size]]} = Repo.query!("SELECT pg_database_size(current_database())")
    used = size + open_games()
    add_everyone(used - before)

    if used > ceiling() * 3 / 4, do: warn(used)

    used
  end

  # in time to make room, or to allow more, before anyone is refused; once a day
  defp warn(used) do
    if Counts.add({:nearly_full, nil}, 1, @day) == 1,
      do:
        Logger.warning(
          "#{mb(used)} MB used, or promised to open games, of the #{mb(ceiling())} MB GitGame.Budget allows"
        )
  end

  defp mb(bytes), do: round(bytes / @kb / @kb)

  # An open game always has a job waiting to close its day, the last of its jobs. What it has stored is in the
  # database's size; the days from that one on are not, and take three quarters of this at the most.
  defp open_games do
    open =
      from j in Oban.Job,
        where:
          j.worker == "GitGame.Games.CloseDay" and
            j.state in ["scheduled", "available", "executing", "retryable"],
        group_by: fragment("1"),
        select: %{
          id: type(fragment("(?->>'game_id')::uuid", j.args), :binary_id),
          day: max(type(fragment("(?->>'day')::int", j.args), :integer))
        }

    last = Rules.load!().final_day

    Repo.all(
      from r in Record,
        join: o in subquery(open),
        on: o.id == r.id,
        group_by: [fragment("1"), fragment("2"), r.day_length, o.day],
        select:
          {fragment("cardinality(?)", r.seats), fragment("cardinality(?)", r.bots), r.day_length,
           o.day, count()}
    )
    |> Enum.sum_by(fn {seats, bots, length, day, games} ->
      games * max(Map.get(last, length, @days) - day + 1, 1) * day(seats - bots, bots)
    end)
  end

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @impl true
  def init(nil) do
    :ets.new(__MODULE__, [:named_table, :public, :set, write_concurrency: true])
    if Application.get_env(:gitgame, :measure_storage, true), do: send(self(), :measure)
    {:ok, nil}
  end

  @impl true
  def handle_info(:measure, state) do
    try do
      measure()
    rescue
      # the database is away: what was measured last still stands
      e in [DBConnection.ConnectionError, Postgrex.Error] ->
        Logger.warning("storage not measured: #{Exception.message(e)}")
    end

    Process.send_after(self(), :measure, @every)
    {:noreply, state}
  end
end
