# Prompt: designer backend for the UI (gate, live events, Save)

- Date: 2026-12-04
- Branch: `designer-workflow-2` (base: `641fb75`)
- Follows: `2026-12-04-agent-spike-outcome.md`
- When you write your outcome to `.project/2026-12-04-designer-backend-outcome.md`, **delete the previous outcome file**. `.project` only keeps the most recent prompt and outcome.

---

You are working in **Karakuri**. Follow `AGENTS.md`, including **no git writes**. Read these first:
- `KARAKURI.md`, sections "Seeing what the agent does", "Who calls whom" and "Outcomes"
- TODO.md, items M2, N5, R6 and P1–P5
- `.claude/skills/karakuri-executor/SKILL.md`
- `.project/2026-12-04-agent-spike-outcome.md`, especially B4.3 (event shapes)

## Goal

Everything the designer LiveView (the next step) needs, built and tested **without** the UI:

1. The submit gate can't be bypassed by parallel tool calls (P1).
2. A page that subscribes to `"design:<session_id>"` sees the agent's progress live and the session's end state (M2).
3. A completed design can be saved as a workflow, and an existing name is refused, never overwritten.

No LiveView, no templates and no router changes in this step.

## Rules

- **Update the session, then broadcast**, always in the Registry. No other process broadcasts design events.
- **Decisions are only made from the session**, never from the event stream. Events are narrative for the UI.
- The executor (`Karakuri.Executor`, `Workflow`, `Execution`, `Tool.*`, `Karakuri.Compiler`, `Karakuri.Toolbox`) must not reference the designer, Jido, Phoenix or KarakuriWeb. `Karakuri.Executor.Server` may use PubSub, but it still must not reference the designer.
- The designer calls the run-time side in exactly one place: `save_workflow`.
- Never `String.to_atom` on model or user input. Session updates are function updates through the Registry.
- Tests use `assert_receive` / monitors / `:sys.get_state`, never `Process.sleep`.
- Look up any Jido / jido_ai / req_llm API in `deps/` before you use it, and name the file and function in the outcome.

## Tasks

### 1. The submit gate requires a passing check (P1)

In `Karakuri.Designer.submit_workflow/3`, before running anything:
- Refuse a submit unless `session.attempts` has an attempt with `result.status == "passed"` whose spec is **equal after JSON decoding** to the submitted spec. Compare `Jason.decode/1` results so whitespace and key order don't matter. If the submitted spec doesn't decode, it is a normal failed submit (A1 rules: costs a check).
- Refusal: `Report.refused("submit a spec only after check_workflow passed for it")` with `accepted: false`. It **costs nothing** and doesn't end the session.
- With a matching passed attempt, the rest stays as it is: re-run `run/2` as the gate, and complete the session or treat it as a failed submit (A1).
- Read `attempts` inside the same `:running`-guarded function update that completes the session, so a check finishing concurrently can't slip in between.

Update `SubmitWorkflow`'s description: submit only a spec that passed `check_workflow` in an **earlier** turn. Add one line to the agent prompt's "How to work": *"Call one tool per turn, and wait for its result before the next call."*

Tests in `designer_test.exs`:
- a submit with no passed check is refused without spending a check
- check passes, then submitting the same spec reformatted (different whitespace and key order) is accepted
- check passes for spec A, then submitting spec B is refused
- the existing A1 tests still pass. Adapt them so a submit is preceded by a passing check where needed.

### 2. Live design events on `"design:<session_id>"` (M2)

**Registry state (N5 first).** Restructure the Registry state to `%{sessions: %{id => session}, tasks: %{ref => session_id}}`:
- `agent_task` stays on the session only if something outside the Registry needs it. Otherwise remove it, and keep the `%Task{}` in Registry state (`tasks`).
- `agent_pid` stays on the session, because `AgentTask.stop_agent/1` uses it.
- Finding a session by task ref is then a map lookup, not a scan.

