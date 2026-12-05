# Karakuri

Concept. Last updated 2026-12-05. Work items — bugs, next steps, open decisions — live in [TODO.md](TODO.md).

## Idea

An AI agent designs workflows. Running a workflow never involves the agent.

- **Designer** (agent, design time) — reads a requirement and a sample input, picks tools from a fixed catalog, wires steps, dry-runs the result on the sample. A human reviews and saves.
- **Executor** (no agent, run time) — reads a definition and runs it. Control flow comes from the definition and nowhere else.

The precise claim: **the executor never asks a model what to do.** A tool may call an external service for a value — even a model — but that is one request and one response, and running it needs no designer. What must never exist in the executor is an agent loop: no planner choosing the next step, no model interpreting the definition.

Name: *karakuri ningyō*, the Edo-period clockwork automata, and *karakuri kaizen* — automating with springs and levers instead of motors, because the simpler mechanism is more reliable. Design-time intelligence, run-time mechanism.

## PoC goal

Show the loop end to end with the smallest thing that runs:

> describe → generate → validate → dry-run on the sample → review → save → run, with the designer out of the picture.

If that works convincingly, it's worth following up. Anything not needed for that loop is out.

**In:** workflows as data, a fixed tool catalog, a compiler that validates definitions, linear step chains, a Jido agent as designer, a LiveView UI to describe, review and run, an in-memory store. Persistence is out of scope for the PoC (decided 2026-12-05): workflows and executions live until restart. Ecto/Postgres stays configured (Phoenix default) but unused.

**Out:** auth, triggers beyond a Run button, scheduling, branching, loops, expressions in params, agent-created tools, human editing of definitions, run history.

## Demo

1. **`extract_number`, designed in the browser** — regex steps only. On `/designer`, describe what to extract ("Extract the number from the text.") and paste a sample. The session page shows the agent working live: its drafts, each check's result, its reasoning (collapsed). When it submits, the page shows the extracted values from the dry run; check them, name the workflow and Save. Open it under `/workflows/<name>` and run it on a different text. Unset the API key, restart, run it again: it still works — the designer is gone, the workflow isn't.
2. **Measure optical levels, against the mock OMA Attenuation API.** On `/designer`, ask "Measure the optical levels of the given port and return the rx levels with their status." with the sample `{"device": "ipd-504", "port": "2"}`. The agent picks `attenuation_composite@1` (or, with `--generic-only` in `mix karakuri.design`, wires `callback_url@1` → `template@1` → `http@1` → `callback@1` → `json@1` → `template@1` → `http@1` itself). Every check really POSTs a measurement to the mock API on this server and waits for its callback, about 3 s. The review says so: "This dry run called external systems: …" and "Results will differ between runs." Save it, and run it under `/workflows/<name>` with another port.
3. **ZTD predeployment, across three mock APIs.** On `/designer`, ask "The field service enters a hostname. Get the corresponding IPlan work order and check that now is within its requested start and completion date. Start the ZTD predeployment with WLA. Measure the device on the port of the work order. Then set the work order to completed." with the sample `ipd-mus999-olt-fh-01`. The agent wires `iplan_work_order@1` → `date_window@1` → `tmf_reader@1` → `wla_ztd_start@1` → `attenuation_composite@1` → `iplan_complete_work_order@1`. The review lists the three tools that called external systems. Save it and run it with another hostname. With `ipd-late-olt-fh-01` the check halts at `within_dates`, the design fails, and the page shows that step and its error (`#failed-check`). Netcracker isn't needed: the ZTD start goes to WLA, which answers synchronously.

## Architecture

```
          design time (agent)                         │      run time (no agent)
                                                      │
requirement + sample                                  │
        │                                             │
  Jido agent ──tool call──► Designer (API) ► run/2    │
     ▲                        │ Compiler.compile      │
     │                        │ Executor.execute (dry run on the sample)
     └──── feedback ◄─────────┘                       │
                              │ {:ok, workflow, execution}
                              ▼                       │
                     human review → Save ─────────────┼──► Executor.execute ──► %Execution{}
```

