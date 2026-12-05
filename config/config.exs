# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :karakuri,
  ecto_repos: [Karakuri.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configure the endpoint
config :karakuri, KarakuriWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: KarakuriWeb.ErrorHTML, json: KarakuriWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Karakuri.PubSub,
  live_view: [signing_salt: "jR88srD0"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
# Basic auth for the mock APIs under /api
config :karakuri, :api_basic_auth, username: "karakuri", password: "karakuri"

# The APIs tools call, by name (Karakuri.Executor.Apis). Workflows name an API,
# never a host or a credential. By default, the mocks on this server.
config :karakuri, :apis, %{
  "oma" => %{base_url: "http://localhost:4000/api", auth: {:basic, "karakuri:karakuri"}},
  "iplan" => %{base_url: "http://localhost:4000/api", auth: {:basic, "karakuri:karakuri"}},
  "wla" => %{base_url: "http://localhost:4000/wla", auth: {:basic, "karakuri:karakuri"}}
}

# Where services call back: callback_url@1 hands out <base_url>/<key>
config :karakuri, :callbacks, base_url: "http://localhost:4000/callbacks"

# How long the attenuation tools wait for the measurement's callback
config :karakuri, :attenuation, timeout: 120_000

config :karakuri, Karakuri.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  karakuri: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.0",
  karakuri: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
# Model aliases for Jido.AI, resolved at runtime. The designer agent uses
# :capable; dev maps it to a cheaper model (see dev.exs).
config :jido_ai,
  model_aliases: %{
    fast: "anthropic:claude-haiku-5-5",
    capable: "anthropic:claude-sonnet-5-5"
  }

import_config "#{config_env()}.exs"
