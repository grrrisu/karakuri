# Prompt: the designer can design workflows against the OMA mock API

- Date: 2026-12-04
- Branch: a new branch from `main` (base: `5f61a2f`)
- Follows: `2026-12-04-designer-liveview-outcome.md`
- When you write your outcome to `.project/2026-12-04-oma-designer-outcome.md`, **delete the previous prompt and outcome files**. `.project` only keeps the most recent prompt and outcome.

---

You are working in **Karakuri**. Follow `AGENTS.md`, including **no git writes**. Read these first:
- `KARAKURI.md` and `.claude/skills/karakuri-executor/SKILL.md`
- TODO.md: decision 8 (domain tools), "Next" item 4 (catalog-driven prompt), "Later" (side-effecting tools)
- the new executor code from mock-apis:
  - `lib/karakuri/toolbox.ex`
  - `lib/karakuri/executor/tool/{http,json,template,callback,composite,attenuation_composite,attenuation_elixir}.ex`
  - `lib/karakuri/executor/callbacks.ex`
  - `lib/karakuri/api/*`
  - `Workflow.example_oma_attenuation*/0`
- `lib/karakuri/compiler.ex` and `lib/karakuri/designer/agent/agent.ex`

## Goal

The designer agent can design, dry-run and submit workflows that use the new tools against the **mock** OMA Attenuation API, and the result runs from the UI. Today it can't, for three reasons:
1. The compiler only type-checks `:string` and crashes on other param types.
2. The agent prompt hand-lists only `regex@1`.
3. Generic workflows have no way to get a callback key that is unique to the run.

**Decided (2026-12-04):** a dry run calls the mock API for real. A check really POSTs a measurement and waits for its callback (about 3 s with the mock). Tools declare `side_effects?` so a later step can treat real APIs differently. Nothing is stubbed.

## Rules

These are unchanged.
- Definitions are data: literals or whole refs. No expressions. `template@1` is a tool, not a template language in params.
- The executor must not reference the designer, Jido, Phoenix or KarakuriWeb.
- Never `String.to_atom` on spec data. Names resolve through the catalog.
- Credentials come from config, never from a definition (`http@1` `auth` names a config entry).
- Tests use `assert_receive` / monitors / `:sys.get_state`, never `Process.sleep`. The mock API's `:callback_delay` is set low in test config.
- Look up Jido / jido_ai APIs in `deps/` before you use them, and name the file and function in the outcome.

## Tasks

### 1. Compiler: all catalog types (`lib/karakuri/compiler.ex`)

`type_ok?/2` and `type_name/1` cover every type the catalog uses:
- `:string`, `:integer`, `:number` (integer or float), `:boolean`, `:map` (a JSON object), `:list` (a JSON array) and `:any`
- An **unknown type** in a catalog entry must not crash the compiler. Return the error `step "x": param "p" has an unsupported type in the catalog`. Also add a test in `toolbox_test.exs` (new) asserting that every catalog param and output type is one of the supported ones.

**Ref ambiguity.** A literal list whose first element is `"args"` or `"ref"` is always read as a ref. KARAKURI.md says the compiler should reject catalog entries where that's ambiguous. Instead of rejecting tools, document in the generated prompt (task 3) that a literal list must never start with `"args"` or `"ref"`. Add a compiler test showing that `["ref", "x"]` as a `:list`/`:any` literal is reported as a malformed ref.

Add one test per new type: a correct literal passes and a wrong literal gives the message, e.g. `param "timeout" must be an integer`.

### 2. Catalog: flags and the run-unique key

In `Karakuri.Toolbox`, every entry gets:
- `deterministic?: boolean`
  - `false` for `http@1`, `callback@1`, both attenuation tools and the new `uuid@1`
  - `true` for `regex@1`, `json@1` and `template@1`
- `side_effects?: boolean`
  - `true` for `http@1` (a POST may change things), `callback@1` (it consumes a callback) and both attenuation tools
  - `false` otherwise

Nothing acts on these flags yet except the prompt (task 3) and the review page (task 5).

New tool `uuid@1` (`Karakuri.Executor.Tool.Uuid`): no input, output `%{uuid: string}` (use `Ecto.UUID.generate/0`). It's meant for callback keys:

```
uuid@1 → template@1 builds "<callback base>/{a}" → http@1 body → callback@1 key: ["ref", "callback_key", "uuid"]
```

Update `Workflow.example_oma_attenuation/0` to use it instead of the fixed `"oma"` key. Also read the hard-coded `http://localhost:4000` from the same config the attenuation tools use (`config :karakuri, … api_url / callback_url`). A test runs two of these workflows concurrently through `Executor.execute/3` (not the Server, which runs one at a time), and both complete with their own callbacks.

Decision 8, for the agent: the catalog the **agent** sees lists `attenuation_composite@1` and hides `attenuation_elixir@1`. Both keep working for hand-built workflows. Add `designer?: false` to the Elixir entry, and have the agent's catalog view filter on it. The compiler still accepts both.