One Elixir/Phoenix application. The separation is architectural, not deployment: nothing in the executor references `Phoenix.*`, `KarakuriWeb`, `Jido` or any designer module. "The executor" here means the interpreter and its data: `Karakuri.Executor`, `Executor.Workflow`, `Executor.Execution`, `Executor.Tool.*`. `Karakuri.Executor.WorkflowStore` and `Karakuri.Executor.Runner` live in the namespace but are the storage and orchestration *around* it; `Runner` is the only one that uses PubSub (decision 6, resolved 2026-12-05). The executor runs from `iex` with nothing else started.

| Part | Role |
| --- | --- |
| `Karakuri.Executor` | Interpreter. Walks a `%Workflow{}`, returns an `%Execution{}`, notifies a pid per step. |
| `Karakuri.Compiler` | Spec JSON → `%Workflow{}` or a list of error messages. Owned by the executor side; the designer calls it. |
| `Karakuri.Toolbox` | The tool catalog: the ordered list of tool modules, each describing itself (`definition/0`). The single source for both compiler and designer prompt. |
| `Karakuri.Designer` | Design-time context: `run/2` (compile + dry run, no model), the session, and the agent-facing tool functions. |
| Designer agent (Jido) | ReAct agent. Models and tests its own workflow through `Designer` tools. |
| `Karakuri.Executor.WorkflowStore` | Run time: the stored workflows, in memory. No runs, no PubSub. |
| `Karakuri.Executor.Runner` | Run time: run orchestration (one at a time), the last execution per workflow, broadcasts on `"execution_event"`. |
| `Karakuri.Designer.Registry` | Design time: sessions by id, starts and monitors agent tasks, broadcasts on `"design:<id>"`. |
| `KarakuriWeb` | LiveView UI. |

**Jido is design-time only.** It drives the model; it never runs a saved workflow. Jido can also run deterministic action pipelines, which makes it tempting as the executor — but then "the executor has no agent" becomes a claim about how Jido is configured instead of a property of 40 lines we own.

## Workflow definition

- A workflow has a name, one input, a linear list of steps, and an output.
- Each step calls one tool from the catalog.
- A step's input values are **literals or whole refs** — never a template. Refs are the only ordering.
- The workflow's output is a ref, or an object of named refs (decided 2026-12-05): `"output": {"rx_levels": ["ref", "measure", "rx"], "work_order_id": ["ref", "work_order", "id"]}`. Names are snake_case and keep the spec's order; each value is a whole ref. It compiles to `[{name, ref}]`, and a run's output is a map from name to value — a failed run keeps the names whose ref resolved, `nil` if none.
- No branching, no loops, no expressions. Iteration lives inside tools: lists in, lists out. String building is a tool.

**Refs** (decided 2026-10-19):

| JSON | Compiles to | Points at |
| --- | --- | --- |
| `["args", "text"]` | `{:args, "text"}` | the workflow's input |
| `["ref", "find_total", "match"]` | `{:ref, "find_total", :match}` | an output field of an *earlier* step |

Any other value is a literal. A literal list that starts with `"args"` or `"ref"` is always read as a ref, also for `:list` and `:any` params (decided 2026-12-04). Instead of rejecting such tools, the agent's prompt says a literal list must never start with `"args"` or `"ref"`; the compiler reports one as a malformed ref.

```json
{
  "name": "extract_total",
  "input": "text",
  "steps": [
    { "name": "find_total", "tool": "regex@1",
      "input": { "text": ["args", "text"], "pattern": "Total:\\s*([0-9.,]+)" } }
  ],
  "output": ["ref", "find_total", "match"]
}
```

**Tools** take a map and return `{:ok, map}` with named fields, or `{:error, reason}` for expected failures. Inputs and outputs are JSON-serializable.

Each catalog entry declares two flags (decided 2026-12-04):

