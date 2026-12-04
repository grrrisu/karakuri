# Prompt: close three gaps in the designer, then run it against the real model

- Date: 2026-12-04
- Branch: `designer-workflow-2` (base: `07d9da9`)
- Follows: `2026-12-04-designer-check-submit-outcome.md`
- When you write your outcome to `.project/2026-12-04-agent-spike-outcome.md`, **delete the previous outcome file**. `.project` only keeps the most recent prompt and outcome.

---

You are working in **Karakuri**. Follow `AGENTS.md`, including **no git writes**. Read these first:
- `KARAKURI.md`, sections "Designer", "How a tool call works" and "Seeing what the agent does"
- TODO.md item 7 ("Spike: Jido") and decisions 1a, 1c and 1d
- `.claude/skills/karakuri-executor/SKILL.md`
- `.project/2026-12-04-designer-check-submit-outcome.md`

## Goal

**Part A:** fix three gaps in the designer, all testable with the mock.

**Part B:** run the designer once against the real model (Anthropic, `:fast` alias) and **record** what happens. That record answers the open questions the UI depends on. Part B adds a small, reusable mix task and doesn't redesign anything. If the real run shows a bug that blocks it from finishing, fix the bug and say so. Otherwise, write problems and proposals down in the outcome and leave them for the next step.

## Rules

- The executor (`Karakuri.Executor*`, `Tool.*`, `Karakuri.Compiler`, `Karakuri.Toolbox`) must not reference the designer, Jido, Phoenix or KarakuriWeb.
- Session updates are function updates through the Registry.
- Tests use `assert_receive` / monitors / `:sys.get_state`, never `Process.sleep`.
- **Don't guess Jido APIs.** Look up every function and option you use in `deps/jido`, `deps/jido_ai` and `deps/req_llm` (source or docs), and name the file and function in the outcome.
- Never print or log the API key. Never commit `.env*` files.

## Part A: fixes (test with the mock)

### A1. A failed submit costs a check

Today a failed `submit_workflow` runs the spec for free, so the model can use submit as an unlimited check. In `Karakuri.Designer.submit_workflow/3`:
- A **passing** submit still costs nothing and completes the session. This must work even when `checks_left == 0`, because the last check may have passed.
- A **failing** submit spends one check and records the attempt in `attempts`, as `check_workflow` does, with `submitted: true` added to the attempt map. It returns the report with `accepted: false` and the updated `checks_left`.
- A failing submit when `checks_left` is already 0 ends the session: `status: :failed, reason: "check budget exhausted"`. It returns `Report.refused("check budget exhausted (3 of 3 used)")` with `accepted: false`.
- All of these happen atomically in a function update that also requires `:running`, as now.

Tests in `test/karakuri/designer_test.exs`:
- a failing submit lowers `checks_left` and records an attempt with `submitted: true`
- three failing checks followed by a failing submit leave the session `:failed`
- three checks with the last one passing, then a passing submit, leave it `:completed`

### A2. Stop the Jido agent when its session ends

`AgentTask.start_jido_agent/1` starts one agent process per session, and nothing ever stops it.
- Use the **session id** as the agent id instead of `"designer-#{n}"` (TODO A5).
- Add `AgentTask.stop_agent(session)`. It does nothing for the mock (`mocked?/0`) or when `agent_pid` is nil. Otherwise it stops the agent with the stop function from `Karakuri.Designer.Jido` / `Jido` (look it up), and a stop of an agent that's already gone must not raise.
- Call it from the Registry when the agent task ends (both the `{ref, result}` and the `:DOWN` path), and from `clear/1` and `terminate/2`. Set `agent_pid: nil` afterwards.
- Test: a fake agent module that isn't mocked (`test/support/`) whose start returns a process you control. The session ends, and that process is gone. If the stop API makes this awkward, test `stop_agent/1` directly with a spawned process and explain why in the outcome.

### A3. Don't store every streamed token

`AgentTask.append_events/3` writes every event to `session.messages`, and with a real model that includes one `:llm_delta` per token.
- Drop `:llm_delta`, plus any other per-token kinds that `deps/jido_ai`'s ReAct event module defines (list them in the outcome).
- Keep the rest.
- Test: the mock emits two `:llm_delta` events in its event list, and they don't show up in `messages`.

### A4. Docs

