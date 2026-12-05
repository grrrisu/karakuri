# Outcome: run page (named outputs, data flow on step cards, input form)

- Date: 2026-12-05
- Branch: `ui-improvements` (base: `main` @ `2b0938e`, HEAD `ec13174`)
- Prompt: `.project/2026-12-05-run-page-prompt.md`
- Commit: none, the changes are uncommitted. As asked, the previous outcome file is deleted. No git command was run in this step, alone or chained.

## Result

All three parts and the persistence doc change are done. The suite was green after each part. I ran `mix test` between the parts:

| After | Tests |
| --- | --- |
| baseline | 330 |
| part 1 | 341 |
| part 2 | 354 |
| part 3 | 359 |
| final, with the label fix | 360 |

`mix precommit` passes.

Checks:
- The boundary grep (`Phoenix|KarakuriWeb|Jido|Designer` in `executor.ex`, `compiler.ex`, `toolbox.ex`, and `executor/` except `runner.ex`) finds nothing.
- `grep -rn "String.to_atom" lib` finds nothing.
- `Process.sleep` and `dbg` aren't found in `lib` or `test`.

## Part 1: named workflow outputs (Z1)

**Definition format (changed).** A spec's `"output"` is either a single ref, as before, or an object of named refs:

```json
"output": {"rx_levels": ["ref", "measure", "rx"], "work_order_id": ["ref", "work_order", "id"]}
```

- Names are snake_case (`^[a-z][a-z0-9_]*$`), and each value must be a whole ref. An empty object is invalid.
- It compiles to `%Workflow{output: [{"rx_levels", {:ref, "measure", :rx}}, …]}`: a list of `{name, ref}` pairs with string names, in the spec's order. A single ref still compiles to `{:args, _}` / `{:ref, _, _}`.
- **Keeping the order:** `Compiler.compile/2` with a JSON string decodes the output a second time with `objects: :ordered_objects`. A spec given as a decoded map keeps the order of a `Jason.OrderedObject` output; a plain map gets sorted names, since map order is lost by then. The mock agent's specs use `Jason.OrderedObject`.
- **Messages:**
  - `workflow: output "rx_level": ref to unknown step "measure"` — this reuses `compile_ref`'s wording rather than the prompt's example "no step".
  - `workflow: output "x": must be a ref, …`
  - `workflow: output must not be an empty object`
  - `workflow: output "Rx Level": name must be snake_case, e.g. "rx_level"`
  - The literal-output message now mentions the object form too.
- **Executor:** `final_output/3` returns the ref's value for a single ref. For named refs it returns a map from name to value, leaving out names whose ref didn't resolve, and `nil` if none resolved. `execution.output` and the `:workflow_finished` payload carry that map.
- **Tests:**
  - compiler: order from JSON, sorted names from a map, empty object, literal value, bad refs (unknown step, unknown field, malformed — all collected), name format
  - executor: named output, a failed run with partial output, nothing resolved
- **Designer:**
  - The spec shape in `Designer.Agent`'s instructions shows the object form as the normal case, with one paragraph saying a single ref is also allowed.
  - New rule: "Output the data the requirement is about: the values the steps found or measured, named. When the requirement doesn't say what to return, return that data, not a status like "completed". Return only what it asks for, not whole objects."
  - **The generated prompt changes on purpose:** the spec shape, the new paragraph and the new rule. `prompt_test` checks both.
  - `Report` compacts a named output per name, like a step's output fields (`report_test`).
  - **Mock agent:** the `optical` scenario outputs `rx_levels`, `statuses`. The `ZTD` scenario outputs `rx_levels`, `statuses`, `work_order_id`, no longer the completion state.
- **Seeded examples:** `oma_attenuation_composite` and `oma_attenuation_elixir` output `rx_levels`, `statuses`, `measurement_id`. `extract_number` and `oma_attenuation` stay single refs.

