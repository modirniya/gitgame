defmodule GitGameWeb.Plugs.CanonicalAddressTest do
  # sets the canonical host for the whole app while it runs
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn

  alias GitGameWeb.Plugs.CanonicalAddress

  setup do
    Application.put_env(:gitgame, :canonical_host, "gitgame.online")
    on_exit(fn -> Application.delete_env(:gitgame, :canonical_host) end)
  end

  defp request(method \\ :get, url), do: conn(method, url) |> CanonicalAddress.call([])

  defp moved_to(conn) do
    assert conn.halted
    assert conn.status == 301
    [location] = get_resp_header(conn, "location")
    location
  end

  test "another host is sent on to the canonical one with one 301, keeping the path and the query" do
    assert moved_to(request("https://www.gitgame.online/git/conflict")) ==
             "https://gitgame.online/git/conflict"

    assert moved_to(request(:head, "https://www.gitgame.online/?utm_source=hn")) ==
             "https://gitgame.online/?utm_source=hn"

    assert moved_to(request("https://gitgame-online.fly.dev/assets/play.js")) ==
             "https://gitgame.online/assets/play.js"

    # the trailing slash goes in the same 301, not a second one
    assert moved_to(request("https://www.gitgame.online/git/?a=1")) ==
             "https://gitgame.online/git?a=1"

    # whatever the path holds, the address stays on this site
    assert moved_to(request("https://www.gitgame.online//example.com/")) ==
             "https://gitgame.online//example.com/"
  end

  test "the canonical host, the health check and the host's private network are left alone" do
    for url <- [
          "https://gitgame.online/git/conflict",
          "https://gitgame.online/",
          "http://172.19.0.2:4000/api/health",
          "http://localhost:4000/play",
          "http://gitgame-online.internal:4000/play",
          "http://gitgame-online.flycast/play"
        ] do
      refute request(url).halted, url
    end
  end

  test "only reads are sent on" do
    refute request(:post, "https://www.gitgame.online/api/players").halted
  end

  test "a trailing slash is dropped from a page's address only" do
    assert moved_to(request("https://gitgame.online/teams/")) == "/teams"

    for url <- [
          "https://gitgame.online/",
          "https://gitgame.online/api/games/",
          "https://gitgame.online//example.com/",
          "https://gitgame.online/a/../"
        ] do
      refute request(url).halted, url
    end
  end
end
