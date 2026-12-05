---
name: karakuri-designer
description: How Karakuri's workflow designer works and the rules for changing it. Use when touching `Karakuri.Designer` or anything under it — sessions, the Registry, the check budget or submit gate, `Report`, the agent's system prompt or its Jido Actions, the mock agent — or the designer UI (`KarakuriWeb.DesignerLive.*`), `mix karakuri.design`, an API reference in `priv/designer/apis/`, or designer tests. Also use when a real-model run misbehaves and you are tempted to fix it in the prompt, or before upgrading jido_ai / req_llm.
---

# Karakuri designer

The designer is the design-time half of Karakuri: a Jido ReAct agent reads a requirement and a sample, writes a workflow spec, dry-runs it through our tools, and submits it; a human reviews the dry run and saves. Running a saved workflow never involves it — that is the executor's side (skill `karakuri-executor`). Concept and decisions: `KARAKURI.md` › Designer. Known bugs (U*, B*, O*) and next steps: `TODO.md`.

Two layers, with a hard line between them:

- **`Designer.run/2` is deterministic and knows no model.** Spec + sample in; `{:ok, workflow, execution}`, `{:error, {:invalid, msgs}}` or `{:error, {:dry_run_failed, execution}}` out. No sessions, no budget.
- **The agent decides *when* to check; our code decides what counts as done.** A spec reaches the review page only through a passing `run/2` that our code ran on the session's sample — never because the model said it was done.

## Layout

