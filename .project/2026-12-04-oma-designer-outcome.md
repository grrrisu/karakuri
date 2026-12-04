# Outcome: the designer designs workflows against the OMA mock API

- Date: 2026-12-04
- Branch: `design-fano-like` (base: `5f61a2f`, HEAD `473835c`)
- Prompt: `.project/2026-12-04-oma-designer-prompt.md`
- Commit: none yet, the changes are uncommitted. As asked, the previous outcome file is deleted.

## Result

The designer can design, dry-run and submit workflows that use the new tools against the mock OMA API, and the result runs from the UI. Demo 2 works with the mock agent in tests and with Haiku in two real runs (section 7). With only the generic tools, Haiku wired the whole 11-step chain on its second check.

Checks:
- `mix precommit` passes and the **whole suite is green: 229 tests**, across four full runs.
- The boundary grep (`Phoenix|KarakuriWeb|Jido|Designer` in `executor.ex`, `executor/` except `server.ex`, `compiler.ex`, `toolbox.ex`) finds nothing.
- `grep -rn "Process.sleep\|dbg\|String.to_atom" lib test` finds nothing.
- `grep -rn "localhost:4000" lib` finds nothing. The URLs come from `config :karakuri, :attenuation`.

**Numbering:** the prompt's "Next 4" (catalog-driven prompt) and "Next 11" (second demo) are the old mock-apis TODO numbers. In the merged TODO.md they were Next 1 and Next 2. Both are done and removed.

## 1. Compiler: all catalog types
- `type_error/2` covers `string`, `integer`, `number` (integer or float), `boolean`, `map` ("an object"), `list` ("an array") and `any`. An unknown type gives `step "x": param "p" has an unsupported type in the catalog` instead of a crash. `Compiler.types/0` lists the supported types.
- `compile/2` takes `catalog:`. The default is `Toolbox.catalog/0`. Tests use it for the types no catalog param uses yet (`number`, `boolean`, `map`, `list`) and for the unknown type. The "unknown tool" message lists the keys of that catalog.
- Tests in `compiler_test.exs` › "param types":
  - one test per type: the correct literal passes, the wrong one gives `param "<p>" must be <type>`
  - `number` takes integers, and `any` takes every literal
  - `["ref", "x"]` as a `list` or `any` literal is reported as a malformed ref
  - an unknown type is an error
- `toolbox_test.exs` (new) checks that every param and output type is in `Compiler.types/0`.
- **Found on the way:** only `regex@1` had a `module:` in the catalog. A compiled spec with `http@1`, `json@1` and so on would have had `tool: nil`. Every entry has one now, and `toolbox_test.exs` checks that it loads.

## 2. Catalog: flags, uuid@1, the agent's view
- Every entry has `deterministic?` and `side_effects?`, as specified. The Toolbox moduledoc defines both.
- `uuid@1` → `Karakuri.Executor.Tool.Uuid`. It takes no input and outputs `%{uuid: Ecto.UUID.generate()}`.
- `Workflow.example_oma_attenuation/0` now runs `uuid@1` → `template@1` (callback URL) → request body (`c:` = the URL) → `http@1` → `callback@1` (key `{:ref, "callback_key", :uuid}`). The URLs, auth name and timeout come from `config :karakuri, :attenuation`.
- `oma_attenuation_workflow_test.exs` has a new test, "concurrent runs each get their own callback". It runs two workflows through `Executor.execute/3` in parallel tasks, on different ports. Both complete, each callback's `optical_level_measurement_id` matches the id from its own POST, and the keys differ.
- Catalog examples and the `callback@1` description read their URLs from the same config. The `callback@1` example takes its key from `uuid@1` and uses `timeout: 60_000`.
- **Decision 8, for the agent:** `attenuation_elixir@1` has `designer?: false`. The agent's view is `Karakuri.Designer.Prompt.catalog/0`. I put it on the designer side rather than in `Toolbox`, so the executor-side catalog doesn't know the designer's config. It also drops the keys in `config :karakuri, :designer_hidden_tools` (used by `--generic-only`). The compiler still accepts both tools.
- `Toolbox.entry_for_module/1` returns `{:ok, entry} | :error`.
- The `regex@1` output doc now says what the old hand-written block said: with one capture group, the group; with none, the whole match; more than one group is an error. The generated prompt would have lost this otherwise.

## 3. Prompt generated from the catalog
- `Karakuri.Designer.Prompt.tools/0` renders each agent-visible entry:
  - key and description
  - one flag line: "Calls an external system; runs for real when you check. Results differ between runs." / "Results differ between runs." / "Deterministic: …"
  - params with type, required/optional and doc
  - output fields with type and doc
  - the example step as pretty JSON, keys ordered name, tool, input (`Jason.OrderedObject`)
