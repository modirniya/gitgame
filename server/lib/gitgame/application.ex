defmodule GitGame.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      GitGameWeb.Telemetry,
      GitGame.Repo,
      {Oban, Application.fetch_env!(:gitgame, Oban)},
      {DNSCluster, query: Application.get_env(:gitgame, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: GitGame.PubSub},
      # the rate limits' and the budgets' counts, the storage ceiling, the open streams, and the lines to read
      # a game and to send a pack
      GitGame.Counts,
      GitGame.Budget,
      GitGameWeb.Watching,
      {GitGameWeb.Turns, {GitGameWeb.Turns, 8}},
      {GitGameWeb.Turns, {GitGameWeb.Turns.Packs, 4}},
      # Start a worker by calling: GitGame.Worker.start_link(arg)
      # {GitGame.Worker, arg},
      # Start to serve requests, typically the last entry
      GitGameWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: GitGame.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    GitGameWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
