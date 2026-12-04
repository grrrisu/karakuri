# Prompt: designer check and submit on top of a stateless `Designer.run/2`

- Date: 2026-12-04
- Branch: `designer-workflow-2` (base: `d77d8f3`)
- Follows: `2026-12-04-compiler-outcome.md`
- Write your outcome to `.project/2026-12-04-designer-check-submit-outcome.md`, in the same shape as the compiler outcome.

---

You are working in **Karakuri**, an Elixir/Phoenix app. Follow `AGENTS.md`, including: **no git writes**. Read these before you start:
- `KARAKURI.md`, sections "Designer", "The agent interface", "How a tool call works" and "Who calls whom"
- `.claude/skills/karakuri-executor/SKILL.md`
- `.project/2026-12-04-compiler-outcome.md`

## Goal

Make the designer's agent-facing loop correct. The agent checks as many specs as its budget allows, and each check really compiles and dry-runs the **new** spec. It finishes with `submit_workflow` (the gate) or `report_impossible`. A session is completed only through `submit_workflow`, never because the model stopped talking. All of this is testable with the mock agent, with no model and no network.

This step also turns `mix test` green again and fixes two regex bugs from the step 1 review.

## Out of scope

Don't touch these:
- the real-model spike
- forwarding agent events and `"design:<id>"` PubSub broadcasts (TODO M2)
- the designer LiveView and `save_workflow`
- Registry state restructuring (N5)
- executor bugs E1/E2 and server bugs S1–S4
- `Karakuri.Compiler`, beyond what the tests here need

## Rules

These come from the project.
- The executor (`Karakuri.Executor*`, `Tool.*`, `Karakuri.Compiler`, `Karakuri.Toolbox`) must not reference `Karakuri.Designer*`, `Jido`, `Phoenix` or `KarakuriWeb`. The designer calls the executor, never the reverse.
- The sample always comes from the session. The agent never passes it.
- Results that go to the agent are plain JSON-shaped maps: string keys or atom keys, string or number values, lists and maps. No structs, tuples or pids. Anything that isn't a string, such as error tuples, gets rendered with `inspect/1`.
- Expected failures (invalid spec, failed dry run, budget spent) are `{:ok, %{status: …}}` from an Action. `{:error, _}` is for bugs only.
- Session updates go through the Registry as **functions over the current value**, and they write only the fields the caller owns. Never write back a whole session copy.
- Tests use `assert_receive` or explicit monitors, never `Process.sleep`. Assert on tags and status values, never on `Exception.format` text.

## Tasks

### 1. Regex fixes (`lib/karakuri/executor/tool/regex.ex`)

- Compile with the unicode flag: `Regex.compile(pattern, "u")`. Add a test: `"Größe: (\\d+)"` on `"Größe: 12"` gives `{:ok, %{match: "12"}}`, and `"^.{2}"` on `"äb"` gives `"äb"`.
- **Optional groups.** Today `(a)?b` on `"b"` returns the whole match, because `Regex.run/3` drops trailing groups that didn't participate. Count capture groups from the **pattern**, not from the match result. Find a reliable way (check `:re` docs, or `Regex.run(…, return: :index)` together with the group count) and explain your choice in the outcome. Behaviour:
  - 0 groups → whole match
  - exactly 1 group that participated → the group
  - exactly 1 group that didn't participate → `{:error, "capture group did not match"}`
  - more than 1 group → `{:error, "pattern has more than one capture group"}`

  Add a test for each case.

### 2. `Karakuri.Designer.run/2`: stateless, no session, no model

`lib/karakuri/designer.ex`:

```elixir
@spec run(String.t() | map(), String.t()) ::
        {:ok, Workflow.t(), Execution.t()}
        | {:error, {:invalid, [String.t()]}}
        | {:error, {:dry_run_failed, Execution.t()}}
def run(spec, sample)
```

`run/2` calls `Karakuri.Compiler.compile(spec)`, then `Karakuri.Executor.execute(workflow, %{workflow.input => sample})`. Pass a throwaway pid or `self()` and **flush** the `{:notify, …}` messages the executor sends, so they don't pile up in the agent's mailbox. A run whose status isn't `:completed` returns `{:dry_run_failed, execution}`.

Tests (`test/karakuri/designer/run_test.exs`, async, no processes):
- a valid spec (one regex step) on `"The answer is 42"` gives `{:ok, %Workflow{}, %Execution{output: "42"}}`
- an invalid spec (unknown tool) gives `{:error, {:invalid, ["step \"…\": unknown tool …"]}}`
- a spec that fails on the sample gives `{:error, {:dry_run_failed, %Execution{status: :failed}}}`
- the arg name is whatever the spec declares (`"input": "invoice_text"`), and the sample is bound to it
- no `{:notify, …}` messages are left in the test's mailbox afterwards

