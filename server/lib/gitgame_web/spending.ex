defmodule GitGameWeb.Spending do
  @moduledoc """
  Whose budget a request spends (`GitGame.Budget`): its player's, its address's, and its network's.

  An address is an IPv4 address, or an IPv6 /64, since one connection is given a whole one. A network is an IPv6 /48,
  the most one customer usually has; for IPv4 it is the /24.
  """
  alias GitGame.Budget

  def spend(conn, what), do: Budget.spend(whose(conn, what), what)

  @doc "Pays for `what` and runs `run`, which stores it, or gives the charge back (`GitGame.Budget.paid/3`)."
  def paid(conn, what, run), do: Budget.paid(whose(conn, what), what, run)

  defp whose(conn, what) do
    player = if p = conn.assigns[:player], do: [{:player, p.id}], else: []
    whose = [{:network, network(conn)}, {:address, address(conn)} | player]
    whose ++ long(what, whose)
  end

  # a game with 24-hour days is promised its room under the ceiling for a week, so those have budgets of their own
  defp long({:game, _, _, "correspondence"}, whose) do
    kinds = %{network: :long_network, address: :long_address, player: :long_player}
    for {kind, who} <- whose, do: {kinds[kind], who}
  end

  defp long(_what, _whose), do: []

  def address(%{remote_ip: ip}) do
    case plain(ip) do
      {a, b, c, d, _, _, _, _} -> {:v6, a, b, c, d}
      v4 -> v4
    end
  end

  def network(%{remote_ip: ip}) do
    case plain(ip) do
      {a, b, c, _, _, _, _, _} -> {:v6, a, b, c}
      {a, b, c, _} -> {a, b, c}
    end
  end

  # an IPv4 address written as IPv6
  defp plain({0, 0, 0, 0, 0, 0xFFFF, ab, cd}),
    do: {div(ab, 256), rem(ab, 256), div(cd, 256), rem(cd, 256)}

  defp plain(ip), do: ip
end