## Part 2: result panel and step cards
- **`KarakuriWeb.RunFormat`** (new) holds plain, unit-tested functions (`run_format_test.exs`):

  | Function | What it does |
  | --- | --- |
  | `duration/2` | `120 ms`, `2.4 s`, `1 min 5 s` |
  | `run_duration/1` | first step's `started_at` to last step's `finished_at` |
  | `collapse?/1`, `inline/1` | whether a value is collapsed; the one-line form |
  | `summary/1` | `map, 14 keys`, `list, 2 items`, or the first 80 characters |
  | `pretty/1` | pretty JSON, also for JSON text such as HTTP bodies |
  | `source/1` | `{"← input", nil}`, `{"← Work order · id", "work_order"}`, or `nil` |
  | `error_text/1`, `error_details/1` | a step error, and the full text behind it |
  | `label/1` | a name as a label |
  | `textarea?/2` | part 3 |
- **Shared input-error wording:** it moved from `Designer.Report` to `Karakuri.Executor.Execution.describe_input_error/1`. Report and UI use it.
- **Collapsing (deviation):** a map or list is collapsed only when its one-line JSON is longer than 120 characters. Otherwise it shows inline, e.g. `["-21.39","-7.44"]`. Collapsing every list would hide the measured levels in the result panel behind "list, 2 items".
- **Result panel `run_result/1`** (`#workflow-result`, `#design-output` on the review):
  - Header: status badge `#<id>-status` (running with a spinner, completed, failed) and the duration `#<id>-duration`.
  - Named outputs: one row per name in definition order, `#<id>-<name>`. A single output: `#<id>-value`.
  - A failed run shows "The run stopped at step X" (`#<id>-stopped`), linking to `#workflow-step-x`.
  - Before any run: "Not run yet" (`#<id>-not-run`). `data-status` is on the section.
- **Step card `workflow_step/1`:**
  - Header: the catalog key from `Toolbox.entry_for_module/1` (`#workflow-step-<name>-tool`), and the duration (`#workflow-step-<name>-duration`). The timestamp stays in the timeline's start column.
  - Inputs, in the tool's param order: label, source (`#workflow-step-<name>-source-<key>`) linking to the referenced step's card, and value (`#workflow-step-<name>-input-<key>`). The value is the resolved one once the step ran; before that, the literal, or "—" for a ref.
  - Output: through `output_fields/1`, so large values collapse.
  - Error: `#workflow-step-<name>-error`. Input errors use the report's wording, a tool result shows its reason, and a tool error shows its first line with the rest under "Details".
  - The targeted card gets a ring (`target:` variant), and cards get a hover shadow.
- **Both pages:** `WorkflowLive.Show` and the designer review (`DesignerLive.Show`) both render `workflow_steps/1`. The attempt cards in the design timeline render their output with `value/1`.
- **Two display fixes found in the manual check:**
  - `Phoenix.Naming.humanize/1` drops a trailing `_id` (`measurement_id` → "Measurement"). The components now use `RunFormat.label/1` ("Measurement id").
  - The timeline's start column showed microseconds: `%3f` doesn't truncate. Times are truncated to milliseconds now.
- **Width (fixed after review by the user):** the run page used only the right half of the screen. daisyUI's vertical timeline gives each row the columns `var(--timeline-col-start, minmax(0, 1fr)) auto var(--timeline-col-end, minmax(0, 1fr))`, so the timestamp column was as wide as the cards. `workflow_steps/1` now sets `[--timeline-col-start:7rem]` on the list. The timestamps take a fixed narrow column and the cards fill the rest, on the run page and in the designer review (which keeps its page's `max-w-4xl`). A first fix with `max-content` left the line crooked: each `<li>` is its own grid, so rows with different time widths (proportional digits, the `--:--:--.---` placeholder) got different columns. The fixed width plus `tabular-nums` on the times keeps the line straight. The five screenshots were taken after the width fix but before the alignment fix, so the line can be a pixel off between rows in them.
- **LiveView tests** (`workflow_live_test` › "result panel and step cards"): not run yet with sources and literals, a completed run (status, value, durations, resolved input, output), a failed run (stopped link, step error). In `designer_live_test`, the ZTD review shows `#design-output-rx_levels`, `#design-output-work_order_id`, and the collapsed work order.