### 3. `Karakuri.Designer.Report`: Elixir terms to JSON-shaped maps for the agent

New module `lib/karakuri/designer/report.ex`. Pure functions, one test file.
- `check(run_result, checks_left)` gives one of:
  - `%{status: "passed", output: …, steps: [%{name, output}], checks_left: n}`
  - `%{status: "invalid", errors: [String.t()], checks_left: n}`
  - `%{status: "failed", failed_step: name, error: String.t(), steps: [%{name, output | error}], checks_left: n}`
- `refused(reason)` gives `%{status: "refused", reason: reason}`
- Step outputs are truncated: each string value is cut to 500 characters with `"…"` appended, so a huge sample can't flood the model.
- Errors are rendered safely. `{:tool_result, "no match"}` becomes `"tool_result: no match"`, and every non-string reason goes through `inspect/1`. This fixes TODO C5, where `step_error/1` raises on non-strings.

### 4. Session shape and Registry

`lib/karakuri/designer/session.ex`. Replace the trampoline fields with:

```elixir
defstruct [:id, :agent_task, :agent_pid, :requirement, :sample,
           :workflow, :execution, :reason, :suggested_tools,
           status: :running,           # :running | :completed | :impossible | :failed
           checks_left: 3,
           attempts: [],                # newest first: %{spec: String.t(), result: map()}  (the Report map)
           messages: []]
```

Remove `spec`, `feedback` and the `:drafting` / `:compiling` / `:compiled` / `:passed` statuses. `create_session` starts at `:running`. Put the budget in a module attribute `@check_budget 3` in `Session`, or in config, but in one place only. The agent prompt says "Each check costs one of 3", so generate that number from the same source.

`lib/karakuri/designer/registry.ex`:
- `get_and_update/3` with a function: the function may return a `%Session{}`, as today, **or** `{:error, reason}`. Then nothing is written and the caller gets `{:error, reason}`. This lets a check be refused atomically (TODO R2).
- `handle_info({ref, result}, …)`: only for a reference (`when is_reference(ref)`). Call `Process.demonitor(ref, [:flush])`, then apply the task's outcome (see task 6). Add a catch-all `handle_info(_msg, state)` that logs at debug level and ignores the message (TODO N4).
- Make `AgentTask.start/2` failures non-fatal. If starting the Jido agent fails, `create_session` returns `{:error, reason}` and the Registry survives (TODO M6).

### 5. Agent-facing functions in `Karakuri.Designer`

All of these take the Registry as an optional last argument, `registry \\ Karakuri.Designer.Registry`. **This is the fix for the red `registry_test.exs:16`:** the test's own Registry has to reach the tool calls. It travels in `tool_context` (task 6), and the model never sees it.

- `check_workflow(session_id, spec, registry \\ Registry)`:
  1. Spend one check atomically through `get_and_update` with a function. If `status != :running` or `checks_left == 0`, return `{:error, …}` and the function returns `Report.refused("check budget exhausted (3 of 3 used)")` or `Report.refused("session is <status>")`.
  2. `run(spec, session.sample)`. Run it **outside** the Registry call, because the dry run must not block the GenServer.
  3. Append `%{spec: spec, result: report}` to `attempts` with a function update. Status stays `:running`.
  4. Return the report map.

  Delete the old pipeline (`check_attempts`, `save_spec`, `compile`, `test`, `save_result`, `check_result`, `@max_attempts`).
- `submit_workflow(session_id, spec, registry \\ Registry)`: the gate.
  - Only allowed while the session is `:running`. Otherwise it is refused.
  - It doesn't spend a check, but it does run `run/2` again.
  - On `{:ok, wf, exec}`, set `status: :completed, workflow: wf, execution: exec` with a function update that also checks the session is still `:running`, and return `%{accepted: true}`.
  - Otherwise return `Report.check(result, checks_left)` with `accepted: false` added, and leave the session unchanged.
- `report_impossible(session_id, reason, suggested_tools, registry \\ Registry)`: while `:running`, set `status: :impossible, reason, suggested_tools` and return `%{accepted: true}`. Otherwise it is refused.

### 6. Actions, agent task, agent prompt, mock

