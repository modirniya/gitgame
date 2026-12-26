# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

# The rules the game is played by (docs/design/round-resolution.md). A release will need them copied in: see M11.
# Days close on a clock: one Oban job per day, at its deadline (docs/design/phase-1-plan.md, M5).
config :gitgame, Oban,
  repo: GitGame.Repo,
  queues: [days: 10, notifications: 5],
  plugins: [
    # the daily digest (ADR-0006), at eight in the morning UTC
    {Oban.Plugins.Cron, crontab: [{"0 8 * * *", GitGame.Notifications.Digest}]},
    # A job the server was running when it died stays "executing" in the database: put it back in its queue, or that
    # game's day never closes at its deadline. No job here runs for long, and a day closed twice closes once.
    {Oban.Plugins.Lifeline, rescue_after: :timer.minutes(5)},
    # every day of every game leaves a finished job behind: a week of them is enough to look into a problem
    {Oban.Plugins.Pruner, max_age: 7 * 24 * 3600}
  ]

# The ways a notification reaches a player (GitGame.Notifications.Channel, ADR-0006).
config :gitgame,
  notification_channels: [GitGame.Notifications.PushChannel, GitGame.Notifications.EmailChannel]

# Swoosh only ever sends through the adapter GitGame.Mailer is configured with; it needs no HTTP client of its own,
# and no in-memory mailbox.
config :swoosh, api_client: false, local: false

config :gitgame, rules_dir: Path.expand("../../rules", __DIR__)

# Per hour: new players from one address and one network, and games and rooms made by one player
# (GitGameWeb.Plugs.RateLimit). A full lecture room behind one address makes a hundred or two; a script makes thousands.
config :gitgame, rate_limits: %{players: 240, network_players: 480, games: 120, emails: 10}

# What may be added to the database in a day, in bytes, by one player, one address and one network (GitGame.Budget). A
# game against the bot costs 74 KB of it at most, so an address has room for a class of 60 for two hours and more.
# The `long` ones are for games with 24-hour days: a player has room for 12 for five people, an address for 30 and a
# network for 60, or twice as many against the bot.
config :gitgame,
  budgets: %{
    player: 10_000_000,
    address: 40_000_000,
    network: 80_000_000,
    long_player: 2_000_000,
    long_address: 5_000_000,
    long_network: 10_000_000
  }

# The most the database may hold, whoever is asking (GitGame.Budget); GITGAME_STORAGE_MB in production.
config :gitgame, storage_mb: 400

# Live streams open at once (GitGameWeb.Watching), below the 2,000 connections fly.toml allows.
config :gitgame, streams: %{address: 300, network: 600, all: 1_500}

config :gitgame,
  namespace: GitGame,
  ecto_repos: [GitGame.Repo],
  generators: [timestamp_type: :utc_datetime, binary_id: true]

# Configure the endpoint
config :gitgame, GitGameWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [json: GitGameWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: GitGame.PubSub,
  live_view: [signing_salt: "fNVTW77N"]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
