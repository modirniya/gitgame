defmodule GitGameWeb.TurnsTest do
  # it fills the line every other test's requests stand in
  use GitGameWeb.ConnCase, async: false
  alias GitGameWeb.Turns

  defp at(n), do: %{build_conn() | remote_ip: {10, 7, div(n, 250), rem(n, 250)}}

  # someone with a turn, or waiting for one, until told to go
  defp person(n) do
    me = self()

    spawn(fn ->
      send(me, {n, Turns.enter(at(n))})
      receive do: (:go -> Turns.leave())
      receive do: (:never -> :ok)
    end)
  end

  test "eight at once, the others in the order they came, and a turn comes back from the dead" do
    people = for n <- 1..8, do: person(n)
    for n <- 1..8, do: assert_receive({^n, :ok})

    [ninth, tenth, eleventh] =
      for n <- 9..11 do
        p = person(n)
        # so that they come in this order
        :sys.get_state(Turns)
        Process.sleep(5)
        p
      end

    refute_receive {_, _}, 20

    send(hd(people), :go)
    assert_receive {9, :ok}
    refute_receive {_, _}, 20
    # one who leaves the line is passed over, and one who dies with a turn gives it back
    Process.exit(tenth, :kill)
    Process.exit(ninth, :kill)
    assert_receive {11, :ok}

    for p <- [eleventh | people], do: Process.exit(p, :kill)
    :sys.get_state(Turns)
  end

  test "a request that fails gives its turn back" do
    conn = post(at(3), ~p"/api/players")
    %{"id" => id} = conn |> post(~p"/api/games", %{"bots" => ["bot"]}) |> json_response(201)
    # Postgres keeps no NUL in a string
    pack = %{"version" => 1, "ops" => [%{"op" => "commit", "message" => <<0>>}]}

    for _ <- 1..9,
        do: assert_raise(Postgrex.Error, fn -> post(conn, ~p"/api/games/#{id}/packs", pack) end)

    assert conn |> get(~p"/api/games/#{id}") |> json_response(200)
  end

  test "one address can't fill the line, and a full line says so at once" do
    mine = for _ <- 1..300, do: person(1)
    for _ <- 1..8, do: assert_receive({1, :ok})
    :sys.get_state(Turns)
    Process.sleep(20)
    assert {:error, :full, _} = Turns.enter(at(1))

    others = for n <- 2..709, do: person(n)
    Process.sleep(50)
    :sys.get_state(Turns)

    conn = at(900) |> get(~p"/api/games/#{Ecto.UUID.generate()}")
    assert %{"error" => "fatal: too many are asking" <> _} = json_response(conn, 503)

    for p <- mine ++ others, do: Process.exit(p, :kill)
    Process.sleep(50)
    assert at(900) |> get(~p"/api/games/#{Ecto.UUID.generate()}") |> json_response(404)
  end
end
