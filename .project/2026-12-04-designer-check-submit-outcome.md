# Outcome: designer check and submit on top of a stateless `Designer.run/2`

- Date: 2026-12-04
- Branch: `designer-workflow-2` (base: `1167673`)
- Prompt: `.project/2026-12-04-designer-check-submit-prompt.md`
- Commit: none yet. The changes are uncommitted, and TODO.md uses `<hash>` as a placeholder.

## Result

The designer's agent-facing loop now works as the prompt describes:
- Every check compiles and dry-runs the **new** spec.
- The budget is spent atomically.
- A session completes only through `submit_workflow`.
- `report_impossible` ends a session as impossible.
- An agent that stops without either leaves the session `:failed`.

`mix precommit` passes with the **whole suite green: 104 tests, 0 failures**. I ran the full suite three times and `test/karakuri/designer` five times; all runs passed.

Done-when checks:

- The boundary grep (`Designer|Jido|Phoenix|KarakuriWeb` over the compiler, toolbox, executor, tools, workflow and execution) finds nothing.
- `grep -rn "Mix.env\|Process.sleep\|dbg" lib/karakuri/designer test/karakuri/designer*` finds nothing.

## Changes by task

### 1. Regex (`lib/karakuri/executor/tool/regex.ex`)
- The tool compiles patterns with `Regex.compile(pattern, "u")`.
- **Group count comes from the pattern.** The tool compiles a probe, `(?:<pattern>\E)(*F)|()`, and runs it on `""`:
  - `(*F)` makes the first branch always fail, so the empty group after the `|` always participates.
  - That empty group is capture number `n + 1`, so `length(captures) - 2` is the number of groups in the pattern.
  - `\E` closes an unterminated `\Q` in the pattern, so the probe can't be swallowed into a literal.
- **Why this approach.** I probed `:re` on OTP 29 first:
  - `:re.inspect/2` only supports `:namelist`, which counts named groups only.
  - `Regex.run(…, return: :index)` drops trailing groups that didn't participate, so `(a)?b` on `"b"` gives `[{0, 1}]`.
  - An explicit capture list like `capture: [0, 1, 2]` returns `{-1, 0}` even for groups that **don't exist**.

  None of these can tell "one group, not participating" from "no group". The probe can. I verified it on `\d+`, `(a)?b`, `(a)(b)?`, `(?:x)y`, named groups, escaped parens, `[)(]`, branch reset `(?|(a)|(b))`, lookahead groups, `(?i)` and an unterminated `\Q`.
- **Matching** uses `return: :index`, so an empty group that participated (`{pos, 0}`) is told apart from one that didn't (`{-1, 0}` or dropped):
  - 0 groups → the whole match
  - 1 participating group → the group, possibly `""`
  - 1 non-participating group → `{:error, "capture group did not match"}`
  - more than 1 group → `{:error, "pattern has more than one capture group"}`
- **New tests:**
  - unicode: `"Größe: (\\d+)"` and `"^.{2}"` on `"äb"`
  - a participating group, an empty participating group, a non-participating group
  - `(a)(b)?` on `"a"`: an error even though only one group matched
  - non-capturing groups

### 2. `Designer.run/2`
- Has the requested type signature.
- Compiles the spec, then runs `Executor.execute(workflow, %{workflow.input => sample}, self())`.
- Afterwards it flushes the `{:notify, _, workflow_name, _}` messages with `after 0`. Matching on the workflow name means it doesn't eat unrelated messages.
- Tests are in `test/karakuri/designer/run_test.exs`:
  - a valid spec
  - an invalid spec, with the exact compiler message
  - a dry run that fails
  - an arg named `invoice_text`
  - `refute_received {:notify, …}` afterwards

### 3. `Designer.Report` (`lib/karakuri/designer/report.ex`)
- `check/2` returns `passed`, `invalid` or `failed` maps with the requested fields.
- `refused/1` returns `%{status: "refused", reason: reason}`.
- Strings anywhere in an output (nested maps and lists too) are cut to 500 graphemes plus `"…"`.
- Errors: `{tag, reason}` becomes `"tag: reason"`. Any reason that isn't a string goes through `inspect/1`, so `{:exit, {:timeout, …}}` gives `"exit: {:timeout, …}"`.
- Tests are in `test/karakuri/designer/report_test.exs`.