- `Prompt.apis/0` reads `priv/designer/apis/oma_attenuation.md` and fills `{api_url}`, `{callback_url}` and `{auth}` from config. It covers the base URL, the auth name, both endpoints with body and answer shapes (taken from `OpticalLevelMeasurement` and the controller), the "already running → 400" rule, the callback and its params, uuid@1 for the key, and timeout ≤ 60000. It never includes credentials.
- **Runtime, not compile time.** jido_ai 2.4.0 has no per-request system prompt:
  - `use Jido.AI.Agent` only takes a literal or a bare module attribute: `deps/jido_ai/lib/jido_ai/agent.ex`, `__using__/1`, about lines 307–328.
  - `ask/3` → `Request.create_and_send/3` (`request.ex`, lines 196–245) silently drops unknown options such as `:system_prompt`.
  - The `request_transformer` gets the full message list, system message first, on every turn: `reasoning/react/runner.ex`, `build_turn_request/3`, lines 390–415. It can replace `messages`: `apply_request_overrides/3`, lines 437–447.
  - So `Karakuri.Designer.Agent.RequestTransformer` (new) puts `Designer.Agent.system_prompt/0` in place of the system message on every request, then applies `DropPreviousResponseId`. Only one transformer is allowed, and `DropPreviousResponseId` is unchanged.
  - The `system_prompt:` in `use` is now the placeholder "Karakuri workflow designer.". `false` would mean jido's default prompt (`strategy.ex`, `normalize_system_prompt_opt/1`).
  - Config changes and hidden tools therefore apply without recompiling, which is what makes `--generic-only` possible.
- `Designer.Agent.system_prompt/0` is the existing instructions, then "Step tools" + `Prompt.tools/0`, then "APIs" + `Prompt.apis/0`. New rules: a literal list must never start with "args" or "ref"; steps that call external systems run for real, so don't check more often than needed; callback@1's timeout must be at most 60000.
- Deleted the stale `lib/karakuri/designer/system_prompt.md` (old TODO Next 1).
- Tests in `designer/prompt_test.exs`:
  - every agent-visible key is listed and `attenuation_elixir@1` is not
  - http@1 says it runs for real
  - hidden tools from config are left out
  - `apis/0` has the configured URLs and auth name, with no leftover placeholder
  - `apis/0` contains no credential value: every `Tool.Http` credential, its parts split at `:`, and the `api_basic_auth` password
  - the transformer replaces or adds the system message and still drops `previous_response_id`

## 4. Timeouts
- `tool_timeout_ms: 90_000` in `Designer.Agent`. It is a top-level option of `use Jido.AI.Agent`: `agent.ex` line 339, `Keyword.get(opts, :tool_timeout_ms, 15_000)`.
  - What a timeout does: `jido_action/lib/jido_action/exec.ex`, `execute_action_with_timeout/5`, kills the action task. It becomes a retryable `:timeout` error (`jido_ai` `turn.ex`, `format_error/2`), retried once by default, so the worst case is about 2 × 90 s, before the model sees it.
  - The stream inactivity timeout follows it: `tool_timeout_ms + 60_000`, in `config.ex`, `stream_timeout/1`.
  - `use Jido.AI.Agent` doesn't validate options, so a typo here would be silently ignored.
- `Callbacks` already monitors each waiter and drops it on `:DOWN`. A new test in `designer/run_test.exs` runs `Designer.run/2` with a spec that waits on a uuid key, kills the process with `:brutal_kill` (as Jido does on timeout), and asserts the waiter is gone.
- The `mix karakuri.design` wait went from 120 s to 300 s.

## 5. Review page: what ran for real
- `DesignerLive.Components.dry_run_notes/1` renders:
  - `#side-effects-note`: "This dry run called external systems: <keys>."
  - `#nondeterministic-note`: "Results will differ between runs."
  - Both take an `id_prefix`.
- **Review:** the flags are read from the compiled workflow's step modules through `Toolbox.entry_for_module/1` (`workflow_tools/1`).
- **Each attempt in the timeline** (`#attempt-<n>-side-effects-note`, passed and failed only): the flags are read from the spec's tool keys, **only for the steps that ran**, i.e. the steps in the result. An invalid spec ran nothing and gets no note.

## 6. Demo 2
- The mock agent picks the new scenario when the requirement contains "optical": check, then submit `json@1` (device, port) → `attenuation_composite@1` → `["ref", "measure", "status_messages"]`.
- `designer/optical_demo_test.exs` (new, not async, shared `Req.Test` stubs into the endpoint):
  - the session completes, and the `measure` step has an integer `measurement_id`
  - saving works
  - the saved workflow runs through `Executor.Server` with port "7" and finishes with two status messages
  - The test asserts on the step records, not `execution.status`: `Server` sets the final status only when the task result arrives, which can come after the `:workflow_finished` broadcast (S3).
- `designer_live_test.exs`, "demo 2": the review shows `#side-effects-note` naming `attenuation_composite@1`, and `#nondeterministic-note`; attempt 1 shows its own note. A regex-only design shows none.

## 7. Real-model runs
**The mix task now serves the endpoint itself.**
- Before, it only started the app, and dev has `server: false`, so nothing listened. If `mix phx.server` ran beside it, the callbacks went to that other VM and the dry run waited forever.
- It now sets `server: true, watchers: []` on the endpoint before `app.start`.
- New flag: `--generic-only`.
- The report has a `tools:` line.
- The README has a "Designing from the command line" section.

