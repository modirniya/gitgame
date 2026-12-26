defmodule GitGameWeb.ClientControllerTest do
  use GitGameWeb.ConnCase, async: true

  test "/ is the landing page and /play the game, from the API's own origin, each with its security policy",
       %{
         conn: conn
       } do
    landing = get(conn, ~p"/")
    assert html_response(landing, 200) =~ "<h1>"
    game = get(conn, ~p"/play")
    assert html_response(game, 200) =~ ~s(<main id="app">)

    for page <- [landing, game] do
      assert [csp] = get_resp_header(page, "content-security-policy")
      assert csp =~ "default-src 'self'"
      assert csp =~ "frame-ancestors 'none'"
      refute csp =~ "script-src 'unsafe-inline'"
      assert get_resp_header(page, "cache-control") == ["no-cache"]
      assert get_resp_header(page, "x-content-type-options") == ["nosniff"]
    end
  end

  test "/git is the door to the pages about Git's output, and /git/<page> is one of them", %{
    conn: conn
  } do
    assert html_response(get(conn, ~p"/git"), 200) =~ "<h1>What Git said</h1>"
    assert html_response(get(conn, ~p"/teach"), 200) =~ "<h1>Teach Git"
    assert html_response(get(conn, ~p"/teams"), 200) =~ "<h1>A 15-minute game"
    assert html_response(get(conn, ~p"/new-to-git"), 200) =~ "<h1>New to Git"
    assert html_response(get(conn, ~p"/about"), 200) =~ "<h1>About Git Game"
    assert html_response(get(conn, ~p"/privacy"), 200) =~ "<h1>Privacy policy"
    assert html_response(get(conn, ~p"/terms"), 200) =~ "<h1>Terms of use"
    page = get(conn, "/git/non-fast-forward")
    assert html_response(page, 200) =~ "non-fast-forward"
    assert [csp] = get_resp_header(page, "content-security-policy")
    assert csp =~ "default-src 'self'"
    assert get_resp_header(page, "cache-control") == ["no-cache"]

    # a page the build didn't write, or a name that isn't one, is the 404 page
    assert html_response(get(conn, "/git/no-such-page"), 404) =~ "<h1>No page"
    assert html_response(get(conn, "/git/..%2Findex"), 404) =~ "<h1>No page"
  end

  test "an address that is no page is the 404 page, with its policy; under /api it is the API's JSON 404",
       %{
         conn: conn
       } do
    for address <- ["/nope-xyz", "/GIT", "/index.html", "/teach/nope"] do
      missing = get(conn, address)
      assert html_response(missing, 404) =~ "<h1>No page"
      assert [csp] = get_resp_header(missing, "content-security-policy")
      assert csp =~ "default-src 'self'"
    end

    assert json_response(get(conn, "/api/nope"), 404) == %{"errors" => %{"detail" => "Not Found"}}
  end

  test "a page's address with a trailing slash is sent on to the one without, with its query", %{
    conn: conn
  } do
    for {address, to} <- [
          {"/play/", "/play"},
          {"/git/", "/git"},
          {"/git/non-fast-forward/", "/git/non-fast-forward"},
          {"/teach/?utm_source=hn", "/teach?utm_source=hn"}
        ] do
      moved = get(conn, address)
      assert moved.status == 301
      assert get_resp_header(moved, "location") == [to]
    end

    # the landing page is "/", and the API's addresses are its own
    assert html_response(get(conn, "/"), 200) =~ "<h1>"
    assert json_response(get(conn, "/api/health/"), 200)
  end

  test "the client's scripts and styles, named by their contents, are kept for a year", %{
    conn: conn
  } do
    dir = Application.app_dir(:gitgame, "priv/static/assets")
    name = "test-#{System.unique_integer([:positive])}.js"
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, name), "export {};\n")
    on_exit(fn -> File.rm(Path.join(dir, name)) end)

    asset = get(conn, "/assets/" <> name)
    assert asset.status == 200
    assert get_resp_header(asset, "cache-control") == ["public, max-age=31536000, immutable"]
  end

  test "links from before the game moved, whose query the server sees, go on to /play with it", %{
    conn: conn
  } do
    for query <- ["via=notification", "via=email", "email=confirmed", "github=failed"] do
      assert redirected_to(get(conn, "/?" <> query)) == "/play?" <> query
    end

    # a campaign's query is the landing page's own
    assert html_response(get(conn, "/?utm_source=hn"), 200) =~ "<h1>"
  end
end