KARAKURI.md:
- The budget says "start with 5". Replace that with "`Session.check_budget/0`, currently 3".
- Replace the `feedback(error)` paragraph with a sentence about `Designer.Report`.
- Describe the submit rule from A1 in "The agent interface".

## Part B: real-model spike

### B1. Configuration

- Check that `:fast` resolves (TODO "Env config" E4): in a test or the mix task, call the model resolution function you find in `deps/jido_ai` and report the result. If req_llm doesn't know `anthropic:claude-haiku-5-5`, report the closest id it knows and use that in `config/dev.exs`.
- Cap the run cheaply. Set the agent's max iterations to **8** (find the option name for `use Jido.AI.Agent`; today it defaults to 10), and set the tool timeout high enough for a dry run (default 15 s, which is fine). Put the value in the agent module, not in config.

### B2. `mix karakuri.design`

New file `lib/mix/tasks/karakuri.design.ex`:

```
mix karakuri.design "<requirement>" --sample "<text>"          # or --sample-file path
                    [--mock]                                 # use MockAgent instead of the real agent
                    [--dump tmp/spike/<name>.exs]            # write the full session (inspect, limit: :infinity)
```

- Selects the agent module **before** starting the app: `Application.put_env(:karakuri, :designer_agent_module, …)`. The default is the real agent, and it ignores `MOCK_AGENT`.
- Then `Mix.Task.run("app.start")`, `Designer.start_session/2`, a monitor on `session.agent_task.pid`, a wait for `:DOWN` (timeout 120 s), `:sys.get_state(Karakuri.Designer.Registry)`, and a read of the session.
- Prints a short report:
  - status and reason
  - checks used of budget
  - each attempt: report status, failed step or error count, `submitted`
  - the submitted workflow's step names and output
  - the event kinds in order, with counts
  - wall time
- If `ANTHROPIC_API_KEY` is missing and `--mock` isn't given, it stops with a one-line message.
- One test runs it with `--mock` and asserts on the printed status (use `ExUnit.CaptureIO`).

### B3. Runs

If the key is in `.env.dev`, run these three, each with `--dump`:

1. `"Extract the number from the text."` with the sample `"The answer is 42."`
2. `"Extract the invoice total."` with this sample:
   ```
   ACME AG
   Invoice 2026-118
   Widgets      3 x 12.50    37.50
   Shipping                   8.00
   Total CHF                 45.50
   Thank you for your business.
   ```
3. `"Extract the signature date from the attached PDF scan."` with the sample `"%PDF-1.7 … binary …"`. This should end as impossible.

If the key is missing, finish Part A and the mix task, run it with `--mock`, and say in the outcome that B3 was not run.

### B4. Record in the outcome

The outcome's spike section must answer these. Quote real values from the dumps, shortened.

1. **`tool_context`:** where `session_id` and `registry` land in the Action's `context`. Give the exact key path, from the `check_workflow context:` debug log. Do the actions' current `%{session_id: _} = context` matches work as is? (TODO 1a)
2. **Tool calls:** did the model call `check_workflow` with a JSON **string** in `spec`, as the schema says? Did it call `submit_workflow` or `report_impossible` as its last step? How many checks did it use? (1c)
3. **Event shapes:** the `data` of `:llm_completed`, `:tool_started` and `:tool_completed` (keys and one example each), and whether the model wrote any text between tool calls. (1d)
4. **Errors:** how an `{:error, _}` returned from an Action reaches the model. Trigger it once: run case 1 a second time with a temporary hack that makes `CheckWorkflow` return `{:error, :boom}` on its first call, then remove the hack. Report what the model saw and what it did next.
5. **Turns and cost:** LLM calls per run against max iterations 8, and tokens if the events report them.
6. **Quality:** did the workflows extract the right values (42, 45.50)? Was case 3 reported impossible? What did the model get wrong, if anything?
7. **Proposals:** prompt or Action description changes, ranked. Don't apply them, except for a change without which a run couldn't finish at all.

## Done when

- `mix precommit` passes and the whole suite is green.
- The boundary grep from the previous prompt finds nothing.
- `grep -rn "Process.sleep\|dbg" lib/karakuri/designer lib/mix test/karakuri/designer*` finds nothing.
- The outcome file has the B4 answers, or says clearly why B3 wasn't run.
- In TODO.md:
  - Mark item 7 (spike) done with the findings summarised in two or three lines.
  - Mark A5 fixed, and E4 resolved or still open.
  - Add a new bug entry for anything the spike found.