## Part 3: the input form
- **Textarea or text:** `RunFormat.textarea?(workflow, value)` picks a textarea when a step reads the input with `json@1`, or when the value has a newline or is over 120 characters.
  - **Deviation:** the prompt said to decide from the workflow's last input, but the optical demo's sample `{"device": "ipd-504", "port": "2"}` is short and on one line. Executions don't store their args either. Reading the definition makes the optical demo keep its textarea.
  - The type is decided from the value at load and after Start, never while typing, so the field doesn't swap under the cursor.
- **The value is kept:**
  - Start assigns it.
  - `phx-change="change_input"` (debounce 300 ms) keeps it in assigns, so a re-render on a notification doesn't reset it.
  - `?input=` sets the initial value.
- **Start is disabled** (`#start-workflow[disabled]`) with a spinner and "Running…" while this workflow's last execution is `:in_progress`. The `:busy` flash stays for another workflow's run.
- **Prefill from the designer.** **Deviation:** "Open and run it" (`#saved-workflow-link`) now links to `/workflows/<name>?input=<sample>`; Save doesn't navigate away automatically. That keeps the "Saved as …" confirmation and the existing save flow. Samples over 2 kB get the link without `input`. The demo samples are a hostname and a short JSON, far below that.
- **Tests:** text vs textarea, `?input=` prefill, value kept after Start, Start disabled while running (and not for another workflow), and the saved link's `?input=`.

## Persistence dropped from the plan
- **TODO.md:**
  - a Decided line: "2026-12-05 — Persistence is out of scope for the PoC; the store stays in memory. Ecto/Postgres stays configured but unused." It replaces the 2026-10-19 "Keep Ecto/Postgres" line and notes that `mix test` still needs Postgres.
  - "the module persistence will back" is removed from the split line.
- **KARAKURI.md:** the In-scope sentence and the `WorkflowStore` row.
- **`karakuri-executor` skill:** the `WorkflowStore` row.
- **`WorkflowStore` moduledoc:** it no longer says "storage-neutral, so it can be backed by a database".
- The grep (`persist|ecto|postgres`) now finds only these statements, `:persistent_term`, and `Ecto.UUID` in two tools.

## Manual check
- **Setup:**
  - `PORT=4001 MOCK_AGENT=1 mix phx.server`, because another server was on 4000.
  - **The integrated browser tools didn't work:** every call was interrupted, even reading the page. So I drove headless Chrome over the DevTools protocol with a scratch Node script (`/tmp/karakuri-cdp/cdp.mjs`, no new dependencies).
  - Demo 3 was designed with the mock agent's `ZTD` scenario on `/designer`, saved as `ztd_predeployment`, and opened through "Open and run it".
- **Screenshots** in `.project/`:

| File | Case | What it shows |
| --- | --- | --- |
| `run-page-extract-number.png` | `extract_number` | Result `completed`, `0 ms`, value `42`. Each card shows `regex@1`, `Text ← input` / `← Sentence · match` / `← Quote · match` with the resolved texts, and the pattern literals. |
| `run-page-optical.png` | `oma_attenuation_composite` with `{"device": "ipd-504", "port": "2"}` (textarea) | Result `completed`, `3.1 s`: Rx levels `["-7.82","-8.97"]`, Statuses `["OK","OK"]`, Measurement id `1`. The `measure` card shows `attenuation_composite@1`, `3.0 s`, the results collapsed as `list, 2 items`. |
| `run-page-designer-review.png` | designer review of the ZTD design | The same timeline and result panel (`#design-output`): Rx levels, Statuses, Work order id. |
| `run-page-ztd.png` | `ztd_predeployment` with `ipd-mus999-olt-fh-01`, prefilled from the saved link | Result `completed`, `3.1 s`, the three named outputs. Every card shows its catalog key, duration, sources (e.g. `From ← Work order · requested_start_date`), resolved values, and the work order collapsed as `map, 14 keys`. |
| `run-page-ztd-late.png` | `ztd_predeployment` with `ipd-late-olt-fh-01` | Result `failed`, `31 ms`, the partial output Work order id `WO-ipd-late-olt-fh-01`, and "The run stopped at step Within dates" with a link. The `within_dates` card shows the error `… is after to …` in red. The later cards show their sources and "—" for values not reached. |