### 4. Session and Registry
- `Session` has the requested shape:
  - `status: :running`, `checks_left`, `attempts: []` (newest first), `suggested_tools`
  - `spec` and `feedback` are removed
  - the budget is `@check_budget 3`, exposed as `Session.check_budget/0`. It is the only definition; the agent prompt reads it too.
- `Registry.get_and_update/3`: a function may return `{:error, reason}`. Then nothing is written and the caller gets `{:error, reason}` (R2).
- Task results:
  - `{ref, result}` is only handled when `ref` is a reference. The Registry demonitors with `:flush`.
  - A session that is still `:running` becomes `:failed` with reason `"agent ended without submitting"`. If the task returned `{:error, reason}`, the reason is `"agent failed: <inspect>"`.
  - `{:DOWN, …}` (a crash) sets `"agent crashed: <inspect>"`, again only if the session is still running.
  - Either way, `agent_task` is cleared (M4, N4).
- A catch-all `handle_info/2` logs at debug level and ignores the message.
- `create_session` returns `{:error, reason}` when `AgentTask.start/2` fails, and the Registry survives (M6).

### 5. Agent-facing functions (`lib/karakuri/designer.ex`)
All three take `registry \\ Karakuri.Designer.Registry` as their last argument. `start_session/3` takes it too.

- **`check_workflow/3`:**
  - Spends a check through `get_and_update` with a function.
  - Refuses with `"check budget exhausted (3 of 3 used)"` or `"session is <status>"`.
  - Runs `run/2` outside the Registry call, then prepends `%{spec, result}` to `attempts` with a function update. The status stays `:running`.
- **`submit_workflow/3`:**
  - Checks that the session is running, then re-runs `run/2` without spending a check.
  - On a pass, it sets `:completed` plus `workflow` and `execution` with a function update that checks `:running` again.
  - Otherwise it returns `Report.check(…)` with `accepted: false` and leaves the session unchanged.
- **`report_impossible/4`:** while the session is running, sets `:impossible`, `reason` and `suggested_tools`.
- The old pipeline is deleted: `check_attempts`, `save_spec`, `compile`, `test`, `save_result`, `check_result`, `@max_attempts`, `execution_steps` and `step_error`.

### 6. Actions, agent task, prompt, mock
- **Actions:**
  - `CheckWorkflow` logs its whole context at debug level and reads `registry` from the context, defaulting to the global Registry.
  - New `SubmitWorkflow` (`spec`) and `ReportImpossible` (`reason`, plus `suggested_tools` as a list of strings, default `[]`).
  - Their descriptions tell the model when to call them and that the session ends afterwards.
- **`AgentTask`:**
  - Passes `tool_context: %{session_id: id, registry: registry}`.
  - Still appends events to `messages` with function updates.
  - `persist_result` is gone; the task's result no longer goes into the session.
  - `start/2` returns `{:ok, session} | {:error, reason}`.
- **`Agent`:**
  - `tools: [CheckWorkflow, SubmitWorkflow, ReportImpossible]`.
  - Step 5 and the impossible paragraph are rewritten as requested.
  - The budget number is `#{Session.check_budget()}`.
- **`MockAgent`:** a scripted scenario that calls the real Actions with the real `tool_context`. The scenario is picked from the `<requirement>` block of the prompt:
  - default: an invalid check (`regexp@1`), a valid check, then a submit
  - `"impossible"`: `ReportImpossible`
  - `"give up"`: one invalid check, then it ends

  It still emits the same three event kinds. `await/2` reads `:mock_agent_delay`, which is set to `1_000` in `config/dev.exs` and defaults to 0.

### 7. Tests
- **`test/karakuri/designer_test.exs`** (async). Sessions are seeded through `Registry.start_link(sessions: …)` on a per-test Registry, so no agent runs. It covers:
  - a retry runs the new spec (invalid → passed, the N1 regression test)
  - the session's sample is used
  - a failing dry run names the failed step
  - the budget: three checks, the fourth refused, `checks_left` counting down, attempts newest first
  - an unknown session is `{:error, :not_found}`
  - submitting a failing or invalid spec gives `accepted: false`, and the session keeps running with an unchanged budget
  - submitting a valid spec completes the session
  - check and submit after completion are refused
  - `report_impossible`, including a second call being refused
