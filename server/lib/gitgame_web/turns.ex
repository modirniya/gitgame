defmodule GitGameWeb.Turns do
  @moduledoc """
  Reading a game means folding its whole log (ADR-0004), which takes memory and the processor for a moment. So only a
  few requests do it at once, and the rest wait their turn in order: with one processor that makes nobody slower,
  and a crowd can't use up the server's memory. One address can only have so many in the line, so a script leaves
  room for others.

  A process that dies gives its turn back.
  """
  use GenServer
  import Plug.Conn
  alias GitGameWeb.Spending

  # at once; waiting, in all; and here, waiting or not, from one address: several classes all asking again at once fit
  @at_once 8
  @waiting 1_000
  @from_one 300
  @patience :timer.seconds(10)

  @doc "Waits for a turn: `:ok`, or an error if too many are waiting."
  def enter(conn) do
    GenServer.call(__MODULE__, {:enter, Spending.address(conn)}, @patience)
  catch
    :exit, {:timeout, _} ->
      leave()
      busy()
  end

  @doc "Gives the turn back, and the memory it took."
  def leave do
    GenServer.cast(__MODULE__, {:leave, self()})
    :erlang.garbage_collect()
    :ok
  end

  defp busy, do: {:error, :full, "fatal: too many are asking at once; try again in a moment"}

  @doc """
  A controller's `action/2` that has its turn: until the answer is ready, not until it is sent, so a slow phone holds
  nobody up; and until it fails, if it does.
  """
  def action(conn, controller) do
    with :ok <- enter(conn) do
      try do
        conn =
          register_before_send(conn, fn conn ->
            leave()
            conn
          end)

        apply(controller, Phoenix.Controller.action_name(conn), [conn, conn.params])
      after
        leave()
      end
    end
  end

  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  # `here`: everyone waiting or having a turn, by pid; `line`: who waits, first come first
  @impl true
  def init(nil), do: {:ok, %{here: %{}, turns: 0, line: :queue.new()}}

  @impl true
  def handle_call({:enter, address}, {pid, _} = from, state) do
    from_here = Enum.count(state.here, fn {_, p} -> p.address == address end)

    cond do
      from_here >= @from_one or map_size(state.here) >= @at_once + @waiting ->
        {:reply, busy(), state}

      true ->
        person = %{address: address, monitor: Process.monitor(pid), from: from, turn: false}
        state = put_in(state.here[pid], person)
        {:noreply, next(%{state | line: :queue.in(pid, state.line)})}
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

  defp next(%{turns: @at_once} = state), do: state

  defp next(state) do
    case :queue.out(state.line) do
      {:empty, _} ->
        state

      {{:value, pid}, line} ->
        state = %{state | line: line}

        case state.here[pid] do
          %{turn: false} = person ->
            GenServer.reply(person.from, :ok)

            next(%{
              state
              | here: Map.put(state.here, pid, %{person | turn: true}),
                turns: state.turns + 1
            })

          # it left the line
          _ ->
            next(state)
        end
    end
  end
end