- `lib/karakuri/designer/actions/check_workflow.ex`: read `session_id` and `registry` from the context. **Log the whole context once at debug level**, because the real-model spike needs to see where `tool_context` lands. Use `Map.get(context, :registry, Karakuri.Designer.Registry)`.
- New `actions/submit_workflow.ex` (`spec`: string) and `actions/report_impossible.ex` (`reason`: string, `suggested_tools`: list of strings, optional). Each is a few lines, like `CheckWorkflow`. Write their `description:` texts for the model: when to call it, and that the session ends afterwards.
- `lib/karakuri/designer/agent_task.ex`:
  - Pass `tool_context: %{session_id: id, registry: registry}`.
  - Keep appending events to `messages` (function update, as today), but drop `persist_result`'s mapping of the final answer to a status. When the task finishes or crashes, the Registry (task 4) marks the session `:failed` with `reason: "agent ended without submitting"` (or the crash reason) **only if it is still `:running`** (TODO M4).
  - The task result no longer goes into the session.
- `lib/karakuri/designer/agent/agent.ex`:
  - `tools: [CheckWorkflow, SubmitWorkflow, ReportImpossible]`.
  - Prompt step 5 becomes "call submit_workflow with the final spec". The "impossible" paragraph becomes "call report_impossible with the reason and the tools that would be needed".
  - The budget number comes from the session's single source.
  - Don't change the rest of the prompt.
- `lib/karakuri/designer/agent/mock_agent.ex`: a **scripted** happy path that calls the real Actions with the real `tool_context`, in this order:
  1. `CheckWorkflow` with an invalid spec (unknown tool `regexp@1`)
  2. `CheckWorkflow` with a valid spec (one `regex@1` step, pattern `"\\d+"`, input name `"text"`)
  3. `SubmitWorkflow` with the same valid spec

  If the requirement contains `"impossible"`, call `ReportImpossible` instead. Emit the same three event kinds as today. Replace `Mix.env()` in `await/2` with `Application.get_env(:karakuri, :mock_agent_delay, 0)`, and set it to `1_000` in `config/dev.exs` (TODO A10).

### 7. Tests

- `test/karakuri/designer_test.exs`. Use a Registry started per test (`start_supervised!({Registry, name: nil})`) and pass it explicitly. For the agent-facing functions, create the session through a test-only path that doesn't start an agent, or use the mock, but don't depend on its timing. Cover:
  - **a retry re-runs the new spec**: invalid → valid gives `"invalid"` then `"passed"`. This is the regression test for N1.
  - a check uses the session's sample, not anything passed in
  - the budget: three checks work and the fourth is `"refused"`, `checks_left` counts down, and each attempt is recorded newest first
  - submit with a failing spec gives `accepted: false` and the session stays `:running`
  - submit with a valid spec gives `accepted: true`, the session is `:completed`, and `workflow` and `execution` are set
  - check and submit after completion are `"refused"`
  - report_impossible gives `:impossible`, with the reason and tools stored
- `test/karakuri/designer/registry_test.exs`. Update to the new session shape. With the mock:
  - the session ends `:completed`, with 2 attempts recorded (invalid, then passed) and `workflow` set
  - a requirement containing "impossible" ends `:impossible`
  - an agent task that ends without submitting leaves the session `:failed`. Add a mock scenario for this, triggered by `"give up"` in the requirement.
  - `get_and_update` with a function returning `{:error, :nope}` writes nothing and returns `{:error, :nope}`
  - a stray message to the Registry doesn't crash it

## Done when

- `mix precommit` passes with the **whole suite green**. Use `USER=$(whoami) mix test` if Postgrex needs it.
- `grep -rn "Designer\|Jido\|Phoenix\|KarakuriWeb" lib/karakuri/compiler.ex lib/karakuri/toolbox.ex lib/karakuri/executor.ex lib/karakuri/executor/tool lib/karakuri/executor/workflow.ex lib/karakuri/executor/execution.ex` finds nothing.
- `grep -rn "Mix.env\|Process.sleep\|dbg" lib/karakuri/designer test/karakuri/designer*` finds nothing.

## Docs to update at the end

- `.claude/skills/karakuri-executor/SKILL.md`:
  - The compiler is real (`Karakuri.Compiler`, executor side). Say this in the layout table, the input-resolution section and the Regex section.
  - Arg names are strings.
  - Regex takes string patterns, compiled with `"u"`.
  - Remove the "named_captures slated for removal" note.
  - Describe the optional-group behaviour.
- `TODO.md`:
  - Mark done, with date and commit placeholder `<hash>`: Next 6 and 8 (Registry plus agent-facing functions and Report); bugs N1, N3, N4, N6, N7, C2, C3, C5, C7, M4, M6, R2, R3, A10.
  - Mark decision 3 decided (the tool compiles string patterns).
  - Leave M2 and N5 open.
- Write the outcome file named at the top, including where you deviated and why.
