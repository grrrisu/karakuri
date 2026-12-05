# Karakuri

To start your Phoenix server:

* Run `mix setup` to install and setup dependencies
* Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

## Environment variables

Local env vars are loaded with [Dotenvy](https://hexdocs.pm/dotenvy) in `config/runtime.exs`, from these sources in order (later wins):

1. `.env`
2. `.env.<env>` (e.g. `.env.dev`, `.env.test`)
3. Real shell environment

Create a `.env.dev` in the project root (it is git-ignored):

```sh
ANTHROPIC_API_KEY=sk-ant-...
MOCK_AGENT=true
```

| Variable            | Required | Description                         |
| ------------------- | -------- | ----------------------------------- |
| `ANTHROPIC_API_KEY` | Yes, unless `MOCK_AGENT` is set | Anthropic API key used by ReqLLM/Jido AI for the designer agent |
| `JIDO_REACT_TOKEN_SECRET` | In prod | Secret jido_ai signs ReAct checkpoint tokens with. Without it (dev, test) jido_ai uses an ephemeral one and logs a warning. Generate one with `mix phx.gen.secret` |
| `MOCK_AGENT`        | No       | When set to any value, uses `Karakuri.Designer.Agent.MockAgent` instead of `Karakuri.Designer.Agent`. Remove the line (don't set it to `false`) to use the real agent |

Values from `.env` files are mapped into application config, not the OS environment, so `System.get_env/1` returns `nil` for them. To check values from IEx:

```elixir
Application.get_env(:req_llm, :anthropic_api_key)
Application.get_env(:karakuri, :designer_agent_module)
```

Restart the server after changing a `.env` file.

In production, set `ANTHROPIC_API_KEY` and `JIDO_REACT_TOKEN_SECRET` in the real environment.

## Designing from the command line

`mix karakuri.design` runs one design session and prints what the agent did (checks, attempts, output, tokens, time):

```sh
mix karakuri.design "Extract the number from the text." --sample "The answer is 42"

# demo 2: the dry runs call the mock OMA API on this server for real
mix karakuri.design "Measure the optical levels of the given port and return the rx levels with their status." \
  --sample '{"device": "ipd-504", "port": "2"}'

# demo 3: IPlan, WLA and OMA mocks; a hostname with -late- fails the date check
mix karakuri.design "The field service enters a hostname. Get the corresponding IPlan work order and check that now is within its requested start and completion date. Start the ZTD predeployment with WLA. Measure the device on the port of the work order. Then set the work order to completed." \
  --sample ipd-mus999-olt-fh-01
```

The task serves the endpoint itself (port 4000, or `PORT`), so the mock APIs and the callbacks reach the same VM as the dry run. Stop `mix phx.server` first. Options: `--mock` (scripted agent, no API key needed), `--generic-only` (hide `attenuation_composite@1`, so the measurement is wired from generic tools; the IPlan and WLA tools stay), `--dump path` (write the whole session to a file), `--sample-file path`.

Ready to run in production? Please [check our deployment guides](https://phoenix.hexdocs.pm/deployment.html).

## Learn more

* Official website: https://www.phoenixframework.org/
* Guides: https://phoenix.hexdocs.pm/overview.html
* Docs: https://phoenix.hexdocs.pm
* Forum: https://elixirforum.com/c/phoenix-forum
* Source: https://github.com/phoenixframework/phoenix
