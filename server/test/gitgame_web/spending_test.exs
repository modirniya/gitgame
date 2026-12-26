defmodule GitGameWeb.SpendingTest do
  @moduledoc "Everything a request may add to the database is paid for (`GitGame.Budget`), and refused where it can't be."
  # it lowers the limits every other test relies on
  use GitGameWeb.ConnCase, async: false
  import Ecto.Query
  import ExUnit.CaptureLog
  alias GitGame.{Beta, Budget, Counts, Feedback, Games, Repo}
  alias GitGameWeb.Spending

  @kb 1024
  # a day of a game for two people
  @two 6 * @kb
  @plenty Map.new(
            ~w(player address network long_player long_address long_network)a,
            &{&1, 1.0e12}
          )

  @pays [
    {:post, "/api/players"},
    {:post, "/api/games"},
    {:post, "/api/games/:id/packs"},
    {:put, "/api/games/:id/feedback"},
    {:put, "/api/email"},
    {:post, "/api/push/subscriptions"},
    {:post, "/api/rooms"},
    {:patch, "/api/rooms/:code"},
    {:post, "/api/rooms/:code/join"},
    {:post, "/api/rooms/:code/start"}
  ]

  setup do
    for key <- [:budgets, :storage_mb, :streams] do
      was = Application.fetch_env!(:gitgame, key)
      on_exit(fn -> Application.put_env(:gitgame, key, was) end)
    end

    on_exit(fn -> :ets.delete_all_objects(Budget) end)
    # an address no other test has
    %{ip: {0x2001, 0xDB8, System.unique_integer([:positive]) |> rem(65_000), 0, 0, 0, 0, 1}}
  end

  defp limit(limits), do: Application.put_env(:gitgame, :budgets, Map.merge(@plenty, limits))
  defp at(ip), do: %{build_conn() | remote_ip: ip}
  defp signed_in(ip), do: ip |> at() |> post(~p"/api/players")
  defp again(conn, ip), do: %{recycle(conn) | remote_ip: ip}

  defp bot_game(conn, ip) do
    conn |> again(ip) |> post(~p"/api/games", %{"bots" => ["bot"]}) |> json_response(201)
  end

  defp send_pack(conn, ip, game) do
    again(conn, ip)
    |> post(~p"/api/games/#{game["id"]}/packs", %{"version" => game["version"], "ops" => []})
  end

  test "a player, an address and a network each have a day's budget, and a refusal costs nothing" do
    limit(%{player: 5 * @kb, address: 8 * @kb, network: 11 * @kb})
    n = System.unique_integer([:positive])
    whose = fn p, a -> [{:player, {n, p}}, {:address, {n, a}}, {:network, n}] end

    for _ <- 1..2, do: assert(:ok = Budget.spend(whose.(1, 1), :room))
    assert {:error, :too_much, _} = Budget.spend(whose.(1, 1), :room)
    # what was refused was taken back: what is left still fits
    assert :ok = Budget.spend(whose.(1, 1), :room_change)

    # the same address as someone else has 3 KB left, and the same network from another address 6
    assert :ok = Budget.spend(whose.(2, 1), :room)
    assert {:error, :too_much, _} = Budget.spend(whose.(3, 1), :room)
    assert :ok = Budget.spend(whose.(4, 2), :room)
    assert :ok = Budget.spend(whose.(5, 3), :room)
    assert {:error, :too_much, _} = Budget.spend(whose.(6, 4), :room)
  end

  test "requests at the same moment can't together spend more than there is" do
    limit(%{address: 40 * @kb})
    who = [{:address, System.unique_integer()}]

    paid =
      1..200
      |> Task.async_stream(fn _ -> Budget.spend(who, :room) end, max_concurrency: 50)
      |> Enum.count(&(&1 == {:ok, :ok}))

    assert paid <= 20
  end

  test "an IPv6 address is its /64 and its network the /48; IPv4 written as IPv6 is IPv4" do
    of = fn ip -> {Spending.address(%{remote_ip: ip}), Spending.network(%{remote_ip: ip})} end
    {address, network} = of.({0x2001, 0xDB8, 1, 2, 3, 4, 5, 6})
    assert {^address, ^network} = of.({0x2001, 0xDB8, 1, 2, 9, 9, 9, 9})
    assert {other, ^network} = of.({0x2001, 0xDB8, 1, 3, 3, 4, 5, 6})
    assert other != address
    assert {_, elsewhere} = of.({0x2001, 0xDB8, 2, 2, 3, 4, 5, 6})
    assert elsewhere != network
    assert of.({0, 0, 0, 0, 0, 0xFFFF, 0x0A01, 0x0203}) == of.({10, 1, 2, 3})
    assert of.({10, 1, 2, 3}) == {{10, 1, 2, 3}, {10, 1, 2}}
  end

  test "with nothing left, nothing new starts, and the game under way is played to its end", %{
    ip: ip
  } do
    conn = signed_in(ip)
    %{"id" => id} = game = bot_game(conn, ip)
    limit(%{address: 1})

    for {path, body} <- [
          {~p"/api/games", %{"bots" => ["bot"]}},
          {~p"/api/rooms", %{}},
          {~p"/api/push/subscriptions", %{"endpoint" => "https://fcm.googleapis.com/x"}}
        ] do
      assert %{"error" => "fatal: too much from here today" <> _} =
               conn |> again(ip) |> post(path, body) |> json_response(429)
    end

    assert ip |> signed_in() |> json_response(429)

    game =
      Enum.reduce_while(1..12, game, fn _, game ->
        assert conn |> send_pack(ip, game) |> json_response(202)
        game = conn |> again(ip) |> get(~p"/api/games/#{id}") |> json_response(200)
        if game["released"], do: {:halt, game}, else: {:cont, game}
      end)

    assert game["released"]
    # a replay is still shown, only not counted
    assert conn |> again(ip) |> get(~p"/api/games/#{id}/days/1") |> json_response(200)
    refute Repo.exists?(from m in Beta.Mark, where: m.game_id == ^id)

    assert conn
           |> again(ip)
           |> put(~p"/api/games/#{id}/feedback", %{"body" => "fun"})
           |> json_response(429)

    assert Feedback.list() == []
  end

  test "a day's first pack is always taken; sending it again is paid for", %{ip: ip} do
    conn = signed_in(ip)

    game =
      conn |> again(ip) |> post(~p"/api/games", %{"hotseat" => ["raj"]}) |> json_response(201)

    pack = %{"version" => 1, "ops" => [], "seat" => "raj"}
    send = fn -> conn |> again(ip) |> post(~p"/api/games/#{game["id"]}/packs", pack) end

    limit(%{address: 1})
    assert send.() |> json_response(202)
    assert send.() |> json_response(429)
    limit(%{})
    assert send.() |> json_response(202)
  end

  test "at the ceiling nothing new is taken from anyone, and open games go on", %{ip: ip} do
    conn = signed_in(ip)
    game = bot_game(conn, ip)
    Application.put_env(:gitgame, :storage_mb, 1)
    Budget.measure()

    assert %{"error" => "fatal: the server has no room" <> _} =
             signed_in({10, 9, 8, 7}) |> json_response(503)

    assert conn |> again(ip) |> post(~p"/api/games", %{"bots" => ["b"]}) |> json_response(503)
    assert conn |> send_pack(ip, game) |> json_response(202)
  end

  test "the ceiling counts what open games may still add, and not what finished ones can't" do
    before = Budget.measure()
    {:ok, %{id: id}} = Games.create(["ana", "raj"], seed: 1)
    # the database grows a page at a time, so it may have grown too
    assert Budget.measure() - before >= 12 * @two

    Repo.update_all(from(j in Oban.Job, where: j.args["game_id"] == ^id),
      set: [state: "completed"]
    )

    assert Budget.measure() - before < 12 * @two
  end

  test "an open game is promised room for the days it has left, of those its day length gives it" do
    before = Budget.measure()
    size = db_size()
    {:ok, %{id: id}} = Games.create(["ana", "raj"], seed: 1, day_length: "correspondence")
    grown = fn -> Budget.measure() - before - (db_size() - size) end
    assert grown.() == 7 * @two
    Games.close_day(id)
    assert grown.() == 6 * @two
    for _ <- 3..7, do: Games.close_day(id)
    # over: its last job still waits to find that out
    assert grown.() == @two
  end

  defp db_size do
    %{rows: [[size]]} = Repo.query!("SELECT pg_database_size(current_database())")
    size
  end

  test "of many signed-out people opening a replay at once, one is marked" do
    {:ok, %{id: id}} = Games.create(["hal", "eve"], bots: ["hal", "eve"], seed: 7)

    1..60
    |> Task.async_stream(fn _ -> Beta.replay(nil, id) end, max_concurrency: 60)
    |> Stream.run()

    assert Repo.aggregate(from(m in Beta.Mark, where: m.game_id == ^id), :count) == 1
  end

  test "an address may hold so many streams open, and gets them back when tabs close", %{ip: ip} do
    Application.put_env(:gitgame, :streams, %{address: 2, network: 3, all: 1_000_000})
    {:ok, %{id: id}} = Games.create(["ana", "raj"], seed: 42)
    {a, b, c, _, e, f, g, h} = ip
    neighbour = {a, b, c, 1, e, f, g, h}

    open = fn ip ->
      task = Task.async(fn -> ip |> at() |> get(~p"/api/games/#{id}/live") end)
      if Task.yield(task, 300), do: :refused, else: task
    end

    [one, two] = [open.(ip), open.(ip)]
    assert is_struct(one) and is_struct(two)
    assert ip |> at() |> get(~p"/api/games/#{id}/live") |> json_response(429)
    three = open.(neighbour)
    assert is_struct(three)
    assert neighbour |> at() |> get(~p"/api/games/#{id}/live") |> json_response(429)

    Task.shutdown(one)
    # the registry hears of a closed tab a moment later, when it reads the exit
    address = {:address, Spending.address(%{remote_ip: ip})}
    count = fn -> Registry.count_match(GitGameWeb.Watching, address, :_) end
    assert Enum.any?(1..100, fn _ -> count.() == 1 or (Process.sleep(10) && false) end)
    assert is_struct(four = open.(ip))
    for t <- [two, three, four], do: Task.shutdown(t)
  end

  # what `ip`'s address has been charged today
  defp charged(ip),
    do: Counts.add({:address, Spending.address(%{remote_ip: ip})}, 0, 24 * 3600)

  test "what stores nothing costs nothing, whatever the route", %{ip: ip} do
    conn = signed_in(ip)
    {a, b, c, d, e, f, g, _} = ip
    guest_ip = {a, b, c, d + 1, e, f, g, 1}
    guest = signed_in(guest_ip)
    me = conn |> json_response(201) |> get_in(["player", "handle"])
    nul = "a" <> <<0>>

    open =
      conn |> again(ip) |> post(~p"/api/games", %{"hotseat" => ["raj"]}) |> json_response(201)

    pack = %{"version" => 1, "ops" => [], "seat" => me}

    assert conn
           |> again(ip)
           |> post(~p"/api/games/#{open["id"]}/packs", pack)
           |> json_response(202)

    {:ok, %{id: over}} =
      Games.create([me, "hal"], bots: ["hal"], holders: %{me => player_id(conn)}, seed: 7)

    for _ <- 1..12, do: Games.close_day(over)

    %{"code" => code} = conn |> again(ip) |> post(~p"/api/rooms") |> json_response(201)
    %{"code" => theirs} = guest |> again(guest_ip) |> post(~p"/api/rooms") |> json_response(201)
    fcm = "https://fcm.googleapis.com/"

    # each with the status it answers, or :raises for what the database itself refuses
    tries = [
      {:post, "/api/games", %{"bots" => ~w(a b c d e f)}, 422},
      {:post, "/api/games", %{"bots" => ["b"], "seed" => -1}, 422},
      {:post, "/api/games", %{"bots" => ["b"], "day_length" => "year"}, 422},
      {:post, "/api/games", %{"bots" => ["b"], "day_length" => %{"a" => 1}}, 422},
      {:post, "/api/games", %{"bots" => ["b"], "day_length" => 5}, 422},
      {:post, "/api/games", %{"bots" => %{"a" => 1}}, 422},
      {:post, "/api/games", %{"hotseat" => [me]}, 422},
      {:post, "/api/games", %{"hotseat" => [nul]}, :raises},
      {:post, "/api/games/#{open["id"]}/packs", %{pack | "ops" => [%{"op" => "rm -rf"}]}, 422},
      {:post, "/api/games/#{open["id"]}/packs",
       %{pack | "ops" => [%{"op" => "commit", "message" => nul}]}, :raises},
      {:post, "/api/games/#{open["id"]}/packs", %{pack | "version" => 9}, 409},
      {:put, "/api/games/#{open["id"]}/feedback", %{"body" => "early"}, 409},
      {:put, "/api/games/#{over}/feedback", %{"body" => ""}, 422},
      {:put, "/api/email", %{"address" => "not one"}, 422},
      {:put, "/api/email", %{"address" => nul <> "@example.com"}, :raises},
      {:post, "/api/push/subscriptions", %{"endpoint" => "https://example.com/"}, 422},
      {:post, "/api/push/subscriptions", %{"endpoint" => fcm <> nul}, :raises},
      {:patch, "/api/rooms/nosuch", %{"bots" => 1}, 404},
      {:patch, "/api/rooms/#{code}", %{"bots" => 9}, 422},
      {:patch, "/api/rooms/#{code}", %{"bots" => 1.5}, 422},
      {:patch, "/api/rooms/#{code}", %{"day_length" => []}, 422},
      {:post, "/api/rooms/%00/start", %{}, :raises},
      {:patch, "/api/rooms/#{theirs}", %{"bots" => 1}, 403},
      {:post, "/api/rooms/nosuch/join", %{}, 404},
      # already in it
      {:post, "/api/rooms/#{code}/join", %{}, 200},
      {:post, "/api/rooms/nosuch/start", %{}, 404},
      {:post, "/api/rooms/#{code}/start", %{}, 422},
      {:post, "/api/rooms/#{theirs}/start", %{}, 403}
    ]

    before = charged(ip)
    assert before > 0

    for {verb, path, body, status} <- tries do
      ask = fn -> conn |> again(ip) |> dispatch(@endpoint, verb, path, body) end

      if status == :raises,
        do: assert_raise(Postgrex.Error, ask),
        else: assert(json_response(ask.(), status))

      assert {path, body, charged(ip)} == {path, body, before}
    end

    # every route that pays is here, but the two that have nothing to refuse
    tried = for {verb, path, _, _} <- tries, uniq: true, do: {verb, route(verb, path)}

    assert Enum.sort(tried ++ [{:post, "/api/players"}, {:post, "/api/rooms"}]) ==
             Enum.sort(@pays)

    # linking GitHub is a GET: refused there, and started nowhere
    flow = conn |> again(ip) |> get(~p"/api/auth/github")
    flow |> again(ip) |> get(~p"/api/auth/github/callback?error=access_denied")
    flow |> again(ip) |> get(~p"/api/auth/github/callback?code=octo-42&state=x")
    assert charged(ip) == before
  end

  defp player_id(conn),
    do: conn |> json_response(201) |> get_in(["player", "id"])

  defp route(verb, path) do
    verb = verb |> to_string() |> String.upcase()
    Phoenix.Router.route_info(GitGameWeb.Router, verb, path, "localhost").route
  end

  test "starting a room's game costs the seats it has", %{ip: ip} do
    conn = signed_in(ip)
    %{"code" => code} = conn |> again(ip) |> post(~p"/api/rooms") |> json_response(201)
    conn |> again(ip) |> patch(~p"/api/rooms/#{code}", %{"bots" => 2}) |> json_response(200)

    before = charged(ip)
    assert conn |> again(ip) |> post(~p"/api/rooms/#{code}/start") |> json_response(200)
    assert charged(ip) - before == Budget.cost({:game, 1, 2})
  end

  test "games with 24-hour days have budgets of their own: a player's, an address's, a network's" do
    long = %{"bots" => ["bot"], "day_length" => "correspondence"}
    make = fn conn, ip, body -> conn |> again(ip) |> post(~p"/api/games", body) end
    n = System.unique_integer([:positive])
    at = fn c, d -> {8193, div(n, 65_536), rem(n, 65_536) + c, d, 0, 0, 0, 1} end

    # who can still start one after `ip`'s player has used up `kind`: another there, a neighbour, someone elsewhere
    for {{kind, still}, i} <-
          Enum.with_index(
            long_player: [201, 201, 201],
            long_address: [429, 201, 201],
            long_network: [429, 429, 201]
          ) do
      Application.put_env(:gitgame, :budgets, @plenty)
      [ip, near, far] = [at.(i * 2, 1), at.(i * 2, 2), at.(i * 2 + 1, 1)]
      [me | others] = for ip <- [ip, ip, near, far], do: {signed_in(ip), ip}
      {conn, _} = me
      limit(%{kind => Budget.cost({:game, 1, 1})})

      assert conn |> make.(ip, long) |> json_response(201)
      assert %{"error" => error} = conn |> make.(ip, long) |> json_response(429)
      assert error =~ "shorter games can still start"
      assert conn |> make.(ip, %{long | "day_length" => "live"}) |> json_response(201)
      assert {kind, for({c, ip} <- others, do: make.(c, ip, long).status)} == {kind, still}
    end
  end

  test "a charge is given back when the database refused, and stays when nobody knows", %{ip: ip} do
    whose = [{:address, Spending.address(%{remote_ip: ip})}]
    fail = fn error -> fn -> Budget.paid(whose, :room, fn -> raise error end) end end

    assert_raise Postgrex.Error, fail.(%Postgrex.Error{message: "no"})
    assert charged(ip) == 0
    assert_raise DBConnection.ConnectionError, fail.(%DBConnection.ConnectionError{message: "?"})
    assert charged(ip) == Budget.cost(:room)
  end

  test "a budget's refusal says when to try again", %{ip: ip} do
    conn = signed_in(ip)
    limit(%{address: 1})
    refused = conn |> again(ip) |> post(~p"/api/rooms")
    assert json_response(refused, 429)
    assert [seconds] = get_resp_header(refused, "retry-after")
    assert String.to_integer(seconds) in 1..(24 * 3600)
  end

  test "the log says once a day that three quarters of the ceiling are used" do
    :ets.match_delete(Counts, {{{:nearly_full, :_}, :_}, :_, :_})
    used = Budget.measure()
    Application.put_env(:gitgame, :storage_mb, used / (1024 * 1024) * 1.2)
    # shown by this module alone: the tests log only errors
    Logger.put_module_level(Budget, :warning)
    on_exit(fn -> Logger.delete_module_level(Budget) end)
    log = capture_log(fn -> for _ <- 1..3, do: Budget.measure() end)
    assert length(String.split(log, "MB GitGame.Budget allows")) == 2
  end

  test "a network out of budget leaves no count for each address it tries" do
    limit(%{network: 1})
    before = :ets.info(Counts, :size)
    n = System.unique_integer([:positive])
    for a <- 1..50, do: Budget.spend([{:network, n}, {:address, {n, a}}], :mark)
    assert :ets.info(Counts, :size) - before < 5
  end

  test "a full table counts whoever isn't in it together" do
    first = {:test, make_ref()}
    assert Counts.add(first, 1, 3600) == 1
    n = :ets.info(Counts, :size)
    :ets.insert(Counts, for(i <- n..200_000, do: {{{:filler, i}, 0}, 0, 0}))

    assert Counts.add({:test, :a}, 1, 3600) == 1
    assert Counts.add({:test, :b}, 1, 3600) == 2
    assert Counts.add(first, 1, 3600) == 2
    assert :ets.info(Counts, :size) <= 200_003
  after
    :ets.match_delete(Counts, {{{:filler, :_}, :_}, :_, :_})
    :ets.match_delete(Counts, {{{:test, :_}, :_}, :_, :_})
  end

  # A new way to write must be thought about here: does it add to the database, and who pays?
  test "every address that writes is known, and pays or adds nothing" do
    only_removes = [
      {:delete, "/api/session"},
      {:delete, "/api/email"},
      {:delete, "/api/push/subscriptions"},
      {:post, "/api/email/unsubscribe"}
    ]

    writes = for r <- GitGameWeb.Router.__routes__(), r.verb != :get, do: {r.verb, r.path}
    assert Enum.sort(writes) == Enum.sort(@pays ++ only_removes)
  end
end