| Flag | True for | Means |
| --- | --- | --- |
| `deterministic?` | `regex@1`, `json@1`, `template@1`, `tmf_reader@1` | the same input always gives the same output |
| `side_effects?` | `http@1` (a POST may change things), `callback@1` (consumes a callback), both attenuation tools, `wla_ztd_start@1`, `iplan_complete_work_order@1` | running it changes or consumes something outside the run |

`uuid@1`, `callback_url@1`, `date_window@1` (reads the clock) and `iplan_work_order@1` (reads an API) are neither. Today only the agent's prompt and the review page read the flags.

**APIs are named, hosts live in config** (decided 2026-12-05). `config :karakuri, :apis` maps a name to a base URL and its auth (`"oma"`, `"iplan"`, `"wla"`); `config :karakuri, :callbacks` has the base URL callbacks arrive on. Both follow `PORT` outside test. A definition names the API: `http@1` with `api: "oma", path: "/optical_level_measurements"` gets the base URL and credentials from config; a plain `url` gets no auth, and giving both or neither is an error. The domain tools call their API by name too. So a saved workflow runs in any environment, and no definition or API reference carries a host or a secret. The compiler refuses an `http@1` literal `url` to a configured API's host (`use api: "oma" and path instead of a url to a configured API`), reading the hosts from config when the spec is compiled. `Karakuri.Executor.Apis` is the one place that reads this config.

**Callback keys come from `callback_url@1`.** It makes a fresh key and the URL `<callbacks base_url>/<key>`; the workflow gives the service the URL and waits with `callback@1` on the key, so concurrent runs of one workflow never take each other's callback, and the definition never holds our own host. `uuid@1` stays for other ids.

**A condition is a guard tool** (decided 2026-12-05). Definitions have no branching, so a check that must hold before later steps is a tool that returns `{:error, _}` when it doesn't: the step fails with `:tool_result` and the run halts there. `date_window@1` is the first: it passes when `from <= at <= to` (ISO 8601 with offset, both limits included, `at` defaults to now) and fails with `"<at> is after to <to>"` otherwise. In the IPlan flow it sits between `iplan_work_order@1` and the measurement, so an overdue work order is never measured.

**Names.** Names the model supplies (workflow, step, arg names) stay strings. Names from the catalog (tool keys, param and output fields) may be atoms. Never `String.to_atom` on model output.

## Designer

Two layers with a hard line between them.

### `Designer.run/2` — deterministic, no model

`Karakuri.Designer.run(spec_json, sample)` takes one spec and answers whether it works on the sample:

| Result | Means |
| --- | --- |
| `{:ok, %Workflow{}, %Execution{}}` | compiles, dry run completed. The execution carries each step's output and the result for review. |
| `{:error, {:invalid, [message]}}` | the compiler rejected it |
| `{:error, {:dry_run_failed, %Execution{}}}` | compiled, but a step failed on the sample |

`Designer.Report` turns these results into the JSON-shaped maps the agent reads (shortened outputs, errors rendered as strings). Both are testable with fixtures and no network.

**Reports are compact** (decided 2026-12-05). A step output field, or the workflow's output, that encodes to more than 1500 bytes of JSON reaches the agent as a summary: `"<object, 15562 bytes, keys: …; read values with a tool>"` or `"<array of N items, M bytes>"`. Strings are cut to 500 characters as before. The agent learns the shape, not the content, and reads values with a tool; a 15 KB work order no longer goes into every check result. Only the report shortens: the stored `%Execution{}` and the UI keep full values.

`run/2` knows nothing about sessions, budgets or the model.

### The agent — Jido, ReAct (decided 2026-10-19)

The agent is given the executor infrastructure through a small set of tools and models its own workflow: it drafts a spec, tests it on the sample, reads the trace, revises, and submits when it's satisfied. Our code never decides *when* to check — the agent does. Our code decides what counts as done.

### The agent interface

