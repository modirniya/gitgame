defmodule GitGameWeb.Plugs.CanonicalAddress do
  @moduledoc """
  One address per page, the one its canonical link names, so a search engine and a shared link see one. A page asked
  for at another host (`www.gitgame.online`, the app's own `gitgame-online.fly.dev`) or with a trailing slash
  (`/git/conflict/`) is sent on with a single 301 to that address: the host people reach the game at (`config :gitgame,
  :canonical_host`, set from `PHX_HOST` in `config/runtime.exs`), the path without its slash, and the same query.

  Only reads (GET and HEAD) are sent on; a write would arrive at the new address as a GET. Left alone: the host's
  health check, which calls the machine at its private address (fly.toml), the machine itself (`localhost`) and the
  host's private network (`*.internal`, `*.flycast`), and a trailing slash under `/api`. With no canonical host
  configured (development, the tests) only the slash is tidied.
  """
  import Plug.Conn

  @reads ~w(GET HEAD)
  @health "/api/health"
  @private_hosts ~w(localhost 127.0.0.1 ::1)

  def init(opts), do: opts

  def call(%{method: method} = conn, _opts) when method in @reads do
    origin = origin(conn)
    path = path(conn.request_path)

    if origin == "" and path == conn.request_path do
      conn
    else
      query = if conn.query_string == "", do: "", else: "?" <> conn.query_string

      conn
      |> put_resp_header("location", origin <> path <> query)
      |> send_resp(301, "")
      |> halt()
    end
  end

  def call(conn, _opts), do: conn

  # "" keeps the host the request came to; otherwise the canonical origin, absolute, so whatever the path holds the
  # browser stays on this site
  defp origin(conn) do
    case Application.get_env(:gitgame, :canonical_host) do
      nil -> ""
      host when host == conn.host -> ""
      host -> if private?(conn), do: "", else: "https://" <> host
    end
  end

  defp private?(conn),
    do:
      conn.request_path == @health or conn.host in @private_hosts or
        String.ends_with?(conn.host, [".internal", ".flycast"])

  # Only a path made of page names loses its slash: a relative address can then never read as another host's
  # (`//example.com/`), and /api's addresses are the API's own.
  defp path("/api/" <> _ = path), do: path

  defp path(path) do
    if path =~ ~r{^(/[a-z0-9-]+)+/+$}, do: String.trim_trailing(path, "/"), else: path
  end
end
