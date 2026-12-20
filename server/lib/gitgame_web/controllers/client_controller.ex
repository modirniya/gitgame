defmodule GitGameWeb.ClientController do
  @moduledoc """
  The client's pages, served from the API's own origin so the session cookie works (ADR-0005): the landing page at
  `/`, the game at `/play` (ADR-0009), the maintainer's pulse at `/stats` behind its token (M13e), the pages about
  Git's output under `/git` (M16), and the privacy policy and the terms. The game routes by the address's hash, so
  `/play` is its only page; the scripts, styles and icons of every page are static files beside them.

  Links from before the game moved to `/play` that carry a query (`/?via=…` from notifications and emails, `/?email=…`,
  `/?github=…`) are sent on to `/play` with it, and the browser keeps their `#/…`. A link with only a hash never
  reaches the server; the landing page's own script sends it on.

  An address that is no page gets the page that says so, with a 404 and links back in; under `/api`, the API's JSON
  404.

  Every page carries a Content Security Policy: scripts, styles and connections only from this origin, images also from
  GitHub's avatars, and no framing. Cards set CSS custom properties through `style` attributes, which the policy
  allows (`style-src-attr`) without allowing any inline script.
  """
  use GitGameWeb, :controller

  @csp Enum.join(
         [
           "default-src 'self'",
           "img-src 'self' https://avatars.githubusercontent.com",
           "style-src 'self'",
           "style-src-attr 'unsafe-inline'",
           "base-uri 'none'",
           "frame-ancestors 'none'",
           "form-action 'self'"
         ],
         "; "
       )

  # the queries only links to the game ever carried; anything else (a campaign's `?utm_…`) stays on the landing page
  @moved ~w(via email github)

  def landing(conn, params) do
    if Enum.any?(@moved, &Map.has_key?(params, &1)),
      do: redirect(conn, to: "/play?" <> conn.query_string),
      else: page(conn, "index.html")
  end

  def play(conn, _params), do: page(conn, "play/index.html")

  # the maintainer's pulse (M13e); the router has already checked the token
  def stats(conn, _params), do: page(conn, "stats/index.html")

  # The pages about Git's output (M16): `/git` is the door and `/git/<page>` one page, each a file the build wrote
  # (web/src/pages.js). A page's name is letters, digits and dashes, so the address can't reach outside its directory,
  # and a name the build didn't write is the 404 page, not the missing-client error below.
  def git(conn, %{"page" => page}) do
    if page =~ ~r/^[a-z0-9-]+$/ and File.exists?(client_file("git/#{page}/index.html")),
      do: page(conn, "git/#{page}/index.html"),
      else: not_found(conn, %{})
  end

  def git(conn, _params), do: page(conn, "git/index.html")

  # the pages for teachers (M16d) and for teams (M16e)
  def teach(conn, _params), do: page(conn, "teach/index.html")
  def teams(conn, _params), do: page(conn, "teams/index.html")

  # the page for people who know nothing about Git, or coding
  def new_to_git(conn, _params), do: page(conn, "new-to-git/index.html")

  # what the game is and who makes it, which every page's footer links
  def about(conn, _params), do: page(conn, "about/index.html")

  # the privacy policy and the terms, which every page's footer links
  def privacy(conn, _params), do: page(conn, "privacy/index.html")
  def terms(conn, _params), do: page(conn, "terms/index.html")

  # the router's last route: no page here (web/404.html), or no such call under /api
  def not_found(%{path_info: ["api" | _]} = conn, _params),
    do: conn |> put_status(:not_found) |> json(GitGameWeb.ErrorJSON.render("404.json", %{}))

  def not_found(conn, _params), do: page(conn, "404.html", 404)

  defp client_file(file) do
    dir =
      Application.get_env(:gitgame, :client_dir) || Application.app_dir(:gitgame, "priv/static")

    Path.join(dir, file)
  end

  defp page(conn, file, status \\ 200) do
    page = client_file(file)

    if File.exists?(page) do
      conn
      |> put_resp_header("content-security-policy", @csp)
      |> put_resp_header("x-content-type-options", "nosniff")
      |> put_resp_header("referrer-policy", "same-origin")
      # a new deploy must reach the next visit: the page is small, its assets are named by their contents
      |> put_resp_header("cache-control", "no-cache")
      |> put_resp_content_type("text/html")
      |> send_file(status, page)
    else
      conn
      |> put_status(:not_found)
      |> json(%{
        error:
          "fatal: the client isn't built here; in development it is the Vite server (web/README.md)"
      })
    end
  end
end