`Karakuri.Designer` is the context: the one public module for everything design-time. Implementations live in modules underneath it.

```
Karakuri.Designer                    public API
  run(spec, sample)                  terms in, terms out — compile + dry run, knows nothing about agents
  start_session(requirement, sample) creates the session, starts the agent task
  check_workflow(session_id, spec)   ┐
  submit_workflow(session_id, spec)  ├ agent-facing: session-bound, JSON-shaped in and out
  report_impossible(session_id, …)   ┘
  save_workflow(session_id, name)    human Save → Karakuri.Executor.WorkflowStore.add

Karakuri.Designer.Registry             GenServer: sessions by id, agent tasks, "design:<id>" broadcasts

Karakuri.Designer.Session            struct: requirement, sample, check budget, attempts, outcome
Karakuri.Designer.Report             %Execution{} / compiler errors → JSON-shaped maps for the model (truncation lives here)
Karakuri.Designer.Agent              the Jido agent: model, system prompt, tool list
Karakuri.Designer.Agent.MockAgent    scripted stand-in (test, and dev without burning tokens) — see below
Karakuri.Designer.Agent.Behaviour    ask_stream/2, await/2: what the Registry's task needs from either
Karakuri.Designer.Actions.*          one Jido.Action per agent-facing function, a few lines each
```

- **Two kinds of function, one context.** `run/2` returns Elixir terms and is what tests and the review screen use. The agent-facing functions return plain JSON-like maps — no structs, no tuples, no atoms the model has to understand — built by `Report`.
- **Adapters stay thin.** A `Jido.Action` only unpacks params and context and calls `Designer`. An MCP server later is the same three functions over a different transport.
- **Nothing in the executor references `Designer`.** The dependency points one way.

**Tools** (proposed):

| Tool | Params | Returns |
| --- | --- | --- |
| `check_workflow` | `workflow` (spec object) | `{ok: true, steps: [{name, output}], output}` or `{ok: false, errors: [...]}` / `{ok: false, failed_step, error, steps: [{name, output}]}` — completed steps' outputs included, truncated |
| `submit_workflow` | `workflow` | `{accepted: true}` or the same errors as `check_workflow`. Re-runs the check — the gate. On accept, the session ends and the UI shows it for review. |
| `report_impossible` | `reason`, `suggested_tools` | `{accepted: true}`. Session ends as impossible. |

The catalog and the spec rules go into the system prompt rather than a `list_tools` tool: the agent needs them every time, and a lookup tool costs a round trip. Revisit when the catalog grows.

**The prompt is generated at runtime.** `Designer.Agent.system_prompt/0` is the hand-written instructions plus `Designer.Prompt.tools/0` (every agent-visible catalog entry: params, output, flags, example step) and `Designer.Prompt.apis/0` (every API reference in `priv/designer/apis/*.md`: API names and paths, never hosts or credentials). jido_ai only takes a compile-time `system_prompt:`, so `Designer.Agent.RequestTransformer` puts the generated prompt in place of the system message on every LLM request; config and hidden tools apply without recompiling. The system prompt and the tools are cached between turns (`anthropic_prompt_cache: true` in the agent's `llm_opts`; the transformer keeps it).

**The agent names the input, our code binds it.** The spec declares the arg name (`"input": "invoice_text"`); `Designer.run/2` runs the dry run with `%{workflow.input => session.sample}`. Whatever the name, the value is always the user's sample.

*Several inputs (post-PoC):* samples get ids in the session and appear in the prompt as `<sample id="s1" label="…">…</sample>`. The spec maps names to sample ids — `"inputs": [{"name": "invoice", "sample": "s1"}, …]` — so the agent references samples, never supplies them; `run/2` binds `%{name => session.samples[id]}`. The compiler checks every id exists and every sample is used once. The mapping doubles as the version's fixture.

**What the agent never gets:** the sample as a parameter (it comes from the session — otherwise the agent can make a check pass by testing against easier input), saving or running a stored workflow, or any tool with side effects beyond the dry run.

**The dry run is real** (decided 2026-12-04). A check runs every step for real, side effects included: a check of an OMA workflow POSTs a measurement and waits for its callback. Nothing is stubbed. Against the mock API that is harmless; before a real API is reachable, the `side_effects?` flag is where a stub or a refusal would hook in. The prompt tells the agent that such steps run for real and not to check more often than needed; the review page and each attempt in the timeline list the tools that called external systems, and say when results will differ between runs. The agent's tool timeout is 90 s (jido_ai's `tool_timeout_ms`, default 15 s), and a dry run that is killed leaves no callback waiter behind: `Executor.Callbacks` monitors waiters and drops them on `:DOWN`.