**PORT fix.** A server was already on port 4000, so I ran on 4001.
- `PORT` already moved the endpoint (runtime.exs), but the attenuation URLs stayed on 4000. A second server would have called the first one, and the callbacks would have landed there.
- `runtime.exs` now points `api_url`/`callback_url` at `PORT` when it is set, outside test.

Command: `PORT=4001 mix karakuri.design "Measure the optical levels of the given port and return the rx levels with their status." --sample '{"device": "ipd-504", "port": "2"}' [--generic-only] --dump …`. Model: `:capable` → `anthropic:claude-haiku-5-5`.

### Run 1: composite available
- **Picked `attenuation_composite@1`: yes.**
- Completed, 3 of 3 checks, 5 LLM calls, 30,079 input / 1,906 output tokens, 18.5 s.
- Attempts:
  1. invalid: `step "measure": unknown arg "device" (available: measurement_request)`, and the same for `port`. It treated the JSON sample's fields as separate args. The message pointed it straight at the one input.
  2. failed at `measure`: `tool_result: device and port are required`. It used one `json@1` with `paths: "device, port"` and passed `value` as device and **`values` (the list)** as port. The compiler can't see this (ref types aren't checked), and the tool's message doesn't say port was a list. The trace still showed `values: ["ipd-504", "2"]`, and it fixed it.
  3. passed: `json@1` ×2 → `attenuation_composite@1`. It submitted after that, with 0 checks left.
- Output: `["ref", "measure", "results"]`, the full result objects (rx, status and more) rather than rx + status only.

### Run 2: `--generic-only`
- **Haiku wired it on its own: yes, within budget.**
- Completed, 2 of 3 checks, 4 LLM calls, 29,434 input / 3,989 output tokens, 25.1 s.
- Attempts:
  1. invalid: the same arg mistake (`["args", "device"]` / `["args", "port"]` in the request body template), with the same compiler message.
  2. passed: 11 steps: `json@1` device, `json@1` port, `uuid@1`, `template@1` callback URL, `template@1` request body (`encoding: "json"`), `http@1` POST, `json@1` id, `callback@1` (key from uuid, timeout 60000), `template@1` details URL, `http@1` GET, `json@1` `optical_level_measurement.optical_level_results`. Everything else was right the first time: the uuid → callback wiring, JSON encoding of the body, auth name, timeout.
- Output: again the full `optical_level_results`, not rx + status.

### What the runs show (written down, not tuned)
Recorded in TODO.md › OMA designer:
- **O1 — base URLs as literals.** Both runs copied `http://localhost:4001/...` from the API reference into the workflow. A saved workflow is tied to the environment it was designed in. Proposal: named base URLs in config like credentials (`http@1` `api: "oma"` + path).
- **O2 — ref types.** Run 1's failed check would have been a free compiler error if ref field types were checked against param types.
- **O3 — vague tool input errors.**
- **O4 — JSON sample read as several args.** Cost a check in both runs. One prompt line would probably fix it; not added, as asked.
- **O5 — output is a superset** of what was asked, in both runs.
- **O6 — the "unknown tool" message lists hidden tools** to the agent.
- **O7 — `side_effects?` is shown, not enforced.**

## Docs
- **KARAKURI.md:**
  - Demo step 2 is the optical-level demo
  - the flags table and uuid callback keys
  - "The dry run is real" (policy, timeout, waiter cleanup)
  - "Which tools the agent sees" (decision 8 for the agent)
  - the runtime-generated prompt
  - the literal-list decision replaces "the compiler should reject such a tool"
  - compiler types
  - the open question is now O1
- **TODO.md:**
  - Next 1 (catalog prompt) and Next 2 (second demo) are done and removed; decision 5 is removed (decided)
  - decision 8 is updated
  - four new "Decided" lines
  - new section "OMA designer" (O1–O7)
  - Next is now O1, O2
  - the Later item on side effects is updated
- **The `karakuri-executor` skill:** the tool list, `Callbacks`, the catalog fields and flags, the prompt being generated (no more hand-edited "Step tools" block), and no fixed callback keys.

## Files
- New:
  - `lib/karakuri/executor/tool/uuid.ex`
  - `lib/karakuri/designer/prompt.ex`
  - `lib/karakuri/designer/agent/request_transformer.ex`
  - `priv/designer/apis/oma_attenuation.md`
  - `test/karakuri/toolbox_test.exs`
  - `test/karakuri/designer/prompt_test.exs`
  - `test/karakuri/designer/optical_demo_test.exs`
- Deleted: `lib/karakuri/designer/system_prompt.md`
- Changed:
  - `compiler.ex`, `toolbox.ex`, `executor/workflow.ex`
  - `designer/agent/agent.ex`, `designer/agent/mock_agent.ex`
  - `karakuri_web/live/designer/{components,show}.ex`
  - `mix/tasks/karakuri.design.ex`
  - `config/runtime.exs`
  - tests: `compiler_test`, `designer/run_test`, `oma_attenuation_workflow_test`, `designer_live_test`
  - docs: `README.md`, `KARAKURI.md`, `TODO.md`, the skill