**Forwarding.**
- `AgentTask.append_events/3` sends each kept event as `GenServer.cast(registry, {:agent_event, session_id, event})` instead of a `get_and_update` call. A cast, so a slow Registry never blocks the stream.
- Additionally drop `:checkpoint` and `:keepalive` (UI noise, see the outcome's B4.3).
- The Registry appends the event to `messages` and then broadcasts it.

**Topic and messages.** `Karakuri.Designer.topic(session_id)` returns `"design:" <> session_id`. All broadcasts go through one private function in the Registry. Message shapes are a fixed contract; document them in the Registry's moduledoc:

| Message | When | Payload |
| --- | --- | --- |
| `{:design_event, session_id, event}` | every forwarded agent event | the event map, unchanged |
| `{:design_checked, session_id, attempt}` | after `check_workflow` or a failed `submit_workflow` records an attempt | the attempt map `%{spec, result, submitted?}` |
| `{:design_ended, session_id, status}` | the session leaves `:running` (completed, impossible, failed) | `:completed \| :impossible \| :failed` |
| `{:design_saved, session_id, workflow_name}` | `save_workflow` succeeded | the stored name |

How to get there:
- `Designer.check_workflow/3`, `submit_workflow/3` and `report_impossible/4` currently update the session through `Registry.get_and_update/3`. Add an optional broadcast to the Registry's update path so the broadcast happens **inside** the Registry, right after the write. For example, `get_and_update(registry, id, fun, broadcast: fn old, new -> [messages] end)`, or dedicated Registry calls like `record_attempt/3` and `end_session/3`. Choose whichever is simpler, and explain the choice.
- `:design_ended` must fire **exactly once** per session, whichever path ended it: submit, impossible, a failed submit at 0 checks, the task ending or the task crashing.

**Event payload size.** `:tool_started` and `:llm_completed` carry the full spec and thinking. Broadcast them unchanged; the UI decides what to show. But store events in `messages` with `data.reasoning_details` removed (encrypted and useless to us). Keep `thinking_content`.

Tests in `registry_test.exs`, using the mock and `Phoenix.PubSub.subscribe(Karakuri.PubSub, Designer.topic(id))`:
- **Race:** to subscribe before the first event, start the session with a mock scenario that waits for a message before it begins. Add a `"wait"` scenario, as `FakeAgent` does, and send it a go message after subscribing.
- Happy path, in order: `:design_event` (request_started) … `:design_checked` (invalid) … `:design_checked` (passed) … `:design_ended :completed`. Assert the order of the `:design_checked` / `:design_ended` messages, not of every event.
- impossible → `:design_ended :impossible`, exactly once (`refute_receive` a second one)
- give up → `:design_ended :failed`, exactly once
- `:llm_delta`, `:checkpoint` and `:keepalive` are never broadcast
- a session's `messages` hold no `reasoning_details`

Also fix R6 in `lib/karakuri/application.ex`: start `Phoenix.PubSub` **before** `Karakuri.Executor.Server`, the designer `Task.Supervisor`, `Designer.Registry` and `Designer.Jido`.

### 3. Save, refusing name collisions

**Executor side.** Add `Karakuri.Executor.Server.add_workflow(workflow) :: :ok | {:error, :already_exists}`. It's a call that stores only if no workflow with that name exists, decided atomically inside the Server. Keep `put_workflow/1` as it is for the seeded example. Test it in `server_test.exs`.

**Designer side.** `Karakuri.Designer.save_workflow(session_id, name \\ nil, registry \\ Registry)`:
- Only for a `:completed` session. Otherwise `{:error, :not_completed}`.
- `name` defaults to `session.workflow.name`, the model's name. A name given by the user must match `~r/^[a-z][a-z0-9_]*$/`, max 64 characters. Otherwise `{:error, :invalid_name}`. Renaming changes only `%Workflow{name: …}`. The steps are never touched (humans don't edit definitions).
- Calls `Executor.Server.add_workflow/1` with the possibly renamed workflow. `{:error, :already_exists}` is returned to the caller **unchanged**; the UI will show the name field again.
- On `:ok`, the session gets `saved_as: name` (new field on `Session`), the Registry broadcasts `{:design_saved, id, name}`, and the function returns `{:ok, name}`.
- Saving a session twice returns `{:error, :already_saved}`.

Tests in `designer_test.exs`. Use a per-test Executor Server (`start_supervised!({Karakuri.Executor.Server, name: nil})`), passed as a further optional argument or through the existing name option. Choose one and keep it consistent.
- save with the model's name → stored, `{:ok, name}`, broadcast received
- save when the name exists → `{:error, :already_exists}`, nothing changed on either side
- save with a valid new name → stored under that name with identical steps
- invalid name → `{:error, :invalid_name}`
- not completed → `{:error, :not_completed}`
- second save → `{:error, :already_saved}`
- **the saved workflow runs on the executor** with a new input, without any designer process involved. This is the PoC claim. Stop the designer Registry first, then start the run.

### 4. Small cleanups

- **`CheckWorkflow` debug log:** log only `Map.take(context, [:session_id, :agent_id])`.
- **P4:** configure `:react_token_secret` as jido_ai expects it (look it up). In `runtime.exs`, read it from `JIDO_REACT_TOKEN_SECRET`. It is required in prod (raise if missing, like `SECRET_KEY_BASE`) and optional in dev and test. Add the variable to the README's env section.
- **P5:** find out how to turn thinking off for the Anthropic request (`deps/req_llm` provider options) and **add it commented out** next to `request_transformer:` in `Designer.Agent`, with a one-line note. Don't enable it. Whether thinking is the UI's narrative gets decided with the LiveView.
- **P2 re-test:** if the API key is set, run `mix karakuri.design` for the invoice case twice, and report whether the model now checks before submitting and whether it still calls tools in parallel. If the key isn't set, say so.

## Done when

- `mix precommit` passes and the whole suite is green.
- The boundary grep from the previous prompts finds nothing.
- `grep -rn "Process.sleep\|dbg\|String.to_atom" lib/karakuri/designer lib/karakuri/executor test/karakuri/designer*` finds nothing.
- The Registry moduledoc documents the four broadcast messages.
- In KARAKURI.md:
  - "Seeing what the agent does" and "Who calls whom" match the real message names.
  - Add the submit gate rule and the Save rename rule (refuse on collision, the user may rename, steps unchanged).
  - Answer the open question "name collision" there and remove it from the open questions.
- In TODO.md: mark P1, P4, M2, N5 and R6 done, and P2 re-tested. Add anything new under a "Designer backend" bugs heading.