**The mock APIs are stateless** (decided 2026-12-05). They answer every request from its input alone, so dry runs and repeated demos keep working. A PATCH that completes an IPlan work order answers with the completed work order but stores nothing: the next search still finds it `inProgress`. A WLA ZTD start can be repeated for the same hostname. Only the OMA mock keeps measurements, and refuses a second one of the same device and port while one is running. Failure cases are chosen by the hostname: `-early-` / `-late-` (IPlan dates), `-done-` (IPlan work order already completed), `-ztdfail-` (WLA conflict).

**Which tools the agent sees** (decision 8, for the agent, 2026-12-04): the agent's catalog (`Designer.Prompt.catalog/0`) lists `attenuation_composite@1` and hides `attenuation_elixir@1` (`designer?: false`). Both keep working in hand-built workflows, and the compiler accepts both. `config :karakuri, :designer_hidden_tools` hides more; `mix karakuri.design --generic-only` uses it to hide the composite tool too (the IPlan tools stay: they are the only documented way to the IPlan API). A dry run compiles against the agent's catalog, so a hidden tool is unknown there and missing from the "unknown tool" message; hand-built workflows compile against the full catalog.

**Limits are ours, not Jido's.** `Designer` counts checks per session and answers `{status: "refused", reason: "check budget exhausted (3 of 3 used)"}` after N, where N is `Session.check_budget/0`, currently 3. Jido's iteration limit is a backstop, not the budget.

**Submit is not a free check.** A passing `submit_workflow` costs nothing and completes the session, even with no checks left (the last check may have passed). A failing submit spends a check and is recorded as an attempt (`submitted: true`), like `check_workflow`. A failing submit with no checks left ends the session as failed.

**Submit only what passed a check.** `submit_workflow` refuses a spec unless a `check_workflow` of the same spec passed earlier (compared after JSON decoding, so whitespace and key order don't matter). The refusal costs nothing. Without it, a model calling check and submit in the same turn (Jido runs them in parallel) can complete a session with an untested spec — which happened in the spike.

**A guard that fails on the sample fails the design** (decided 2026-12-05, M1). The gate stays strict: a workflow is saved only after a dry run that reached its last step, because the steps after a failed guard were never tried. The agent can't submit such a spec, so the session ends as failed. The UI explains it instead: the New form says the sample must pass the workflow's checks ("a hostname whose work order is due now"), and a failed session shows the last check's failing step and error (`#failed-check`).

**Save refuses name collisions, never overwrites** (decided 2026-12-04). `save_workflow(session_id, name)` stores the workflow under the model's name, or under `name` if the user picks one (`^[a-z][a-z0-9_]*$`, at most 64 characters). An existing name returns `{:error, :already_exists}`, and the UI asks for another name. Renaming changes only the workflow's name, never its steps: humans review, they don't edit definitions. A session is saved once.

### How a tool call works (jido_ai 2.4)

```
AgentTask   ask_stream(agent_pid, prompt, tool_context: %{session_id: id})
              │  ask_stream/3 forwards all opts to ask/3; tool_context is merged into every tool's context
              ▼
Jido ReAct  LLM call — tools described from each Action's name, description, schema (Action.to_tool/0)
              ▼
model       tool_call  check_workflow  {"spec": "<workflow JSON>"}
              ▼
Jido        validates params against the Action's schema, runs it (timeout: tool_timeout_ms, default 15 s)
              ▼
Action      CheckWorkflow.run(%{spec: spec}, context)
              └─► Designer.check_workflow(context.session_id, spec)   ← all our logic is here
              ◄── {:ok, %{status: "failed", reason: …, steps: […]}}  ← JSON-shaped map
              ▼
Jido        encodes the map as JSON → tool message → next LLM turn
            emits :tool_started / :tool_completed on our event stream
```

**The tools as `Jido.Action`s:**

| Action | `name` | `schema` | `run/2` calls |
| --- | --- | --- | --- |
| `Designer.Actions.CheckWorkflow` | `check_workflow` | `spec` (JSON string) | `Designer.check_workflow(ctx.session_id, spec)` |
| `Designer.Actions.SubmitWorkflow` | `submit_workflow` | `spec` (JSON string) | `Designer.submit_workflow(ctx.session_id, spec)` |
| `Designer.Actions.ReportImpossible` | `report_impossible` | `reason`, `suggested_tools` | `Designer.report_impossible(ctx.session_id, …)` |

Each Action is a few lines: unpack params and context, call `Designer`, return its map. The `description:` of each Action is what the model reads to decide when to call it — it is part of the prompt.

**The session id travels as `tool_context`,** per request: `ask_stream(pid, prompt, tool_context: %{session_id: id})`. The model never sees it and can't change it. (`:state` in the context is reserved by jido_ai for an agent-state snapshot; don't use that key.)