## Changed public functions and components (old → new)

| Old | New |
| --- | --- |
| `%Workflow{output: ref}` | `%Workflow{output: ref \| [{name, ref}]}` (names are strings) |
| `execution.output` / `:workflow_finished` `output`: the ref's value | the same for a single ref; a `%{name => value}` map for named refs (partial on failure, `nil` if empty) |
| `WorkflowLive.Components.workflow_steps(workflow_steps:, execution:)` with slots `workflow_input`, `workflow_output` | `workflow_steps(workflow:, execution:, result_id: "workflow-result")` with slot `workflow_input`; the result panel is built in |
| — | `WorkflowLive.Components.run_result/1` (`id`, `workflow`, `execution`), `run_status_badge/1`, `value/1` |
| `WorkflowLive.Components.workflow_step/1` (inputs as names only) | same name; inputs with source and value, catalog key, duration, collapsed values, error details |
| `WorkflowLive.Components.format_value/1` | kept, now `RunFormat.inline/1` (maps and lists as JSON, no longer `inspect`) |
| `WorkflowLive.Components.format_error/1` | removed; `RunFormat.error_text/1` and `error_details/1` |
| `Designer.Report` private `spec_ref`/`input_problem` | `Karakuri.Executor.Execution.describe_input_error/1` |
| `WorkflowLive.Show.input_form/1` (`workflow`) | `input_form(workflow:, value:, running:)`; field `#workflow-input`, button `#start-workflow` |
| `#workflow-result` (a `<span>` with JSON) | `#workflow-result` (a `<section data-status>` with `-status`, `-duration`, `-value` / `-<name>`, `-stopped`, `-not-run`) |
| `#design-output` (a `<strong>`) | the result panel with id `design-output` |
| `#saved-workflow-link` → `/workflows/<name>` | `/workflows/<name>?input=<sample>` (≤ 2 kB) |
| — | `KarakuriWeb.RunFormat` (new module, see part 2) |

## TODO.md
- **Decided:** persistence out of scope; named outputs (Z1); the run page.
- **Z1** is removed as done.
- **O5 and M2** point at the new prompt rule and stay open until a real-model run confirms it.
- **New U6** under Designer UI: the workflow list as cards (description, step count, last run status); Reset with a confirmation; a top nav; a Stop button for running designs (U1).

## Docs
- **KARAKURI.md:** the definition's output can be named (format and run output); persistence; the open question is now "does the output rule work?".
- **`karakuri-executor` skill:** the output forms and how order is kept; the `WorkflowStore` row.
- **`karakuri-designer` skill:** Report compacts per name, the ZTD scenario's outputs, and the review's shared components and prefill link.

## Files
- **New:**
  - `lib/karakuri_web/run_format.ex`, `test/karakuri_web/run_format_test.exs`
  - `.project/run-page-*.png` (5)
- **Deleted:** `.project/2026-12-05-runner-refactor-outcome.md`
- **Changed:**
  - executor and compiler: `compiler.ex`, `executor.ex`, `executor/{execution,workflow,workflow_store}.ex`
  - designer: `designer/{report,agent/agent,agent/mock_agent}.ex`
  - web: `karakuri_web/live/workflow/{components,show}.ex`, `karakuri_web/live/designer/{show,components}.ex`
  - tests: `compiler_test`, `executor_test`, `designer/{report,prompt,optical_demo}_test`, `tool/attenuation_test`, `workflow_live_test`, `designer_live_test`
  - docs: `KARAKURI.md`, `TODO.md`, both skills
