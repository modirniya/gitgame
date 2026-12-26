defmodule GitGameWeb.Turns do
  @moduledoc """
  Reading a game means folding its whole log (ADR-0004), which takes memory and the processor for a moment. So only a
  few requests do it at once, and the rest wait their turn: with one processor that makes nobody slower, and a crowd
  can't use up the server's memory. The next turn goes to whoever's network has the fewest just then, first come first
  among those, and one address, or one network, can only have so many in the line, so a script leaves room for others.
  Sending a pack has a line of its own, so however many are reading, a game under way goes on.

  A process that dies gives its turn back.
  """
  use GenServer
  import Plug.Conn
  alias GitGameWeb.Spending

  # Waiting in a line, in all; and there, waiting or not, from one address and from one network: several classes all
  # asking again at once fit. How many have their turn at once is each line's own (`GitGame.Application`).
  @waiting 1_000
  @from_one 300
  @from_network 400
  @patience :timer.seconds(10)

  @doc "Waits for a turn in `line`: `:ok`, or an error if too many are waiting."
  def enter(conn, line \\ __MODULE__) do
    GenServer.call(line, {:enter, Spending.address(conn), Spending.network(conn)}, @patience)
  catch
    :exit, {:timeout, _} ->
      leave(line)
      busy()
  end

  @doc "Gives the turn back, and the memory it took."
  def leave(line \\ __MODULE__) do
    GenServer.cast(line, {:leave, self()})
    :erlang.garbage_collect()
    :ok
  end

  defp busy, do: {:error, :full, "fatal: too many are asking at once; try again in a moment"}

  @doc """
  A controller's `action/2` that has its turn: until the answer is ready, not until it is sent, so a slow phone holds
  nobody up; and until it fails, if it does.
  """
  def action(conn, controller, line \\ __MODULE__) do
    with :ok <- enter(conn, line) do
      try do
        conn =
          register_before_send(conn, fn conn ->
            leave(line)
            conn
          end)

        apply(controller, Phoenix.Controller.action_name(conn), [conn, conn.params])
      after
        leave(line)
      end
    end
  end

  def child_spec({line, at_once}),
    do: %{id: line, start: {GenServer, :start_link, [__MODULE__, at_once, [name: line]]}}

  # `here`: everyone waiting or having a turn, by pid; `came`: how many have come, which numbers them
  @impl true
  def init(at_once), do: {:ok, %{at_once: at_once, here: %{}, turns: 0, came: 0}}

  @impl true
  def handle_call({:enter, address, network}, {pid, _} = from, state) do
    from_here = Enum.count(state.here, fn {_, p} -> p.address == address end)
    from_near = Enum.count(state.here, fn {_, p} -> p.network == network end)

    cond do
      from_here >= @from_one or from_near >= @from_network or
          map_size(state.here) >= state.at_once + @waiting ->
        {:reply, busy(), state}

      true ->
        person = %{
          address: address,
          network: network,
          monitor: Process.monitor(pid),
          from: from,
          came: state.came,
          turn: false
        }

        state = put_in(state.here[pid], person)
        {:noreply, next(%{state | came: state.came + 1})}
    end
  end

  @impl true
  def handle_cast({:leave, pid}, state), do: {:noreply, gone(state, pid)}

  @impl true
  def handle_info({:DOWN, _, :process, pid, _}, state), do: {:noreply, gone(state, pid)}
  # an answer that came after its asker had stopped waiting
  def handle_info(_, state), do: {:noreply, state}

  defp gone(state, pid) do
    case Map.pop(state.here, pid) do
      {nil, _} ->
        state

      {person, here} ->
        Process.demonitor(person.monitor, [:flush])
        next(%{state | here: here, turns: state.turns - if(person.turn, do: 1, else: 0)})
    end
  end

  defp next(%{turns: n, at_once: n} = state), do: state

  defp next(state) do
    {having, waiting} = Enum.split_with(state.here, fn {_, p} -> p.turn end)
    turns = Enum.frequencies_by(having, fn {_, p} -> p.network end)

    case Enum.min_by(waiting, fn {_, p} -> {turns[p.network] || 0, p.came} end, fn -> nil end) do
      nil ->
        state

      {pid, person} ->
        GenServer.reply(person.from, :ok)
        here = Map.put(state.here, pid, %{person | turn: true})
        next(%{state | here: here, turns: state.turns + 1})
    end
  end
end
