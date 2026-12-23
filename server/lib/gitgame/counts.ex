defmodule GitGame.Counts do
  @moduledoc """
  Counts kept in memory for a while: what the rate limits (`GitGameWeb.Plugs.RateLimit`) and the budgets
  (`GitGame.Budget`) add up. Each belongs to a window of time, an hour or a day long, and is forgotten within ten
  minutes of the window's end. They are limits, not game state, so charter decision 8 has nothing to say about them,
  and a restart that forgets them forgives nobody for long.

  The table has a longest length too. Once it is full, whoever isn't in it yet shares one count, `:everyone_else`.
  """
  use GenServer

  @table __MODULE__
  @most 200_000

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "Adds `n` to `key`'s count in the window of `seconds` that is open now: the count after it."
  def add({kind, _who} = key, n, seconds) do
    window = div(System.system_time(:second), seconds)
    row = {key, window}

    row =
      if :ets.member(@table, row) or :ets.info(@table, :size) < @most,
        do: row,
        else: {{kind, :everyone_else}, window}

    :ets.update_counter(@table, row, {2, n}, {row, 0, (window + 1) * seconds})
  end

  @doc "Takes `n` back from `key`'s count, which never falls below nothing."
  def take(key, n, seconds) do
    window = div(System.system_time(:second), seconds)
    if :ets.member(@table, {key, window}), do: take_from({key, window}, n)
    :ok
  end

  defp take_from(row, n), do: :ets.update_counter(@table, row, {2, -n, 0, 0})

  @doc "How many seconds are left of the window of `seconds` that is open now."
  def left(seconds), do: seconds - rem(System.system_time(:second), seconds)

  @impl true
  def init(nil) do
    :ets.new(@table, [:named_table, :public, :set, write_concurrency: true])
    schedule()
    {:ok, nil}
  end

  @impl true
  def handle_info(:sweep, state) do
    :ets.select_delete(@table, [
      {{:_, :_, :"$1"}, [{:"=<", :"$1", System.system_time(:second)}], [true]}
    ])

    schedule()
    {:noreply, state}
  end

  defp schedule, do: Process.send_after(self(), :sweep, :timer.minutes(10))
end
