# Karakuri — TODO

Last reviewed against `runner` @ `8bb9613` (plus the runner refactor) on 2026-12-05. Concept lives in [KARAKURI.md](KARAKURI.md). Done and fixed items are removed; git history and the `.project` outcomes have them.

## Decided

- **2026-12-05 — Persistence is out of scope for the PoC; the store stays in memory. Ecto/Postgres stays configured but unused.** `mix setup` / `mix test` still need a running Postgres.
- **2026-12-05 — Workflows may have named outputs** (Z1): `"output"` is one ref or an object of named refs, compiled to `[{name, ref}]` in the spec's order; a run's output is then a map from name to value (a failed run keeps the names that resolved). The agent's prompt shows the object form and asks for the data the requirement is about, not a status, and only what it asks for.
- **2026-12-05 — The run page shows the result and the data flow:** a result panel (status, duration, named outputs, where a failed run stopped) and step cards with each input's source and value, shared with the designer's dry run.
- **2026-12-05 — Tools describe themselves.** Each tool module implements `definition/0` (its catalog entry); `Karakuri.Toolbox` lists the modules in prompt order and caches the catalog in `:persistent_term`.
- **2026-12-05 — `Executor.Server` is split** into `Executor.WorkflowStore` (workflows only, in memory) and `Executor.Runner` (runs, executions, broadcasts). Decision 6 is resolved: `Runner` is the only executor module that uses PubSub. Fixed on the way: E1 (input errors finish an announced step), E2 (`:workflow_finished` carries `%{status, output}`), E5, E6, S3 (update, then broadcast), S4 (the runner has no reset; a store reset doesn't touch runs).
- **2026-12-05 — `order` is gone** from `Workflow.Step` and `Execution.Step`; refs define the order.
- **2026-12-05 — The generated prompt is the same on every VM boot:** `Prompt.tools/0` sorts output fields and example keys (atom-keyed map order changes between boots since OTP 26).
- **2026-12-05 — The mock APIs are stateless** (except OMA's running measurements). The IPlan PATCH answers with the completed work order but stores nothing; a WLA ZTD start can be repeated. Failure cases come from the hostname: `-early-`, `-late-`, `-done-`, `-ztdfail-` (KARAKURI.md › Designer).
- **2026-12-05 — M1: a guard that fails on the sample fails the design.** The submit gate stays strict; the New form's hint and `#failed-check` on a failed session explain it.
- **2026-12-05 — The prompt no longer asks that every step's output be used** (Z2). Guards and steps that act on another system (`date_window@1`, `wla_ztd_start@1`, `iplan_complete_work_order@1`) are there for their effect. "Fewest steps that do the job" stays.
- **2026-12-05 — Demo 3 needs no Netcracker:** the ZTD start goes to WLA, which is synchronous. The ESN is a literal in the definition (any value works for the PoC).
- **2026-12-05 — APIs are named in config** (`config :karakuri, :apis`, `:callbacks`); `http@1` takes `api` + `path`, the domain tools call their API by name, and the compiler refuses a literal url to a configured host. Definitions and API references never carry a host or a secret (KARAKURI.md › Workflow definition).
- **2026-12-05 — Callbacks use `callback_url@1`** (key + URL); `uuid@1` stays for other ids.
- **2026-12-05 — Only `inProgress` work orders are of interest.** `iplan_work_order@1` filters on `$.state == "inProgress"` and returns the requested dates.
- **2026-12-05 — A condition is a guard tool** that fails the step when it doesn't hold. `date_window@1` passes when now is between `requestedStartDate` and `requestedCompletionDate`, both limits included.
- **2026-12-05 — The work order update is a PATCH to `state: "completed"`** (`iplan_complete_work_order@1`).
- **2026-12-05 — Check reports are compact:** output fields over 1500 bytes of JSON reach the agent as a summary; the execution keeps the full values.
- **2026-12-05 — A dry run compiles against the agent's catalog** (`Prompt.catalog/0`); hand-built workflows against the full one.
- **2026-12-05 — Prompt caching is on** for the agent (`anthropic_prompt_cache: true`).
- **2026-12-05 — `--generic-only` hides only `attenuation_composite@1`.** The IPlan tools are the only documented way to find a work order. `wla_ztd_start@1` and `iplan_complete_work_order@1` stay visible too: each is one call, and an executor test covers the generic `http@1` form of both.
- **2026-12-04 — The second demo is the optical level measurement** against the mock OMA Attenuation API (KARAKURI.md › Demo).
- **2026-12-04 — Dry runs are real.** A check calls the (mock) API for real; nothing is stubbed. Tools declare `deterministic?` and `side_effects?`; the prompt and the review page show them, nothing else acts on them yet.
- **2026-12-04 — A literal list starting with `"args"`/`"ref"` is always a ref**, for every param type. The prompt forbids such literals instead of the compiler rejecting tools.
- **2026-12-04 — The agent's prompt is generated at runtime** from the catalog and `priv/designer/apis/*.md`, swapped in by `Designer.Agent.RequestTransformer`.
- **2026-12-04 — Save refuses name collisions**, never overwrites; the user may rename (only the name, never the steps). The model's name must pass the same rule (`Designer.valid_name?/1`).
- **2026-12-04 — The dry run shows on review** via `workflow_steps`; each check also appears in the design timeline.
- **2026-12-04 — Thinking stays on**; the UI shows it as a collapsed "Reasoning" block. The off switch is commented out in `Designer.Agent`.
- **2026-12-04 — Model per environment:** the agent uses `:capable`; dev maps it to Haiku, every other env to Sonnet (`config :jido_ai, :model_aliases`).
- **2026-12-04 — The compiler lives on the executor side** (`Karakuri.Compiler`); the regex tool compiles string patterns itself (`"u"` flag).
- **2026-12-04 — `tool_context` lands at the top level** of an Action's context; the model sends `spec` as a JSON string (decisions 1a, 1c).
- **2026-10-22 — Arg naming:** the agent names the workflow's input; `Designer.run/2` binds the session's sample to that name. The agent never supplies the value. Arg names are strings end to end.
- **2026-10-19 — Ref syntax:** `["args", "key"]` and `["ref", "step", "key"]`. See KARAKURI.md › Workflow definition.
- **2026-10-19 — Jido is the designer agent**, design time only: a ReAct agent that tests its own workflows through tools; the human reviews and saves.
- **2026-10-19 — `Karakuri.Designer`** is the context; `Designer.Registry` owns sessions and agent tasks; `Karakuri.Executor.WorkflowStore` keeps workflows, `Executor.Runner` runs them (since 2026-12-05; before, one `Executor.Server`). `Designer.save_workflow` → `WorkflowStore.add` is the only call across.

## Decisions needed

**1d. Cancel a running design** (app → agent). The page can only wait today (U1). Stop the agent and end the session as failed; decide whether a cancelled design counts as failed or gets its own status.

**4. Are tools `Jido.Action`s?** Tempting: actions bring schema validation and convert to LLM tool format, which is what `Toolbox` hand-builds. But the executor would then depend on `jido_action`. Recommendation: no for the PoC; keep `Karakuri.Executor.Tool` and `Toolbox` as they are.

**8. Domain tools: composite definition or Elixir?** *For the agent, decided 2026-12-04:* it sees `attenuation_composite@1` only; `attenuation_elixir@1` has `designer?: false` and stays for hand-built workflows. The question below is still open for how the next domain tool is built. Since 2026-12-04 both exist side by side with the same input and output: `attenuation_composite@1` (a workflow definition of `template@1`/`http@1`/`json@1`/`callback@1`, run by `Tool.Composite`) and `attenuation_elixir@1` (a `with` chain calling the same tools). Keep both until it's clear where it goes. Composite: the next domain tool is data, and could come from JSON once the compiler exists, or from the designer. Elixir: shorter, can compute, and custom steps in between (retry on "already running", polling fallback when no callback, pre/post comparison) are plain code. Either way the inner steps are invisible in the execution today; a trace inside the step record would fix that for both without breaking the one-to-one step rule.

## Next — in order

1. ~~**Step 8: WLA ZTD mock, IPlan completion and demo 3.**~~ Done 2026-12-05 (`.project/2026-12-05-ztd-demo-outcome.md`).

## Bugs

### Designer UI

- **U1. No way to stop a running design.** See decision 1d.
- **U2. Late-mount timeline placement is a heuristic.** On a page opened mid-design, each attempt is placed after the `tool_completed` whose result status is passed/invalid/failed. A failed submit at 0 checks returns `refused` but records an attempt; it lands at the end instead. Timestamps on attempts would make this exact.
- **U3. LiveView tests seed sessions with `:sys.replace_state`** on the application's Registry (`DesignerHelpers.seed_session/2`), because the pages use the global Registry. If the Registry state shape changes, update the helper.
- **U4. The start-error flash shows `inspect(reason)`** on `/designer`. Fine for the PoC; a user-facing message once the failure cases are known (no API key, Jido start failure).
- **U5. Sessions and their messages grow without bound** — one real design stores ~15–20 events with full `:llm_completed` data, thinking included. See Later (expire sessions).
- **U6. Not done in the run-page step (2026-12-05):** the workflow list as cards (description, step count, last run status); Reset with a confirmation; a top nav; a Stop button for running designs (U1).

### Designer backend

- **B1. The model still makes parallel tool calls.** In one of two invoice runs it called `check_workflow` twice in the same turn with the identical spec, despite "Call one tool per turn" in the prompt — a wasted check. Options: refuse (free) a check whose spec equals an earlier attempt's, the same comparison the submit gate uses; or turn off parallel tool use for the agent (Anthropic `disable_parallel_tool_use`, not looked up yet).
- **B2. Two concurrent saves with different names can both store.** `save_workflow` checks the session, adds to the `WorkflowStore`, then marks `saved_as`; the three aren't one atomic step. Harmless with one user per session; a claim-then-add (with rollback on `:already_exists`) would close it.
- **P3. jido_ai 2.4.0 + req_llm 1.28.0 break every Anthropic request after the first LLM call:** the runner sends `previous_response_id` back as a provider option and the Anthropic provider rejects it. Worked around with `Designer.Agent.DropPreviousResponseId` (a `request_transformer`). Remove it when a jido_ai release only sets the option for providers that support it.
- **R4. Name.** In Elixir, `Registry` means a process registry, and `alias Karakuri.Designer.Registry` shadows the stdlib `Registry`. If sessions become one process each, the names collide. `Designer.Sessions` would say what it is.
- **R5. `get_and_update/3` returns the updated value**, while `Map.get_and_update`, `Agent.get_and_update` etc. return `{get, update}`. `update_session/3` would avoid the surprise.

### OMA designer

From the two real-model runs of demo 2 on 2026-12-04 (`.project/2026-12-04-oma-designer-outcome.md`).

- **O5. The output was the whole `results`, not rx + status.** Both runs returned the full result objects instead of the rx levels with their status. A superset, so the reviewer has to notice. Seen again on 2026-12-05 (M2). Addressed by the prompt rule of 2026-12-05 ("Output the data the requirement is about … Return only what it asks for, not whole objects") and named outputs; open until a real-model run confirms it.
- **O7. `side_effects?` is shown, not enforced.** Against a real API a check would really act. See Later.

### Multi-API

From the three real-model runs of the IPlan requirement on 2026-12-05 (`.project/2026-12-05-multi-api-platform-outcome.md`).

- **M1. Decided 2026-12-05: strict gate, explained in the UI** (see Decided). Was: a guard that fails on the sample ends the session as failed. With `ipd-late-olt-fh-01` the agent's first check halted at `date_window@1`, exactly as it should. Submit needs a passing check, and the requirement isn't impossible, so the agent explained it in text and ended; the session is `failed` ("agent ended without submitting"). Options: let a dry run that halts at a guard (a catalog flag `guard?: true`) count as passing for the gate, shown as such on review; or ask for a second sample that passes the guard. Decide before demo 3, whose samples will hit guards.
- **M2. The generic-only run returned the raw details body** (`["ref", "results", "body"]`, a JSON string) instead of the parsed results or rx + status. Same family as O5; addressed by the same prompt rule, open until a real-model run confirms it.
- **M3. The url guard covers `http@1` literals only.** A `template@1` literal that builds a full URL to a configured host, then fed into `url` as a ref, passes. Not seen in the runs: the prompt no longer shows hosts.
- **M4. API references name APIs as written.** `priv/designer/apis/*.md` say `api: "oma"`; renaming a key in `:apis` needs the reference edited too. `prompt_test.exs` checks every configured name appears.

### ZTD demo

From the three real-model runs of demo 3 on 2026-12-05 (`.project/2026-12-05-ztd-demo-outcome.md`).

- **Z3. The ESN is a literal.** Every saved demo 3 workflow carries `"ESN-POC-0001"`. Before a real WLA, the ESN needs a source: probably a characteristic of the work order's device, read with `tmf_reader@1` (a new property).
- **Z4. `WLA_BASE_URL` isn't read.** `"wla"` in `:apis` follows `PORT` like the other mocks. For a real WLA, `runtime.exs` would take its base URL (and credentials) from the environment; the same holds for OMA and IPlan.
- **Z5. Stateless mocks diverge from the real systems.** A real IPlan would refuse to complete a work order twice (409), and a real WLA a second start while one runs. The mocks only do that for `-done-` / `-ztdfail-` hostnames. Fine for demos; a test against a real system will see it.

## Later (post-PoC)

- Remove or expire finished design sessions (today they live until restart).
- Execution history and per-execution URLs (today: one execution per workflow name, a global run lock).
- File inputs, `pdf2text`, blob refs instead of raw payloads.
- `failure_kind` on the designer session (never compiled / dry run kept failing / model errored).
- Deterministic flag per workflow, shown in the UI.
- Side-effecting tools against real APIs: the dry run fires them on sample data. `side_effects?` is declared (2026-12-04); a stub or a refusal per environment is still missing.
- Approved extracted values recorded as the fixture's expected output → regression test.
- Compile-time boundary check that the executor doesn't reference `Phoenix.*` / `KarakuriWeb` / designer; `Executor.Runner` is the one exception for PubSub.
- Example workflows as JSON in `priv/workflows`, loaded through the compiler (refactoring review, item 4).
- An `Apis.request_json` helper for the domain tools, and deleting `attenuation_elixir@1` (refactoring review, item 5).
- Mock-agent scenarios as data, splitting `DesignerLive.Show`, and a `MockApiCase` for tests (refactoring review, item 6).
- Versioning, Oban, Reactor.