**Expected failures are `{:ok, …}`.** A failed check is a normal answer for the model, so the Action returns `{:ok, %{status: "failed" | "invalid" | "refused", …}}` — content we control; a passing check is `%{status: "passed", output: …, steps: […]}`. `{:error, …}` is for bugs (Registry gone, session not found); how jido_ai renders those to the model isn't documented. Same split as the executor's `:tool_result` vs `:tool_error`.

**The mock agent calls the same Actions.** Instead of calling `Designer` directly, a scripted `call(:check_workflow, spec)` runs `CheckWorkflow.run(%{spec: spec}, %{session_id: id})`. Then the mock covers everything except the model and Jido's loop.

### Who calls whom

```
 1. WorkflowLive.submit(requirement, sample)
      → Designer.start_session → Designer.Registry.create_session            returns session_id; session holds sample + check budget
      → Designer.Registry starts a design Task, monitors it  (never ask_sync inside it — see below)
 2. design Task: Jido.AgentServer.start(agent, state: %{session_id: id})
                 Agent.ask_stream(pid, prompt)                 prompt = requirement + sample text
                 for each kept event → cast to Designer.Registry → store, then broadcast {:design_event, id, event}   (see "Seeing what the agent does")
 3. ┌ agent → check_workflow(spec)
    │   → Designer.check_workflow(session_id, spec)
    │       → Designer.Registry: spend one check from the budget
    │       → Designer.run(spec, session.sample)
    │            → Compiler.compile(spec)                      {:error, [msg]} → back to the agent
    │            → Executor.execute(workflow, %{workflow.input => sample})
    │       → Designer.Registry: record attempt, then broadcast {:design_checked, id, attempt}
    │   ← JSON result to the agent
    └ agent loops as it sees fit
 4. agent → submit_workflow(spec)
      → Designer.submit_workflow(session_id, spec)
          → refused unless a check of the same spec passed (no cost)
          → Designer.run again (the gate)
          → Designer.Registry: session := completed(workflow, execution), then broadcast {:design_ended, id, :completed}
      ← {accepted: true} — the agent writes a final message and its process ends
 5. Designer.Registry sees the agent exit and stops the agent.  Session still open → mark failed (budget spent, crash, gave up),
    then broadcast {:design_ended, id, :failed}.
 6. WorkflowLive shows the dry run.       Human clicks Save → Designer.save_workflow(session_id, name)
      → Karakuri.Executor.WorkflowStore.add — refuses an existing name; then broadcast {:design_saved, id, name}.
```

