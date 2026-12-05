# Prompt: refactor (tools describe themselves, store/runner split, interpreter cleanup)

- Date: 2026-12-05
- Branch: `runner` (base: `main` @ `13b6a98`)
- Follows: `2026-12-05-ztd-demo-outcome.md`
- When you write your outcome to `.project/2026-12-05-runner-refactor-outcome.md`, **delete the previous outcome file**. `.project` only keeps the most recent prompt and outcome.

---

You are working in **Karakuri**. Follow `AGENTS.md`, including **no git writes**. Read these first:
- `KARAKURI.md`
- the `karakuri-executor` and `karakuri-designer` skills
- TODO.md: bugs E1, E2, E5, E6, S3 and S4, decision 6, and the "Server" section
- `lib/karakuri/toolbox.ex`, `lib/karakuri/executor.ex`, `lib/karakuri/executor/{server,workflow,execution,tool}.ex`
- every `lib/karakuri/executor/tool/*.ex`
- callers of `Karakuri.Executor.Server` in `lib/karakuri_web/live/workflow/*`, `lib/karakuri/designer.ex` and the tests

## Goal

**A pure refactoring.** No new features, and no change to what the agent sees: the generated system prompt stays byte-for-byte identical (task 1 tests that). Three parts:

1. Each tool describes itself, and `Toolbox` only lists modules.
2. `Executor.Server` becomes a **store** and a **runner**, and four known bugs are fixed on the way: S3, S4, E2, and E1.
3. The interpreter is cleaned up.

The whole suite must stay green after **each** part. Run `mix test` between parts, and say in the outcome that you did.

## Rules

