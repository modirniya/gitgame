defmodule GitGame.Games.LockTest do
  @moduledoc """
  Two writes to one game at the same instant, on two real connections: the second waits for the first to commit, then
  reads the log as the first left it. The sandbox gives each test one connection inside one transaction, where nothing
  ever waits, so these tests commit for real and delete what they made.
  """
  use ExUnit.Case, async: false
  import Ecto.Query
  alias Ecto.Adapters.SQL.Sandbox
  alias GitGame.{Games, Repo}

  @empty %{"ops" => []}

  setup do
    {:ok, %{id: id, version: 1}} = committed(fn -> Games.create(["ana", "raj"], seed: 42) end)
    on_exit(fn -> committed(fn -> delete(id) end) end)
    %{id: id}
  end

  test "two packs: both count, and the one that finds the other in closes the day", %{id: id} do
    assert {{:ok, %{closed: false}}, {:ok, %{closed: true, day: 1}}} =
             at_once(
               fn -> Games.send_pack(id, "ana", 1, @empty) end,
               fn -> Games.send_pack(id, "raj", 1, @empty) end
             )

    {:ok, state} = committed(fn -> Games.load(id) end)
    assert state.game.day == 2
    refute Enum.any?(hd(state.days).log, &(&1.type == :empty_pack))
  end

  test "a pack, then the deadline: the day closes with the pack in it", %{id: id} do
    assert {{:ok, %{closed: false}}, {:ok, %{day: 1, already_closed: false}}} =
             at_once(
               fn -> Games.send_pack(id, "ana", 1, @empty) end,
               fn -> Games.close_day(id, 1) end
             )

    {:ok, state} = committed(fn -> Games.load(id) end)

    assert [%{player: "raj"}] = Enum.filter(hd(state.days).log, &(&1.type == :empty_pack))
  end

  test "the deadline, then a pack: its sender is told the day has closed", %{id: id} do
    assert {{:ok, %{day: 1, already_closed: false}}, {:error, :stale, _}} =
             at_once(
               fn -> Games.close_day(id, 1) end,
               fn -> Games.send_pack(id, "raj", 1, @empty) end
             )

    assert {:ok, %{sent: [], game: %{day: 2}}} = committed(fn -> Games.load(id) end)
  end

  # Runs `first` and keeps its transaction open until `second`, on another connection, is waiting for it.
  defp at_once(first, second) do
    test = self()

    holder =
      Task.async(fn ->
        committed(fn ->
          Repo.transaction(fn ->
            result = first.()
            send(test, :written)

            receive do
              :commit -> result
            after
              10_000 -> raise "the second write never waited for the first"
            end
          end)
        end)
      end)

    assert_receive :written, 5_000

    waiter =
      Task.async(fn ->
        committed(fn ->
          %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
          send(test, {:backend, backend})
          second.()
        end)
      end)

    assert_receive {:backend, backend}, 5_000
    committed(fn -> wait_until_blocked(backend) end)
    send(holder.pid, :commit)

    {:ok, result} = Task.await(holder)
    {result, Task.await(waiter)}
  end

  defp wait_until_blocked(backend, tries \\ 500) do
    %{rows: [[blocked]]} = Repo.query!("SELECT cardinality(pg_blocking_pids($1)) > 0", [backend])

    cond do
      blocked ->
        :ok

      tries == 0 ->
        flunk("the second write never waited for the first")

      true ->
        Process.sleep(10)
        wait_until_blocked(backend, tries - 1)
    end
  end

  # outside the sandbox: on a connection of its own, and kept
  defp committed(f), do: Sandbox.unboxed_run(Repo, f)

  # The log refuses to be deleted, so its trigger is off for as long as this transaction lasts.
  defp delete(id) do
    Repo.transaction(fn ->
      Repo.query!("ALTER TABLE game_events DISABLE TRIGGER game_events_append_only")
      Repo.delete_all(from e in "game_events", where: e.game_id == type(^id, :binary_id))
      Repo.query!("ALTER TABLE game_events ENABLE TRIGGER game_events_append_only")
      Repo.delete_all(from j in Oban.Job, where: fragment("?->>'game_id'", j.args) == ^id)
      Repo.delete_all(from g in "games", where: g.id == type(^id, :binary_id))
    end)
  end
end