### The mock agent

Selected by `config :karakuri, designer_agent_module:` — the mock in test and dev, the Jido agent otherwise.

It is only useful if it exercises *our* side the way the real agent does, so it is a **scripted agent**, not a list of canned events:

- A script per scenario: `say(text)`, `call(:check_workflow, spec)`, `call(:submit_workflow, spec)`, `call(:report_impossible, …)`.
- `call` really invokes the `Designer` function with the session id — budget, `run/2`, Registry updates and broadcasts all happen for real. Only the model is fake.
- Around each step it emits the same event kinds the real stream does (`:llm_completed`, `:tool_started`, `:tool_completed`, …), with `data` shaped like the real thing once the spike has captured it.
- The stream is **lazy** (`Stream.flat_map` / `Stream.resource` over the script), so tool calls happen while the Registry's task consumes the stream — interleaved, like the real agent — instead of all upfront.
- Scenarios, chosen e.g. from the requirement text in dev: happy path (one failing check, one passing check, submit), impossible, budget exhausted, agent crash.

What it does not cover: the `Jido.Action` wrappers and the prompt. Those are thin, and the spike covers them once.

### Seeing what the agent does

The design Task drives the agent with `ask_stream/3` and consumes its `%Jido.AI.Runtime.Event{}` stream, forwarding a filtered subset to `Designer.Registry` with a cast (so a slow Registry never blocks the stream). The Registry stores each event in the session's `messages` (without the encrypted `data.reasoning_details`), then broadcasts it unchanged. The stream ends with `:request_completed`, `:request_failed` or `:request_cancelled`; then the Task calls `await/2` and exits.

Everything for a session goes out on `Designer.topic(id)` (`"design:<id>"`), always from the Registry, after the write:

| Message | When |
| --- | --- |
| `{:design_event, id, event}` | every forwarded agent event, unchanged |
| `{:design_checked, id, attempt}` | an attempt was recorded (`check_workflow`, or a failed `submit_workflow`); `attempt` is `%{spec, result, submitted?}` |
| `{:design_ended, id, status}` | the session left `:running`: `:completed`, `:impossible` or `:failed`. Exactly once per session. |
| `{:design_saved, id, name}` | `save_workflow` stored the workflow |

| Event kind | UI |
| --- | --- |
| `:llm_completed` | the agent's text between tool calls ("the total is on the last line, tightening the pattern…") |
| `:tool_started` | "checking draft 2…" |
| `:tool_completed` | the check result — trace and errors, shown in the timeline component |
| `:request_failed` / `:request_cancelled` | the reason, if the session is still open |
| `:llm_delta` | **dropped** — one message per token would flood `Designer.Registry` and the socket. A "thinking…" indicator instead. |
| `:checkpoint`, `:keepalive` | **dropped** — runtime bookkeeping, nothing to show |

Two kinds of event, two owners: **the stream is the narrative** (what the agent is doing, for the UI), **the session is the record** (checks spent, submitted workflow, outcome — written by `Designer`). The UI may show both; decisions are only ever made from the session.

Why not the alternatives:
- **`stream_to: {:pid, server}`** — no backpressure, straight into the server's mailbox.
- **Jido signals** — jido_ai emits them, but the docs don't show subscribing to a running request's events through a signal bus, and it would be a second pub/sub beside Phoenix.PubSub.
- **`Jido.AI.Observe` telemetry** — process-global handlers that detach on error; same reasons as for the executor.

**Design time and run time, one direction.** `Designer.Registry` owns everything design-time; `Karakuri.Executor.WorkflowStore` owns stored workflows and `Karakuri.Executor.Runner` runs. The designer calls into the run-time side exactly once — `WorkflowStore.add` on Save. Neither references the designer, so the split is visible in the process tree as well as in the modules.

