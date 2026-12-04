# Outcome: designer backend for the UI (gate, live events, Save)

- Date: 2026-12-04
- Branch: `designer-workflow-2` (base: `641fb75`)
- Prompt: `.project/2026-12-04-designer-backend-prompt.md`
- Commit: none yet. The changes are uncommitted, and TODO.md uses `<hash>` as a placeholder. As asked, the previous outcome file is deleted.

## Result

Everything the designer LiveView needs is built and tested without a UI:
- **Gate:** the submit gate needs a passing check of the same spec, so parallel tool calls can't bypass it (P1).
- **Live events:** a page subscribed to `"design:<id>"` sees the agent's events and the session's end, live (M2).
- **Save:** a completed design is saved to the executor side. An existing name is refused, never overwritten.

**The PoC claim is tested:** a saved workflow runs on `Karakuri.Executor.execute/3` with a new input after the designer Registry has been stopped.

Checks:
- `mix precommit` passes with the **whole suite green: 124 tests**. I ran the designer tests five times and the full suite three times; all runs passed.
- The boundary grep finds nothing, and `Executor.Server` doesn't reference the designer.
- `grep -rn "Process.sleep\|dbg\|String.to_atom" lib/karakuri/designer lib/karakuri/executor test/karakuri/designer*` finds nothing. To get there I replaced `Executor.Server`'s `dbg` call with `Logger.warning` and deleted two commented-out `dbg` lines.

## 1. Submit gate (P1)

`Designer.submit_workflow/3`:
- **Before running anything,** `checked/2` looks for an attempt with `result.status == "passed"` whose spec equals the submitted one after `Jason.decode/1`. Without one, the reply is `Report.refused("submit a spec only after check_workflow passed for it")` plus `accepted: false`. That costs nothing, and the session keeps running.
- **A spec that doesn't decode** skips the gate, then fails the run as `invalid` and costs a check under the A1 rules.
- **The same check runs again inside the `:running`-guarded update that completes the session,** as the prompt asks. Attempts are only ever prepended, so the early read can't be invalidated later. The second read just makes the guarantee local to the write.
- **A map spec** is normalised through `Jason.encode!/1` → `decode`.

Other changes:
- `SubmitWorkflow`'s description now says: only submit a spec that passed `check_workflow` in an earlier turn; any other spec is refused.
- The agent prompt's "How to work" has the new line: *"Call one tool per turn, and wait for its result before the next call."*
- Every attempt map now carries `submitted?: boolean`, as in the broadcast contract. It used to be `submitted: true` on failed submits only.

Tests in `designer_test.exs`:
- A submit with no passed check is refused at no cost. A *failed* check doesn't count either.
- After a check passes, the same spec reformatted (keys in reverse order via `Jason.OrderedObject`, pretty-printed) is accepted.
- A passed check for spec A, then submitting spec B, is refused.
- The A1 tests are adapted. A failing submit now uses an undecodable spec (`"{not json"`), the only kind a passed check can't cover, and still costs a check and ends the session at 0. The "passing submit with 0 checks left" test is unchanged.

## 2. Live design events (M2, N5, R6)

### Registry state (N5)
- The state is `%{sessions: %{id => session}, tasks: %{ref => {session_id, %Task{}}}}`.
- `AgentTask.start/2` returns `{:ok, session, task}`, and the Registry keeps the task.
- `agent_task` is **removed from `Session`**. Nothing outside the Registry needs it any more, because the mix task and the tests wait on broadcasts.
- `agent_pid` stays on the session, for `AgentTask.stop_agent/1`.
- Finding a session by task ref is `Map.pop(state.tasks, ref)`.
- The prompt says `tasks: %{ref => session_id}`. I store `{session_id, task}` because `clear/1` and `terminate/2` need the `%Task{}` for `Task.shutdown/2`.

### Forwarding
- `AgentTask.forward_events/3` consumes the stream and calls `Registry.agent_event/3`, which is a `GenServer.cast(registry, {:agent_event, session_id, event})`.
- Dropped before forwarding: `[:llm_delta, :checkpoint, :keepalive]`.
- The Registry appends the event to `messages` with `data.reasoning_details` removed (`thinking_content` stays), then broadcasts the event **unchanged**.
- Events for an unknown session are ignored.

### Broadcasts: one place, derived from the write
I chose neither a `broadcast:` option nor dedicated `record_attempt`/`end_session` calls. Instead, **every session write in the Registry goes through `put_session(state, old, new)`**, which stores `new` and then broadcasts what changed between `old` and `new`:
- more attempts → `{:design_checked, id, hd(new.attempts)}`
- `old.status == :running` and `new.status != :running` → `{:design_ended, id, new.status}`
- `saved_as` set → `{:design_saved, id, name}`