These are unchanged.
- The executor (`Karakuri.Executor`, `Workflow`, `Execution`, `Tool.*`, `Karakuri.Compiler`, `Karakuri.Toolbox`) must not reference the designer, Jido, Phoenix or KarakuriWeb. **Only the runner** (today's `Server`) may use PubSub.
- `execution.steps` stays 1:1 with the steps that ran, in order.
- **Update, then broadcast.**
- Never `String.to_atom` on spec data.
- Tests use `assert_receive` / monitors / `:sys.get_state`, never `Process.sleep`. Assert on error tags, not on `Exception.format` text.

## Part 1: each tool describes itself

- Extend the `Karakuri.Executor.Tool` behaviour with `@callback definition() :: map()`. It returns today's catalog entry **without** `:module`: `key`, `description`, `input`, `output`, `deterministic?`, `side_effects?`, `example`, and `designer?` where present.
- Move each entry out of `Toolbox.catalog/0` into its tool module's `definition/0`. The two attenuation tools share their contract (`attenuation_entry/3` today). Put the shared part in a small module, e.g. `Tool.AttenuationContract.definition(key, implementation)`, that both call.
- `Karakuri.Toolbox` keeps:
  - `@tools`, the ordered list of tool modules. **The order stays as today**, because the generated prompt lists tools in catalog order.
  - `catalog/0` = `Enum.map(@tools, &Map.put(&1.definition(), :module, &1))`
  - `fetch_tool/1`, `tool_keys/0` and `entry_for_module/1`, with the same contracts
- **Caching.** If no `definition/0` reads config at call time (check: descriptions and examples should hold no hosts since step 7), build the catalog once in `:persistent_term`, lazily on first use. If any definition reads config, don't cache, and say which one.
- **Tests:**
  - `Prompt.tools/0` and `Agent.system_prompt/0` are **byte-identical** before and after. Capture both into a fixture **before** you start (`test/fixtures/system_prompt_before.txt`), assert equality, then delete the fixture and the test at the end of the part. Say so in the outcome.
  - `toolbox_test` checks:
    - every module in `@tools` implements the behaviour
    - keys are unique
    - every module's `definition/0` has every required field
- Update the `karakuri-executor` skill: "Adding a tool" is now one module plus one line in `@tools`.

## Part 2: store and runner

Split `Karakuri.Executor.Server` into two processes under the existing supervisor.

**`Karakuri.Executor.WorkflowStore`** (GenServer; only workflows):
- `list_names/1`, `get/2`, `put/2` (for seeds), `add/2` (`:ok | {:error, :already_exists}`), `reset/1`
- Every function takes an optional server as its first argument, as `add_workflow` does today.
- It seeds the examples on init, as now.
- **This is the module the persistence step will back with Ecto**, so keep its API storage-neutral: no PubSub, no runs.

**`Karakuri.Executor.Runner`** (GenServer; runs and their records):
- `start/3` (`server \\ __MODULE__, name, input`) returns `:ok | {:error, :busy | :not_found}`, and looks the workflow up in the store.
- `last_execution/2`, `executions/2`
- It owns the run lock, the `execution_event` broadcasts and the task supervision. The behaviour stays as today (one run at a time, executions keyed by workflow name). Run history is **not** in scope.
- Fix while moving:
  - **S3:** every notify handler updates its state first, then broadcasts.
  - **S4:** remove `reset` from the runner. `WorkflowStore.reset/1` only resets workflows. A run in progress keeps running, and its result is stored under its workflow name even if that workflow was removed. Test that a reset during a run doesn't wedge the lock.
  - **E2:** `:workflow_finished` carries the status: `{:notify, :workflow_finished, name, %{status: :completed | :failed, output: output}}`. `WorkflowLive.Show` flashes "finished" or "failed" from that. `:workflow_failed` stays for a crashed task. Update the LiveView, `DesignerLive` and the tests that match on the payload.
  - The final status: the runner sets `execution.status` when it handles `:workflow_finished`, not only when the task result arrives. That fixes the step 6 note that `status` could lag behind the broadcast.
- Remove `Karakuri.Executor.Server` and update every caller:
  - `WorkflowLive.Index` / `Show`
  - `Designer.save_workflow/4`: its `server` argument becomes the store
  - the designer tests and `server_test.exs`, split into `workflow_store_test.exs` and `runner_test.exs`
- KARAKURI.md and both skills name the two modules. TODO decision 6 (PubSub in the Executor namespace) is resolved: only `Runner` uses PubSub. Say so.

## Part 3: interpreter cleanup (`lib/karakuri/executor.ex`)

- **E1:** announce `:step_started` **before** resolving the step's input. An input error then finishes a step that was announced, so the runner's `List.replace_at(-1)` replaces the right record. Test it through the runner with a hand-built workflow whose ref doesn't resolve: the stored execution has the earlier steps intact plus the failed one.
- **`extract_input/3` without `raise`/`rescue`:**
  - Resolve with `Enum.reduce_while`, and return `{:ok, map}` or `{:error, {:input_error, reason}}`, where reason is a plain map, e.g. `%{ref: {:ref, "x", :match}, problem: :unknown_step}` or `%{problem: :missing_field}`.
  - No `Exception.format` text in records.
  - Update the executor test that asserted on the formatted message (E5) to assert on the tag and problem.
  - `Designer.Report` renders `input_error` reasons readably. Check it.
- Remove the leftovers:
  - the dead `{key, value}` line
  - the commented-out `notify_step_finished` line
  - the `executed_stpes` typo
- **Remove `order`** from `Workflow.Step` and `Execution.Step`, and from every place that sets or reads it: examples, the compiler, tests, components and the typespec. Refs define the order. TODO says it is slated for deletion.
- E6: fix the `Execution.Step` typespec status, which says `:running` but the code uses `:in_progress`.

## Done when

- `mix precommit` passes, and the whole suite is green after each part.
- The boundary grep finds nothing. Also, `grep -rn "PubSub" lib/karakuri/executor` finds only `runner.ex`.
- `grep -rn "Executor.Server\|order:" lib test` finds nothing, apart from unrelated uses of the word "order" such as work orders. List any matches you kept.
- `grep -rn "Process.sleep\|dbg\|String.to_atom\|rescue" lib/karakuri/executor.ex` finds nothing.
- The outcome lists every public function that was renamed or moved (old → new), so later prompts and the user's own code can follow.
- TODO.md: E1, E2, E5, E6, S3, S4 and decision 6 are done. Refactoring items 4–6 from the review are added under "Later":
  - example workflows as JSON in `priv/workflows`, loaded through the compiler
  - an `Apis.request_json` helper for the domain tools, and deleting `attenuation_elixir@1`
  - mock-agent scenarios as data, splitting `DesignerLive.Show`, and a `MockApiCase` for tests
