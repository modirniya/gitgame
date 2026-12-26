import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :gitgame, GitGame.Repo,
  # The standard libpq variables, so CI can say postgres/postgres while a local Homebrew Postgres, which lets the
  # OS user in without a password, needs nothing set at all.
  username: System.get_env("PGUSER") || System.get_env("USER"),
  password: System.get_env("PGPASSWORD", "postgres"),
  hostname: System.get_env("PGHOST", "localhost"),
  database: "gitgame_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :gitgame, GitGameWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "XwIJIPBYDPfucYmsLqG6PXO3ck2DToqWLUiC1WwOGYJx8PtbCeoOuJn7EOGy8RJa",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# Jobs run only when a test drains the queue: the tests are the clock.
config :gitgame, Oban, testing: :manual

# the client's pages, as a build would leave them, whether or not this machine has built the client
config :gitgame, client_dir: Path.expand("../test/support/client", __DIR__)

# Web Push in tests: a key pair made for the tests alone, and a stand-in for the push services
# (test/support/push_stub.ex).
config :gitgame, :push,
  public_key:
    "BA0m0yWoDPJ5ewgHvOv2qRWIRSgtJofwlPVc4EfjDJOkTqsbZuNLzKsjVBsh5zcExflcdBrGJJbmF0PgMK-qrjk",
  private_key: "EnD1G-53mcmkPyBG1d_Q74ZzV9SzvfqVlSSLYH0S-WA",
  subject: "mailto:tests@example.com",
  http: GitGame.PushStub

# notifications in tests reach the test that sent them (test/support/test_channel.ex)
config :gitgame, notification_channels: [GitGame.TestChannel]

# every test comes from 127.0.0.1; the limit itself is tested with its own numbers
config :gitgame,
  rate_limits: %{
    players: 1_000_000,
    network_players: 1_000_000,
    games: 1_000_000,
    emails: 1_000_000
  }

config :gitgame,
  budgets: %{
    player: 1.0e12,
    address: 1.0e12,
    network: 1.0e12,
    long_player: 1.0e12,
    long_address: 1.0e12,
    long_network: 1.0e12
  },
  streams: %{address: 1_000_000, network: 1_000_000, all: 1_000_000}

# measured only when a test asks, since a test's own database connection is the only one it may use
config :gitgame, measure_storage: false

# Emails in tests are kept for the test to look at (Swoosh.TestAssertions).
config :gitgame, GitGame.Mailer, adapter: Swoosh.Adapters.Test

# GitHub in the tests is a stand-in (test/support/github_stub.ex): no test ever reaches the real one.
config :gitgame, :github,
  client_id: "test-client",
  client_secret: "test-secret",
  http_adapter: GitGame.GitHubStub
