# Prompt: run page (named outputs, data flow on step cards, input form)

- Date: 2026-12-05
- Branch: `ui-improvements` (base: `main` @ `2b0938e`)
- Follows: `2026-12-05-runner-refactor-outcome.md`
- When you write your outcome to `.project/2026-12-05-run-page-outcome.md`, **delete the previous outcome file**. `.project` only keeps the most recent prompt and outcome.

---

You are working in **Karakuri**. Follow `AGENTS.md`, including **no git writes of any kind**. Last step a `git rm` slipped into a combined shell command. Don't chain git commands with other commands. Read these first:
- `KARAKURI.md`
- the `karakuri-executor` and `karakuri-designer` skills
- TODO.md: Z1, O5 and M2
- `lib/karakuri_web/live/workflow/{index,show,components}.ex`
- `lib/karakuri_web/live/designer/{show,components}.ex`
- `lib/karakuri/compiler.ex` (phase 5: output)
- `lib/karakuri/executor.ex` (`final_output/3`)
- `lib/karakuri/designer/agent/agent.ex`, `designer/agent/mock_agent.ex` and `designer/report.ex`

## Goal

The run page `/workflows/:name` is what the user demos. It should show **what came out of the run** and **how data flowed through the steps**. Today it shows one line of raw JSON (demo 3 just shows `"completed"`) and step cards that list input *names* only. There are three parts. Keep the suite green after each, and run `mix test` between them.

## Part 1: named workflow outputs (Z1)

**The definition format.** A spec's `"output"` may be either:
- a single ref, as today, or
- an object mapping output names to refs, e.g. `{"rx_level": ["ref", "measure", "rx"], "work_order_id": ["ref", "work_order", "id"]}`

Rules for the object form:
- Names are snake_case strings and keep the spec's order.
- Each value must be a whole ref, never a literal, checked by the same `compile_ref` as today.
- An empty object is invalid.

**Compiler:**
- Phase 5 accepts both forms. The object form compiles to a **keyword-free ordered representation**, e.g. a list of `{name, ref}` pairs, with names kept as strings. **Never `String.to_atom`.**
- An error names the offending key, e.g. `workflow: output "rx_level": no step "measure"`.
- Add tests for both forms, the empty object, a literal value and a bad ref.

**Executor:**
- `final_output/3` resolves a single ref as today.
- For the pairs form it returns a map from name to value. A name whose ref doesn't resolve (a failed run that stopped earlier) is left out. An empty result becomes `nil`.
- `execution.output` and the `:workflow_finished` payload carry that map.
- Add executor tests for both forms, and for a failed run with a partial output.

**Designer:**
- The spec shape in `Designer.Agent`'s instructions shows the object form as the normal case and the single ref as also allowed.
- Add one rule: *"Output the data the requirement is about: the values the steps found or measured, named. When the requirement doesn't say what to return, return that data, not a status like 'completed'. Return only what it asks for, not whole objects."* This covers Z1, O5 and M2.
- `Report` compacts each named output, as it does step outputs.
- Update the mock agent's scenarios to use named outputs where they return more than one value. At least the demo 3 / ZTD scenario should output the measured levels and the work order id, not the completion state.
- The generated prompt changes on purpose. Say so in the outcome.

**Examples:**
- Pick at least one seeded workflow in `Workflow` whose result is naturally several values (the optical demo is a good candidate) and switch it to named outputs.
- Keep `extract_number` as a single ref, so both forms stay covered.

## Part 2: the result panel and step cards

Share these components between `WorkflowLive.Show` and the designer's review (`DesignerLive.Show`, the "Dry run on your sample" section), so a dry run and a real run look the same.

