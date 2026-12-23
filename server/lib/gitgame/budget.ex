defmodule GitGame.Budget do
  @moduledoc """
  How much of the database anyone may fill. Nothing in it is ever deleted to make room (a game is a record its
  players share), so every write that adds to it is paid for first, in bytes, out of three daily budgets: the
  player's, their address's and their network's (`config :gitgame, :budgets`; `GitGameWeb.Spending` says whose).

  A game pays for its whole life when it is made: its rules, every day it can last, every bot's pack and one pack a
  day from each person. So **a game under way never runs out**: the first pack of a day is always taken, and only
  sending it again, or starting something new, can be refused.

  Above the budgets is a ceiling for everyone together (`config :gitgame, :storage_mb`), against the size the
  database really has, plus all that the games still open may add. At the ceiling nothing new is taken, from anyone,
  and the games under way are played to their end.
  """
  use GenServer
  import Ecto.Query
  require Logger
  alias GitGame.{Counts, Repo}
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
    do: @game + @days * (@game_day + @person_day * min(people, 5) + @bot_day * min(bots, 5))

  def cost(:player), do: 2 * @kb
  def cost(:room), do: 2 * @kb
  def cost(:room_change), do: 1 * @kb
  def cost(:pack_again), do: 2 * @kb
  def cost(:note), do: 10 * @kb
  def cost(:subscription), do: 6 * @kb
  def cost(:address), do: 2 * @kb
  def cost(:mark), do: 1 * @kb

  @doc "Pays for `what` from the budget of each of `whose` (`{:network, n}`, `{:address, a}`, `{:player, id}`)."
  def spend(whose, what) do
    bytes = cost(what)

    cond do
      add_everyone(bytes) > ceiling() ->
        add_everyone(-bytes)
        tell()
        {:error, :full, "fatal: the server has no room for anything new; games under way go on"}

      not affordable?(whose, bytes) ->
        add_everyone(-bytes)
        {:error, :too_much, "fatal: too much from here today; games under way go on"}

      true ->
        :ok
    end
  end

  # once an hour is enough for whoever reads the log
  defp tell do
    if Counts.add({:full, nil}, 1, 3600) == 1,
      do: Logger.error("no room for anything new: GitGame.Budget's ceiling is reached")
  end

  # added first and taken back if that was too much, so requests at the same moment can't all fit in what is left; and
  # whoever comes after one who can't pay isn't counted at all
  defp affordable?([], _bytes), do: true

  defp affordable?([{kind, _} = who | others], bytes) do
    limit = Application.fetch_env!(:gitgame, :budgets)[kind]

    if Counts.add(who, bytes, @day) <= limit and affordable?(others, bytes) do
      true
    else
      Counts.add(who, -bytes, @day)
      false
    end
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

    used
  end

  # an open game always has a job waiting to close its day
  defp open_games do
    open =
      from j in Oban.Job,
        where:
          j.worker == "GitGame.Games.CloseDay" and
            j.state in ["scheduled", "available", "executing", "retryable"],
        distinct: true,
        select: %{id: type(fragment("(?->>'game_id')::uuid", j.args), :binary_id)}

    Repo.all(
      from r in Record,
        join: o in subquery(open),
        on: o.id == r.id,
        group_by: [
          fragment("cardinality(?)", r.seats),
          fragment("cardinality(?)", r.bots)
        ],
        select: {fragment("cardinality(?)", r.seats), fragment("cardinality(?)", r.bots), count()}
    )
    |> Enum.sum_by(fn {seats, bots, games} -> games * cost({:game, seats - bots, bots}) end)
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
