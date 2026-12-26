defmodule GitGameWeb.Plugs.RateLimit do
  @moduledoc """
  A cap on how often one address may make players, and one player may make games and rooms (ADR-0005: anyone can
  make an anonymous player, so something must stop a script making a million). A fixed window an hour long, counted
  in memory (`GitGame.Counts`). How much they may store is `GitGame.Budget`'s to say.

      plug GitGameWeb.Plugs.RateLimit, bucket: :players, by: :ip
      plug GitGameWeb.Plugs.RateLimit, bucket: :games, by: :player

  The limits are `config :gitgame, :rate_limits` (per hour, by bucket). `:ip` is `conn.remote_ip`, so behind a proxy
  the proxy must say who asked (M11); an IPv6 address counts with its /64, and `:network` is
  its /48 (`GitGameWeb.Spending`).
  """
  import Plug.Conn
  alias GitGame.Counts

  @window 3600

  def init(opts), do: Map.new(opts)

  def call(conn, %{bucket: bucket, by: by} = opts) do
    limit = opts[:limit] || Application.fetch_env!(:gitgame, :rate_limits)[bucket]

    case who(conn, by) do
      nil -> conn
      who -> count(conn, {bucket, who}, limit)
    end
  end

  defp who(conn, :ip), do: GitGameWeb.Spending.address(conn)
  defp who(conn, :network), do: GitGameWeb.Spending.network(conn)
  defp who(%{assigns: %{player: %{id: id}}}, :player), do: id
  defp who(_conn, :player), do: nil

  defp count(conn, key, limit) do
    if Counts.add(key, 1, @window) <= limit do
      conn
    else
      conn
      |> put_resp_header("retry-after", Integer.to_string(Counts.left(@window)))
      |> put_resp_content_type("application/json")
      |> send_resp(
        429,
        JSON.encode!(%{error: "fatal: too many requests from here; try again within the hour"})
      )
      |> halt()
    end
  end
end