**Result panel** (replaces the `Result:` line):
- A status badge (running / completed / failed) and the run's total duration (first step's `started_at` to last step's `finished_at`).
- A named output shows one row per name, in definition order, with the humanized name and its value.
- A single output shows one value.
- A value that is a map or list, or longer than ~120 characters, renders as pretty-printed JSON inside a collapsed `<details>` with a one-line summary, e.g. `map, 14 keys` or the first 80 characters.
- A failed run with a partial output shows what it has, plus "The run stopped at step X" linking to that step's card (`#workflow-step-<name>`).
- Before any run: "Not run yet".

**Step card** (`workflow_step/1`):
- **Inputs with their source.** One row per input:
  - the humanized name
  - its **source**: `← input` for `{:args, _}`, `← <Step name> · <field>` for `{:ref, step, field}`, and nothing for literals
  - its **value**: the resolved value from `execution_step.input` once the step has run, otherwise the literal or "—"

  The source text links to the referenced step's card.
- **Duration** (e.g. `120 ms`, `2.4 s`) next to the status icon, instead of only the timestamp. Keep the timestamp in the timeline's start column.
- **Outputs** use the same value rendering as the result panel, so large values such as the TMF work order or HTTP bodies are collapsed.
- **Errors:**
  - `{:input_error, %{ref:, problem:}}` reads like the designer report does (reuse that wording; move it to a shared function if needed)
  - `{:tool_result, reason}` shows the reason
  - `{:tool_error, text}` is collapsed with its first line visible
- Show the tool's **catalog key** (`date_window@1`) instead of the humanized module name. Look it up with `Toolbox.entry_for_module/1`.

Put formatting (duration, value summary, source text) in plain functions and unit-test them. LiveView tests assert on element ids, not on layout classes.

## Part 3: the input form

- Use a one-line `text` input instead of the textarea, unless the workflow's last input contained a newline or is longer than 120 characters. The optical demo takes JSON and keeps the textarea.
- **Keep the value after Start.** Assign it on submit, and keep it when the page re-renders on notifications.
- **Disable Start while this workflow's run is in progress** (its last execution's status is `:in_progress`) and show a spinner on the button. The existing `:busy` flash stays for a run of another workflow.
- Prefill from the designer: when a design is saved, the save path (`DesignerLive.Show`) navigates to `/workflows/<name>?input=<sample>`, and the Show page uses `input` as the initial value. Check whether the sample is too long for a URL. If it is over ~2 kB, skip the prefill and say so in the outcome.

## Also: drop persistence from the plan

The user decided **Postgres is out of scope for the PoC**. Workflows stay in memory. Leave the Ecto/Postgres setup as it is (don't remove deps or the Repo). Change the docs only:
- TODO.md: replace the 2026-10-19 "Keep Ecto/Postgres" line with a Decided line, `2026-12-05 — Persistence is out of scope for the PoC; the store stays in memory. Ecto/Postgres stays configured but unused.` Remove "the module persistence will back" from the 2026-12-05 split line.
- KARAKURI.md: the In-scope sentence and the `WorkflowStore` row.
- The `karakuri-executor` skill: the `WorkflowStore` row.
- Also: `grep -rni "persist\|ecto\|postgres" KARAKURI.md TODO.md .claude/skills lib/karakuri/executor` and fix any other place that promises persistence.

## Done when

- `mix precommit` passes, and the suite was green after each part.
- The boundary grep is still clean, and `grep -rn "String.to_atom" lib` finds nothing new.
- Manual check, described in the outcome:
  - run `extract_number`, the optical demo and demo 3 (with a mock hostname that passes and one with `-late-`) from `/workflows/...`
  - describe what the result panel and step cards show in each case
  - if you can, attach screenshots to the outcome as `.project/run-page-*.png`
- TODO.md:
  - Z1 is done
  - O5 and M2 point at the new prompt rule (keep them open until a real-model run confirms)
  - add under "Designer UI" or "Later" the items not done here:
    - the workflow list as cards (description, step count, last run status)
    - Reset with a confirmation
    - a top nav
    - a Stop button for designs (U1)
- The outcome lists every changed public function or component (old → new), and any change to the definition format, so later prompts can follow.