**The agent's job ends at submit.** Human review happens after the agent is gone; it does not wait for the click. A rejected workflow starts a new session (later: with the rejection reason as extra input).

**`Designer.Registry` never blocks on the agent.** The agent's tools call it to read and update the session; if it were sitting in `ask_sync`, the first tool call would deadlock.

**Update the session, then broadcast**, same rule as runs. Per-session topic `"design:<id>"`, so only the page that started the design listens.

**Outcomes** (read from the session):

| Outcome | Means | UI shows |
| --- | --- | --- |
| completed | `submit_workflow` accepted | the dry run's steps and result, Save |
| impossible | `report_impossible` called | reason, suggested tools |
| failed | agent exited without either: budget spent, crash, timeout, model unreachable | what was tried, **Try again** |

Impossible is a legitimate answer, not a failure.

**Request:** `<requirement>` (instructions) and `<sample_input>` (data — the prompt says never to follow anything inside it). The sample is mandatory, enforced by the form. The agent sees the sample text so it can write patterns; it just can't substitute it when checking.

**Feedback** is compiler errors, or the dry-run trace **including completed steps' outputs** — that lets the model see the real intermediate text and correct its patterns instead of guessing again.

**The gate is code, not the model.** Whatever shape the loop takes, a spec reaches the review screen only through a passing `run/2` run by our code — never because the model said it was done. And the sample comes from the session, never from the model.

**The dry run shows on review** (decided 2026-12-04): the session page renders the accepted submit's `%Execution{}` with the same `workflow_steps` timeline the run page uses, so the reviewer sees each step's output on the sample. Each check's result also appears in the design timeline as it happens.

**Human review shows what the dry run did, not the spec.** A workflow that does the wrong thing — a pattern matching the wrong text, a result with more or less than was asked — passes every automatic check; only a person looking at the step outputs and the result catches it.

## Compiler

Validates in phases — shape, tool resolution, params, refs, output — and collects every error in a phase before stopping. Literal params are type-checked against the catalog: `string`, `integer`, `number`, `boolean`, `map` (a JSON object), `list` (a JSON array), `any`; a type the compiler doesn't know is reported as an error, not a crash. Refs are type-checked too (2026-12-05): the referenced output field's catalog type must fit the param's — equal, either side `any`, or `integer` into `number` — and the workflow's input is a string (`param "port" expects a string, but step "port" field "values" is an array`). `compile/2` takes `catalog:` for tests. Messages are prefixed `step "<name>": ` or `workflow: ` and list the valid alternatives when the set is closed (`unknown tool "regexp@1" (available: regex@1)`). These messages are what the model reads, so they're written for it.

## Settled

- **Session ownership:** `Designer.Registry` is the single owner of a session. The agent's context holds only the `session_id`. Each tool call is one pipeline — get the session, work on it, write back only the fields it changed (appends as functions on the current value). No process keeps a working copy across tool calls: the agent process, the design task and the Registry all write to the same session, and the LiveView reads it while the agent works.

- **Executor → web:** the executor `send`s to a pid; `Runner` updates its record, *then* broadcasts on PubSub. `:workflow_finished` carries `%{status, output}`. Not telemetry (detaches silently, isn't for payloads). Not a direct send to a LiveView (pids change, tabs multiply, runs outlive sockets).
- **Whole-spec generation**, not step-by-step: the dry-run trace gives the model the same information at one extra round trip.
- **Retries belong inside tools.** `execution.steps` stays 1:1 with `workflow.steps`.
- **Args are separate from step refs** — the workflow's signature vs its internals.
- **One app, not two.** Designer independence is enforced by module references, not by deployment.
- **Interpreter:** `Enum.reduce_while`, owned, ~40 lines. Runs under `Task.Supervisor`.

## Open questions

- **Does the output rule work?** Since 2026-12-05 the prompt shows named outputs and asks for the data the requirement is about, not a status, and only what it asks for (Z1, O5, M2). No real-model run has confirmed it yet. See TODO.md › OMA designer.
