defmodule GitGameWeb.FallbackController do
  @moduledoc "Turns the games context's `{:error, reason, message}` into a status and `{\"error\": message}`."
  use GitGameWeb, :controller

  @status %{
    not_found: :not_found,
    stale: :conflict,
    over: :conflict,
    not_over: :conflict,
    invalid: :unprocessable_entity,
    unauthorized: :unauthorized,
    not_a_player: :forbidden,
    left: :forbidden,
    too_much: :too_many_requests,
    too_many: :too_many_requests,
    full: :service_unavailable
  }

  def call(conn, {:error, :not_found}),
    do: call(conn, {:error, :not_found, "fatal: no such game"})

  # a budget (GitGame.Budget) is a day's
  def call(conn, {:error, :too_much, message}) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(GitGame.Budget.renewed_in()))
    |> put_status(@status.too_much)
    |> json(%{error: message})
  end

  def call(conn, {:error, reason, message}) do
    conn |> put_status(Map.fetch!(@status, reason)) |> json(%{error: message})
  end
end