Why this is the simpler choice:
- `Designer`'s functions don't change, and no caller can forget to broadcast.
- `:design_ended` is **exactly once by construction.** A session leaves `:running` only once, whichever path does it: an accepted submit, `report_impossible`, a failed submit at 0 checks, the task ending or the task crashing. The task-end path goes through `put_session` too.
- If one write both records an attempt and ends the session (a failed submit at 0 checks), `:design_checked` goes out before `:design_ended`.

`Designer.topic/1` returns `"design:" <> session_id`. All broadcasts come from one private `broadcast/2` in the Registry. The Registry's moduledoc documents the four messages.

### R6
`Phoenix.PubSub` is now the first child in `application.ex`, ahead of the Executor's `Task.Supervisor` and Server, the Designer's `Task.Supervisor`, the Registry and `Designer.Jido`.

### Mock agent
- The events are now a **lazy stream** (`Stream.flat_map` over thunks), like the real agent's. Each tool call runs while the task consumes the stream, between its own `:tool_started` and `:tool_completed` events. Broadcasts therefore interleave the way they do with the real agent: `request_started` comes before the first `design_checked`.
- It also emits two `:llm_delta`, one `:checkpoint` and one `:keepalive`, all of which must be dropped.
- **The `"wait"` scenario** blocks the first event until the agent task receives `:go`, with a 5 s fallback. It combines with the others, e.g. `"wait: This is impossible"`.

### Tests (`registry_test.exs`)
- `start_design/2` creates a `"wait: …"` session, subscribes, finds the task in `:sys.get_state(registry).tasks` and sends `:go`. That couples the test to the state shape; see B3.
- `outcome_messages/1` collects the `:design_checked`/`:design_ended` messages with a selective `receive`, which keeps their mailbox order.

The tests:
- **Happy path:** `:design_event` `request_started`, then exactly `[checked "invalid", checked "passed", ended :completed]`. The stored `messages` are `request_started, llm_started, (tool_started, tool_completed) ×3, request_completed`.
- **Dropped kinds:** neither stored nor broadcast (`refute_received` per kind).
- **Impossible:** `[ended :impossible]`, plus `refute_receive` a second `:design_ended`.
- **Give up:** `[checked "invalid", ended :failed]`, exactly once.
- **`agent_event/3` on a seeded session:** the stored event has no `reasoning_details` but keeps `thinking_content`, and the broadcast is the unchanged event. Unknown sessions are ignored.
- **`agent_stop_test.exs`:** the `agent_task` assertion is dropped.

### `mix karakuri.design`
- It no longer monitors `session.agent_task`. It subscribes to the topic, then reads the session in case something happened before the subscription.
- It waits until it has seen both `:design_ended` and a terminal stream event (`:request_completed | :request_failed | :request_cancelled`).
- After the end, it waits at most 15 s more for the terminal event, because a crashed agent sends none.
- The report uses `attempt.submitted?`.

## 3. Save

**Executor side** (`Karakuri.Executor.Server`):
- `add_workflow(server \\ __MODULE__, workflow)` is a call. It stores only if the name is free, otherwise it returns `{:error, :already_exists}`. The decision is made inside the Server.
- `put_workflow/1` is unchanged.
- `start_link/1` now honours `name: nil` (`Keyword.get(opts, :name, __MODULE__)`; before, `nil` fell back to the global name).
- `get_workflow/2` takes an optional server too.
- Test: `server_test.exs` checks that a new name is stored, the same name is refused without overwriting, and the seeded `extract_number` is refused.