| Module | Role |
| --- | --- |
| `Karakuri.Designer` | The context and the only public API. `run/2`; `start_session/2`; the agent-facing `check_workflow/2`, `submit_workflow/2`, `report_impossible/3`; `save_workflow/2` (human Save → `Executor.WorkflowStore.add/2`); `valid_name?/1`; `topic/1`. |
| `Designer.Session` | Struct: requirement, sample, `checks_left`, `attempts` (newest first, `%{spec, result, submitted?}`), `messages` (agent events), status, outcome fields. `check_budget/0` (3) is defined only here. |
| `Designer.Registry` | GenServer: sessions by id, the agent tasks. **The only writer of sessions and the only broadcaster** on `"design:<id>"`. Every write goes through `put_session/3`: store, then broadcast what changed. |
| `Designer.AgentTask` | Starts the Jido agent and a task under `Designer.TaskSupervisor` that calls `ask_stream`, forwards events to the Registry (dropping `:llm_delta`, `:checkpoint`, `:keepalive`), then `await`s. Builds the user prompt: `<requirement>` + `<sample_input>`. |
| `Designer.Report` | Run results → JSON-shaped maps for the model (a named output is compacted per name): `status` `"passed" | "invalid" | "failed" | "refused"`, output fields over 1500 bytes of JSON replaced by a summary (`<object, N bytes, keys: …>`, `<array of N items, M bytes>`), strings cut to 500 chars, errors rendered as strings. The execution keeps full values. |
| `Designer.Prompt` | Generated prompt parts: `catalog/0` (agent-visible tools), `tools/0`, `apis/0` (every `priv/designer/apis/*.md`: API names and paths, no hosts, no credentials). `Designer.run/2` compiles against `catalog/0`. |
| `Designer.Agent` | `use Jido.AI.Agent`: hand-written `@instructions`, tools, `max_iterations: 8`, `tool_timeout_ms: 90_000`, `model: :capable`. `system_prompt/0` = instructions + `Prompt.tools/0` + `Prompt.apis/0`. |
| `Designer.Agent.RequestTransformer` | Replaces the system message on **every** LLM request with `Agent.system_prompt/0`, then applies `DropPreviousResponseId`. |
| `Designer.Agent.DropPreviousResponseId` | Workaround for jido_ai 2.4.0 + req_llm 1.28.0 (TODO P3). Delete when fixed upstream. |
| `Designer.Agent.Behaviour` | `start_agent/1`, `stop_agent/1`, `ask_stream/3`, `await/2`, `mocked?/0` — what `AgentTask` needs from an agent. |
| `Designer.Agent.MockAgent` | Scripted agent; calls the real Actions. See below. |
| `Designer.Actions.*` | `CheckWorkflow`, `SubmitWorkflow`, `ReportImpossible`: one `Jido.Action` each, a few lines — unpack, call `Designer`, return its map. |
| `KarakuriWeb.DesignerLive.New` / `.Show` | `/designer` form (`#sample-hint`: the sample must pass the workflow's checks); `/designer/:session_id` live timeline, review, Save, and on a failed session the last check's failing step (`#failed-check`). The review renders the dry run with the run page's components (`WorkflowLive.Components.workflow_steps/1`, result panel `#design-output`), and "Open and run it" links to `/workflows/<name>?input=<sample>` (no prefill over 2 kB). |
| `DesignerLive.Timeline` / `.Components` | Events + attempts → timeline entries with stable ids; attempt, reasoning, dry-run-notes components. `Show` reuses `WorkflowLive.Components.workflow_steps` for the dry run. |
| `mix karakuri.design` | One session from the shell, prints a report. |

## How a session runs

1. `Designer.start_session/2` → `Registry.create_session` → `AgentTask.start`: session stored as `:running`, agent task started with `async_nolink` and tracked by the Registry.
2. The task calls `ask_stream(pid, prompt, tool_context: %{session_id: id, registry: registry})` and forwards each kept event with `Registry.agent_event/3` (a **cast**, so a slow Registry never blocks the stream). The Registry appends it to `messages` (minus encrypted `reasoning_details`) and broadcasts `{:design_event, id, event}`.
3. The model calls `check_workflow` → `Designer.check_workflow/3`: spend a check (refused at 0), `run/2` on `session.sample`, record the attempt → `{:design_checked, id, attempt}`.
4. `submit_workflow` → refused (free) unless a check of the same spec passed earlier (compared after JSON decoding); then `run/2` again — the gate. Pass: session `:completed` with workflow + execution, free. Fail: costs a check and records an attempt (`submitted?: true`); at 0 checks the session ends `:failed`.
5. `report_impossible` → session `:impossible`. A legitimate outcome, not a failure.
6. The task ends → Registry stops the agent; a session still `:running` becomes `:failed` ("agent ended without submitting", "agent failed: …", "agent crashed: …"). `{:design_ended, id, status}` goes out exactly once.
7. Human Save → `save_workflow/2` → `Executor.WorkflowStore.add/2` → `{:design_saved, id, name}`. Never overwrites (`:already_exists`), saves once (`:already_saved`), name must pass `valid_name?/1`, renaming changes only the name.

## The agent-facing contract

- **Expected outcomes are `{:ok, map}`**, refusals included: `%{status: "refused", reason: …}`. `{:error, _}` is for bugs (session not found, Registry gone). Same split as the executor's `:tool_result` vs `:tool_error`; don't blur it.
- **Maps the model reads are JSON-shaped:** no structs, tuples, pids or atoms it must understand. Build them in `Report`, not in the Action or `Designer`.
- **Every session-bound function takes the session id from `tool_context`,** never from the model. The model never passes the sample either — `run/2` binds `%{workflow.input => session.sample}`, whatever the agent named its input.
- **The Action's `description:` and schema `doc:` are prompt text.** Changing them changes model behaviour.

## Where to change what

| You want to change | Edit |
| --- | --- |
| how the agent works, spec rules, general behaviour | `@instructions` in `Designer.Agent` |
| what a tool looks like to the agent | the tool module's `definition/0` (description, param/output `doc`, `example`); its place in the prompt is its position in `Karakuri.Toolbox`'s `@tools`. Never hand-write tool docs into the prompt. `Prompt.tools/0` sorts output fields and example keys, so the prompt is the same on every VM boot. |
| which tools the agent sees | `designer?: false` on the entry, or `config :karakuri, :designer_hidden_tools` |
| how an external API is described | `priv/designer/apis/<api>.md`, read whole by `Prompt.apis/0`: the API's name in `config :karakuri, :apis` and paths, never a host |
| when a tool call ends a session, costs a check, is refused | `Karakuri.Designer` |
| what the model sees of a result | `Designer.Report` |
| the model | `config :jido_ai, :model_aliases` (`:capable`: Haiku in dev, Sonnet elsewhere). `Agent.model/0` must match `model:`. |

A real-model run going wrong is first a finding, not a prompt edit: record it in `TODO.md` (see O4, O5, B1) and ask before tuning the prompt, unless the task is prompt tuning.

## jido_ai specifics (2.4.0)

- **`use Jido.AI.Agent` only takes a compile-time `system_prompt:`**, and `ask/3` drops unknown options. The real prompt is swapped in by `RequestTransformer`; the `system_prompt:` in `use` is a placeholder (`false` would mean jido's own default prompt).
- **Only one `request_transformer`.** Chain inside `RequestTransformer`; don't replace it.
- **`tool_context` keys land at the top level of an Action's context.** `:state` is reserved by jido_ai — don't use it.
- **The model sends `spec` as a JSON string.** `Designer` accepts strings or decoded maps.
- **`tool_timeout_ms` defaults to 15 s;** ours is 90 s because a check that waits for an OMA callback takes seconds. A killed dry run leaves no waiter: `Executor.Callbacks` monitors them.
- **Thinking stays on.** The UI shows it as a collapsed "Reasoning" block; the off switch is commented in `Designer.Agent`.
- **Parallel tool calls happen** despite "one tool per turn" (B1). The submit gate exists because of it; anything new that relies on call order needs the same kind of guard.

## Rules that are easy to break

**The Registry is the single owner of sessions.** Every tool call is one `get_and_update` pipeline on the current session; nobody keeps a working copy across calls. Appends are functions of the current value (`[attempt | current.attempts]`), never of a session read earlier — the agent, the task and the LiveView all touch the same session concurrently.

**Update, then broadcast — from the Registry only.** Don't broadcast from `Designer`, an Action or `AgentTask`. Broadcasts are derived in `Registry.changes/2` from the old and new session; a new message kind goes there.

**The Registry never blocks on the agent.** No `ask_sync`/`await` inside it — the agent's tools call the Registry, so it would deadlock on the first tool call.

**Decisions come from the session, never from events.** Events are narrative for the UI. Outcome, checks spent and the submitted workflow are read from the session.

**The gate is code.** Don't add a path that sets `:completed` without a passing `run/2` of the submitted spec on `session.sample`, and don't let the model supply the sample. That includes a guard (`date_window@1`) failing on the sample: the steps after it were never tried, so the design fails, and the UI says why (decided 2026-12-05, M1). Don't loosen the gate for it.

**Budget is ours.** Check budget lives in `Session`; Jido's `max_iterations` is only a backstop. A passing submit is free; every other dry run costs a check.

**The dependency points one way.** The designer calls `Compiler`, `Executor.execute/3` and `Executor.WorkflowStore.add/2`; nothing on the executor side references the designer. Agent visibility (`Prompt.catalog/0`) lives on the designer side so the catalog doesn't read designer config.

**Dry runs are real.** A check runs side-effecting tools for real (POSTs, callbacks). Don't stub them inside `run/2`; the `side_effects?` flag is where a future stub or refusal hooks in (TODO O7).

**No hosts or credentials in the prompt or in a definition.** API references name the API (`api: "oma"`); base URLs and auth live in `config :karakuri, :apis`. The compiler refuses an `http@1` literal url to a configured host.

**Humans review, they don't edit.** Save may rename, never change steps.

## The mock agent

Selected by `config :karakuri, :designer_agent_module`: always in test, in dev when `MOCK_AGENT` is set (`config/runtime.exs`). It calls the real Actions with the real `tool_context`, so budget, dry runs, Registry updates and broadcasts all happen; only the model is fake. Its event stream is lazy, so tool calls interleave with consumption like the real agent's, and it emits the same event kinds — including the ones `AgentTask` drops.

Scenario by requirement text: `"wait"` (blocks until `:go` is sent to the agent task — `DesignerHelpers.release_agent/2`), then `"impossible"`, `"give up"` (one invalid check, no submit), `"ZTD"` (demo 3: IPlan → date guard → WLA → measurement → completion, output `rx_levels`, `statuses`, `work_order_id`; with a `-late-` hostname as sample the check fails at `within_dates` and the submit is refused), `"optical"` (demo 2, calls the mock OMA API), otherwise invalid check → passing check → submit. A new scenario is a new `cond` branch in `script/1` plus a line in the moduledoc. `test/support/fake_agent.ex` is a non-mocked agent with a real process, for testing agent stop/kill.

## Running a design from the shell

```
mix karakuri.design "<requirement>" --sample "<text>"     # or --sample-file path
  --mock           scripted agent instead of the real one
  --generic-only   hide attenuation_composite@1 too (the IPlan tools stay)
  --dump path      write the whole session (inspect, no limits)
```

It serves the endpoint itself (OMA callbacks must reach this VM), so stop `mix phx.server` first. The real agent needs `ANTHROPIC_API_KEY` (`.env.dev`). Real runs cost money — ask before doing more than one. Record findings in a `.project` outcome or `TODO.md`.

## Testing

- **Own Registry per test** where possible: `start_supervised!({Registry, name: nil})`, pass it to every `Designer` function, `async: true`. LiveView tests use the application's Registry, `WorkflowStore` and `Runner` (`async: false`): `Registry.clear()` and `WorkflowStore.reset()` in setup; seed finished sessions with `DesignerHelpers.seed_session/2` / `completed_session/3`.
- **Don't miss events:** start with a `"wait: "` requirement, subscribe to `Designer.topic(id)`, then `DesignerHelpers.release_agent/2`. Wait with `assert_receive {:design_ended, ^id, status}`; for the stream's end, `{:design_event, ^id, %{kind: :request_completed}}`. In a LiveView test, `_ = :sys.get_state(Registry)` after that before rendering.
- **Test `run/2` and `Report` with fixtures** — no Registry, no agent, no network.
- **Tests that hit the mock APIs** (`"optical"`, `"ZTD"`, `http@1`) run `async: false` with `Req.Test.set_req_test_to_shared()` and stub `Karakuri.Executor.Tool.Http` and `Karakuri.Api.OpticalLevelMeasurements` to `KarakuriWeb.Endpoint` (see `optical_demo_test.exs`, and the demo 3 tests in `designer_live_test.exs`). Use a unique device name per test: the mock refuses (HTTP 400) a second measurement of the same device and port while one is running.
- **Prompt changes:** `prompt_test.exs` asserts on what the agent sees (visible/hidden tools, flags, API reference without hosts or credentials, the prompt cache option surviving the transformer). Tests that change app config are `async: false` and restore it in `on_exit`.
- **Assert on statuses and tags, not prose.** Refusal reasons and Report errors are text for the model and will change.
- Never call the real model from `mix test`.
