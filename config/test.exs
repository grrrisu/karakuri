import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :karakuri, Karakuri.Repo,
  # username: "postgres",
  # password: "postgres",
  hostname: "localhost",
  database: "karakuri_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :karakuri, KarakuriWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "n2sd+P+G0oO3AlkfkxUeA8yqXSlHtwlprQbe/AVFQ2qe92NLE5VwYzIiCcqsD++Y",
  server: false

# In test we don't send emails
config :karakuri, Karakuri.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

config :karakuri, designer_agent_module: Karakuri.Designer.Agent.MockAgent

config :karakuri, Karakuri.Api.OpticalLevelMeasurements,
  callback_delay: 0,
  req_options: [plug: {Req.Test, Karakuri.Api.OpticalLevelMeasurements}]

config :karakuri, Karakuri.Executor.Tool.Http,
  credentials: %{
    "oma" => {:basic, "karakuri:karakuri"},
    "iplan" => {:basic, "karakuri:karakuri"}
  },
  req_options: [plug: {Req.Test, Karakuri.Executor.Tool.Http}, retry: false]