### 3. Prompt generated from the catalog (TODO Next 4)

- `Karakuri.Designer.Prompt.tools/0` renders the agent-visible catalog as text. For each tool:
  - key and description
  - params with type, required/optional and doc
  - output fields with type and doc
  - `deterministic?` / `side_effects?` as one line ("Calls an external system; runs for real when you check.")
  - the example step as JSON (`Jason.encode!(…, pretty: true)`)
- `Karakuri.Designer.Prompt.apis/0` renders an **API reference** for the generic tools, built from config. **Never include credentials.** It states:
  - the base URLs (`api_url`, `callback_url`)
  - the auth name to pass in `http@1` (`"oma"`)
  - the endpoints:
    - `POST /optical_level_measurements` with body `{"optical_level_measurement": {"access_device", "access_interface", "callback_url"}}`, answering `{"optical_level_measurement_id": n}`
    - `GET /optical_level_measurements/:id`, with the shape of `optical_level_results`
  - the callback: a POST to `callback_url`, with params containing `optical_level_measurement_id`
  - that the callback key must come from `uuid@1`

  Take the shapes from `lib/karakuri/api/*` and its tests. Put the hand-written part in `priv/designer/apis/oma_attenuation.md` with `{api_url}`-style placeholders filled from config.
- `Designer.Agent`'s system prompt: replace the hand-written "Step tools" block with the generated text. `use Jido.AI.Agent` only accepts literals or a module attribute, so build `@system_prompt` at compile time from `Prompt.tools/0 <> Prompt.apis/0`. Note: config is read at compile time then, so say so in a comment, or find in `deps/jido_ai` how to pass a system prompt at `ask_stream` time and use that instead. Prefer the runtime option if it exists.
- Keep the rest of the prompt. Add the rule about literal lists from task 1, and: "Steps that call external systems run for real when you check. Don't check more often than needed."
- Test: `Prompt.tools/0` mentions every agent-visible key and no hidden one, and `Prompt.apis/0` contains no credential value from config.

### 4. Timeouts for checks that wait for a callback

- A check that waits for the mock's callback takes about 3 s, plus the HTTP calls. Look up the agent's tool timeout option in `deps/jido_ai` (`tool_timeout_ms`, default 15 000). Set it to 90 000 in `Designer.Agent`, and state in the prompt that `callback@1` `timeout` must be at most 60 000 in a workflow being designed.
- `Designer.run/2` must not leave a waiter behind in `Karakuri.Executor.Callbacks` when the dry-run process dies. Check that `Callbacks` already drops waiters on `:DOWN`, and add a test.

### 5. Review page: say what ran for real

On `DesignerLive.Show`'s review (and in each attempt in the timeline):
- When the workflow uses a tool with `side_effects?`, show one line (`id="side-effects-note"`): "This dry run called external systems: http@1, callback@1." List the keys.
- When it uses a non-deterministic tool, show: "Results will differ between runs."

Read the flags from the catalog by tool module. Add a `Toolbox.entry_for_module/1` helper.

### 6. Demo 2: measure optical levels

- **Requirement:** "Measure the optical levels of the given port and return the rx levels with their status."
- **Sample:** `{"device": "ipd-504", "port": "2"}`

Mock agent: a new scenario chosen by `"optical"` in the requirement. It checks and submits a spec using `json@1` (device, port) → `attenuation_composite@1` → output `["ref", "measure", "status_messages"]`. That gives the real dry run against the mock API in tests.

Tests:
- the designer session completes, and `session.execution` has a measurement id
- saving it works
- running the saved workflow through `Executor.Server` with a different port completes
- the LiveView test sees `#side-effects-note`

### 7. Real-model runs (if `ANTHROPIC_API_KEY` is set)

Use `mix karakuri.design` with the demo 2 requirement and sample, with a running server so the mock API and callbacks are reachable. The mix task may need to start the endpoint: check and fix that, and document the command in the README.

1. **With the composite tool available:** does the model pick `attenuation_composite@1`? Checks used, time, output.
2. **Generic tools only:** run once with `attenuation_composite@1` also hidden from the agent's catalog, through an env var or a mix-task flag `--generic-only`. Can Haiku wire `uuid` → `template` → `http` → `callback` → `json` → `http` → `json` on its own within the budget? Record the attempts, where it failed, and what the compiler and dry-run feedback told it.

Report both in the outcome. Don't tune the prompt beyond fixing a factual error. Write proposals down.

## Done when

- `mix precommit` passes and the whole suite is green.
- The boundary grep finds nothing.
- `grep -rn "Process.sleep\|dbg\|String.to_atom" lib test` finds nothing.
- No hard-coded `localhost:4000` remains in `lib/` outside config defaults.
- In KARAKURI.md:
  - "Demo" step 2 is the optical-level demo.
  - Describe the dry-run policy and the two flags.
  - Answer decision 8 for the agent: the composite tool is visible, the Elixir one hidden.
- In TODO.md:
  - Mark Next 4 and 11 done.
  - Update decision 8.
  - Add anything new under "OMA designer".
