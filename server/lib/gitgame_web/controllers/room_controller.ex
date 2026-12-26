defmodule GitGameWeb.RoomController do
  @moduledoc """
  Rooms by link (M9): open one, look at it, join it, set it up, start its game. Anyone with the link can look; joining
  and everything after needs a signed-in device, which any visitor has after one request (ADR-0005).
  """
  use GitGameWeb, :controller
  alias GitGame.Rooms
  alias GitGameWeb.Spending

  action_fallback GitGameWeb.FallbackController

  plug :signed_in when action in [:create, :join, :update, :start]
  # rooms and games share a count: either is a thing one player makes
  plug GitGameWeb.Plugs.RateLimit, [bucket: :games, by: :player] when action == :create

  # starting the game reads it, as the game's own requests do
  def action(%{private: %{phoenix_action: :start}} = conn, _opts),
    do: GitGameWeb.Turns.action(conn, __MODULE__)

  def action(conn, _opts), do: apply(__MODULE__, action_name(conn), [conn, conn.params])

  def create(conn, _params) do
    with {:ok, room} <- Spending.paid(conn, :room, fn -> Rooms.open(conn.assigns.player) end),
         do: conn |> put_status(:created) |> show_room(room)
  end

  def show(conn, %{"code" => code}), do: reply(conn, code)

  def join(conn, %{"code" => code}) do
    join = fn -> Rooms.join(code, conn.assigns.player) end
    with {:ok, _} <- Spending.paid(conn, :room_change, join), do: reply(conn, code)
  end

  def update(conn, %{"code" => code} = params) do
    attrs = Map.take(params, ["bots", "day_length"])
    update = fn -> Rooms.update(code, conn.assigns.player, attrs) end
    with {:ok, _} <- Spending.paid(conn, :room_change, update), do: reply(conn, code)
  end

  def start(conn, %{"code" => code}) do
    paying = &Spending.paid(conn, &1, &2)
    with {:ok, _game} <- Rooms.start(code, conn.assigns.player, paying), do: reply(conn, code)
  end

  defp reply(conn, code) do
    case Rooms.get(code) do
      {:ok, room} -> show_room(conn, room)
      {:error, :not_found} -> {:error, :not_found, "fatal: no room #{code}"}
    end
  end

  defp show_room(conn, room), do: json(conn, Rooms.view(room, conn.assigns.player))

  defp signed_in(%{assigns: %{player: nil}} = conn, _opts) do
    conn |> put_status(:unauthorized) |> json(%{error: "fatal: not signed in"}) |> halt()
  end

  defp signed_in(conn, _opts), do: conn
end