**Designer side.** `Designer.save_workflow(session_id, name \\ nil, registry \\ Registry, server \\ Executor.Server)`:
- The per-test server is passed as **a further optional positional argument**, like `registry`.
- It checks, in this order:
  1. `saved_as` already set → `{:error, :already_saved}`
  2. not `:completed` → `{:error, :not_completed}`
  3. the name:
     - `nil` → `session.workflow.name` (the model's name, not validated)
     - a user name must match `^[a-z][a-z0-9_]*$` and be at most 64 characters, else `{:error, :invalid_name}`
     - a non-string name is also `:invalid_name`
  4. `Server.add_workflow(server, %{session.workflow | name: name})`. `{:error, :already_exists}` comes back unchanged.
  5. a function update sets `saved_as: name` (refused if already set), and the Registry broadcasts `{:design_saved, id, name}`
  6. returns `{:ok, name}`
- This is the only place the designer calls the run-time side. `run/2` still calls the interpreter (`Executor.execute/3`) for dry runs, which is not the Server.

Tests in `designer_test.exs`, each with `start_supervised!({Server, name: nil})`:
- The model's name: stored, `{:ok, "find_number"}`, `saved_as` set, `:design_saved` received.
- The name exists: `{:error, :already_exists}`, the stored workflow is unchanged and `saved_as` stays `nil`.
- A valid new name: stored as `%{original | name: "answer_finder"}`, with identical steps and nothing under the old name.
- Invalid names: `Answer`, `1st`, `with space`, `a-b`, `""`, 65 characters, and an atom.
- Not completed, and a second save.
- **Runs without the designer:** save, `stop_supervised(Registry)` (awaiting its `:DOWN`), then `Executor.execute(workflow, %{"text" => "Invoice total: 1234"})` → `:completed`, output `"1234"`.

## 4. Cleanups

- **`CheckWorkflow` log:** now `Map.take(context, [:session_id, :agent_id])`.
- **P4, token secret:**
  - jido_ai reads `Application.get_env(:jido_ai, :react_token_secret)` (`deps/jido_ai/lib/jido_ai/reasoning/react/config.ex`). `normalize_token_secret/1` rejects only the legacy default `"jido_ai_react_default_secret_change_me"`; for a missing value it uses `ephemeral_token_secret/0` and logs a warning.
  - `runtime.exs` reads `JIDO_REACT_TOKEN_SECRET` with Dotenvy's `env!` and sets the config key if present.
  - In prod, a missing secret raises with a `mix phx.gen.secret` hint, like `SECRET_KEY_BASE`. I verified this: prod boot raises "environment variable JIDO_REACT_TOKEN_SECRET is missing."
  - The README's env table and the production note mention it.
- **P5, thinking:**
  - llm_db's entry for `claude-haiku-5-5` has `thinking.default_type: "adaptive"`, `types: ["disabled", "adaptive"]` and `disable_supported: true`. So the model thinks by default even though we never ask.
  - req_llm's Anthropic provider has a `thinking` provider option (`providers/anthropic.ex`, schema `thinking: [type: :map]`, a body option). Its `normalize_thinking_for_model/2` passes an unrecognised type such as `"disabled"` through unchanged.
  - jido_ai forwards `llm_opts:` from `use Jido.AI.Agent` (`agent.ex`, `Keyword.get(opts, :llm_opts, [])`).
  - Added, commented out, next to `request_transformer:`: `# llm_opts: [provider_options: [thinking: %{type: "disabled"}]],`. Our `DropPreviousResponseId` transformer keeps other provider options, so the two don't clash.
- **P2 re-test** (the key is set). Two real runs of the invoice case:

| Run | Result | Checks | Tool calls by turn | LLM calls | Tokens in / out |
| --- | --- | --- | --- | --- | --- |
| 1 | completed, `"45.50"` | 2 of 3 | turn 1: **`check_workflow` ×2 in parallel, identical spec** (both passed); turn 2: `submit_workflow` | 3 | 7,265 / 825 |
| 2 | completed, `"45.50"` | 1 of 3 | turn 1: `check_workflow`; turn 2: `submit_workflow` | 3 | 6,745 / 658 |

  - **The model now checks before submitting, and submits in a later turn,** in both runs. That's the P1/P2 behaviour fixed.
  - **Parallel calls still happen** (run 1), but now only as duplicate checks: one check wasted, no correctness problem. Logged as B1.
  - I didn't re-run the forced-error case.

## Deviations
- **Attempt key:** `submitted?` on every attempt instead of `submitted` on failed submits only, to match the broadcast contract.
- **`tasks` stores `{session_id, task}`,** because shutdown needs the `%Task{}`.
- **Broadcasts are derived from the old/new session diff** in one Registry function, not from a per-call option. See section 2 for why.
- **`Executor.Server.start_link/1`'s `name:` handling changed** so `name: nil` works, and `get_workflow` gained an optional server argument. Both were needed for per-test servers.
- **`dbg` in `Executor.Server`:** replaced with `Logger.warning`, and the commented-out `dbg` lines deleted, so the done-when grep passes. That's in the S2 area (already-running workflow), which was otherwise left alone.
- **TODO's Decided list** now names `add_workflow` instead of `put_workflow` as the one Save call.

## New entries (TODO.md, "Designer backend")
- **B1:** parallel duplicate `check_workflow` calls waste checks. Proposals: refuse an identical re-check for free, using the gate's decoded comparison; or turn off Anthropic parallel tool use, which I haven't looked up yet.
- **B2:** two concurrent saves with *different* names could both store. Check, add and mark aren't one atomic step. A claim-then-add with rollback would close it. Low risk with one user per session.
- **B3:** the registry tests reach into Registry state to release the mock. That's a maintenance note.