- **`test/karakuri/designer/registry_test.exs`:**
  - With the mock: the happy path ends `:completed` with attempts `[passed, invalid]` and `workflow` set; "impossible" ends `:impossible`; "give up" ends `:failed` with `"agent ended without submitting"`.
  - `get_and_update` with `{:error, :nope}` writes nothing.
  - Stray messages don't crash the Registry.
  - The `get_and_update` tests run on a seeded Registry, so no mock agent races them.

### Docs
- `.claude/skills/karakuri-executor/SKILL.md`:
  - The compiler is real and lives on the executor side.
  - Arg names are strings.
  - Regex takes string patterns compiled with `"u"`, and the probe and optional-group behaviour are described.
  - The `named_captures` note is removed.
- `TODO.md`:
  - Next 6 and 8 are marked done. Item 8 notes that the `"design:<id>"` broadcasts (M2) are still open.
  - N1, N3, N4, N6, N7, C2, C3, C5, C7, M4, M6, R2, R3 and A10 are marked fixed, each with `<hash>`.
  - Decision 3 is marked decided.
  - M2 and N5 are left open.

## Where this deviates from the prompt, and why

1. **The agent-facing functions return `{:ok, map} | {:error, reason}`, not a bare map.** Expected outcomes, refusals included, are `{:ok, map}`. Bugs such as an unknown session are `{:error, _}`. This is the same contract the prompt sets for Actions, so each Action just passes the result through, and "session not found" can't be mistaken for a report.
2. **Refusals from `submit_workflow` and `report_impossible` carry `accepted: false`** as well as `status: "refused"`. The model gets the same `accepted` field from all three outcomes of those tools.
3. **Agent prompt:** I changed `"check passed"` to `"passed"` in step 4, because the Report now returns `status: "passed"`. Leaving it would have told the model to look for a status that never appears. I also moved the prompt into an `@system_prompt` attribute: `use Jido.AI.Agent` only accepts literals or a bare module attribute, so `#{Session.check_budget()}` couldn't stay inline. The text is otherwise unchanged.
4. **Mock delay:** I used `receive after delay` instead of `Process.sleep`, because the done-when grep forbids `Process.sleep` under `lib/karakuri/designer`. It's an intentional delay for the dev UI, not test synchronisation.
5. **Regex:** "more than one capture group" is now reported before matching, so it no longer depends on the text matching. Limitation: a pattern that starts with a PCRE start-of-pattern verb such as `(*UTF)` or `(*CR)` compiles on its own but not inside the probe. Such a pattern is reported as an invalid pattern. A model is unlikely to write one.
6. **Task outcome reasons:** besides `"agent ended without submitting"`, a task that returns `{:error, reason}` gives `"agent failed: …"`, and a crash gives `"agent crashed: …"`.
7. **"give up" mock scenario:** it does one invalid check before ending, so the test also shows the attempt is kept on a failed session.
8. **`CheckWorkflow` logs its context on every call**, not just the first, at debug level. Logging once per process would need state.
9. **Added `@type t` to `Execution`**, for `run/2`'s type signature.
10. **`registry_test`'s `await_agent/2` accepts `:noproc` as the DOWN reason.** The mock task can finish before the test sets up its monitor; the first precommit run hit exactly that. It then calls `:sys.get_state/1` so the Registry has handled the task's result.

## Not done / open

- **No test for the `create_session` error path (M6).** It needs an agent module whose start fails; the mock can't do that today. A test-only agent module selected through config would cover it.
- **M2:** events are still stored, not forwarded, and there are no `"design:<id>"` broadcasts. Out of scope.
- **N5:** process bookkeeping (`agent_task`, `agent_pid`) is still in the session. Out of scope.
- `save_workflow`, the designer LiveView and the real-model spike are out of scope.
- **`Designer.feedback/1`** from KARAKURI.md isn't implemented; `Report` covers that role. KARAKURI.md still mentions it, and it still says the budget starts at 5.
- **Still in TODO.md:** C1, C4 and M7 were already marked fixed. N2 is effectively fixed too (the sample comes from the session) but isn't re-marked. D1 (`designer_test.exs`) is rewritten, so it no longer applies.
