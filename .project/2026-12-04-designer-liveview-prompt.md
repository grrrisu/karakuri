# Prompt: designer LiveView (describe → watch → review → save → run)

- Date: 2026-12-04
- Branch: `designer-workflow-2` (base: `a91a4d3`)
- Follows: `2026-12-04-designer-backend-outcome.md`
- When you write your outcome to `.project/2026-12-04-designer-liveview-outcome.md`, **delete the previous outcome file**. `.project` only keeps the most recent prompt and outcome.

---

You are working in **Karakuri**. Follow `AGENTS.md`, including **no git writes** and its Phoenix 1.8 / LiveView / HEEx / form rules. Read these first:
- `KARAKURI.md`: "PoC goal", "Demo", "Seeing what the agent does", "Outcomes" and "Who calls whom"
- The moduledoc of `Karakuri.Designer.Registry` (the four broadcast messages)
- `.project/2026-12-04-designer-backend-outcome.md`
- The existing UI: `lib/karakuri_web/live/workflow/{index,show,components}.ex`, `lib/karakuri_web/components/main_components.ex`, `router.ex`
- TODO.md: S1, S2, W1, W3, W4, W5 and T1

## Goal

The PoC loop end to end in the browser:

> describe → the agent designs it (live) → review the extracted values → save → run, with no designer involved.

Everything here is built and tested with the **mock agent**. A real-model check comes at the very end and is optional.

## Rules

- **The page reads decisions from the session** (`Designer.Registry.get_session/2`), never from the event stream. Events only feed the timeline.
- **Subscribe first, then read the session.** On mount, if `connected?`, subscribe to `Designer.topic(id)`, then load the session and build the timeline from `session.attempts` and `session.messages`. Live messages that arrive afterwards are appended. Duplicates must not show twice: key the timeline entries, e.g. attempts by their index from the oldest, events by kind plus `call_id`/`tool_call_id` where present.
- The executor modules (`Karakuri.Executor`, `Workflow`, `Execution`, `Tool.*`, `Karakuri.Compiler`, `Karakuri.Toolbox`) stay free of designer, Jido and Phoenix references. LiveViews may call `Karakuri.Designer` and `Karakuri.Executor.Server`.
- **Humans never edit a definition.** The only thing the user can change on review is the **name**.
- Use the existing look: the daisyUI `timeline` in `workflow/components.ex`, `<Layouts.app>`, `<.main_title>`, `<.input>`, `<.icon>`. Don't restyle existing pages.
- Every key element gets a DOM id, and tests select by id (`has_element?/2`, `element/2`), never by raw HTML or text.
- Tests use `assert_receive` / `render_async` / `:sys.get_state`, never `Process.sleep`.

## Tasks

### 1. Backend: validate the model's name on Save

`Karakuri.Designer.save_workflow/4`: when `name` is nil, validate the model's name with the same rule as a user-supplied name (`^[a-z][a-z0-9_]*$`, max 64 characters). An invalid model name returns `{:error, :invalid_name}`, and the page then asks for a name.

Also add a public `Designer.valid_name?/1` that the page uses to decide whether to show the field as "needs a name". Test both in `designer_test.exs`.

### 2. Routes and navigation

In `router.ex`, in the existing `scope "/", KarakuriWeb`:
- `live "/designer", DesignerLive.New`
- `live "/designer/:session_id", DesignerLive.Show`

Navigation:
- `WorkflowLive.Index` gets a "Design a workflow" link (`id="new-design-link"`) to `/designer`.
- `HomeLive` gets the same link if it lists entry points.

### 3. `DesignerLive.New` (`lib/karakuri_web/live/designer/new.ex`)

- A form via `to_form/2` (`id="design-form"`) with two `<.input type="textarea">` fields:
  - `requirement`, labelled "What should the workflow extract?"
  - `sample`, labelled "Sample input"
- Both are required. An empty field is a form error on that field, and nothing starts.
- Under the sample field: "The agent sees this text to design the workflow and tests it on it."
- Optional query params `?requirement=…&sample=…` prefill the form. This is what "Try again" uses.
- On submit, call `Designer.start_session(requirement, sample)`:
  - on `{:ok, session}`, `push_navigate` to `/designer/#{session.id}`
  - on `{:error, reason}`, show a flash error and keep the form

### 4. `DesignerLive.Show` (`lib/karakuri_web/live/designer/show.ex`)

**Mount and params**
- Unknown session id: show a not-found state (`id="design-not-found"`) with a link back to `/designer`. No crash.
- Assigns: `session`, `timeline`, `form` (the name form), `save_error`.

**Header**
- the requirement
- the sample in a collapsible `<details>` (`id="design-sample"`)
- a status badge (`id="design-status"`): running, completed, impossible or failed
- "checks used n of budget"

**Live timeline** (`id="design-timeline"`), one entry per item, in order:

| Source | Entry |
| --- | --- |
| `:design_event` `:tool_started` with `tool_name` | "Checking draft n…", "Submitting…" or "Reporting impossible…". n is the count of check tool starts so far. |
| `:design_checked` attempt | The result. For `passed`: the output and each step's output. For `invalid`: the error list. For `failed`: the failed step and its error, plus the outputs of the steps that ran. Mark `submitted?` attempts as submits. Ids `id="attempt-#{index}"`, where index starts at 1 from the oldest attempt. |
| `:design_event` `:llm_completed` with non-empty `text` | The agent's words |
| `:design_event` `:llm_completed` with non-empty `thinking_content` | A **collapsible "Reasoning" block** (`<details>`, closed by default, `id="reasoning-#{call_id}"`) holding the thinking text. **Thinking stays on**; don't enable the commented-out `thinking: disabled` option. |
| `:request_failed` / `:request_cancelled` | The reason, shown as a warning |

- Ignore every other event kind.
- While the session is `:running`, show a "Designing…" indicator (`id="design-running"`).
- When the timeline is rebuilt from the session on mount, build the same entries from `session.messages` and `session.attempts`.

**End states.** Shown below the timeline. Switch on `@session.status` (re-read the session on `:design_ended`).

*Completed* (`id="design-review"`):
- **"Extracted values":** the dry run from `session.execution`, rendered with the existing `workflow_steps` component (`workflow_steps={@session.workflow.steps}`, `execution={@session.execution}`):
  - the `workflow_input` slot shows the sample, shortened
  - the `workflow_output` slot shows the result prominently
- Above it, one sentence: "Check that these are the values you expect — a pattern can match the wrong text and still pass."
- **Save form** (`id="save-form"`): a name input prefilled with the model's name and a Save button.
  - If `Designer.valid_name?/1` is false for the model's name, the field starts empty with the hint "Give it a name: lowercase letters, digits, underscores."
  - On submit, call `save_workflow(session.id, name)`:
    - `{:ok, name}`: replace the form with "Saved as *name*" and a link `id="saved-workflow-link"` to `/workflows/#{name}`
    - `{:error, :already_exists}`: a field error "A workflow with this name exists — choose another name."
    - `{:error, :invalid_name}`: a field error with the rule
    - `{:error, :already_saved}`: show the saved state
- A "Discard and try again" link (`id="try-again-link"`) goes to `/designer?requirement=…&sample=…`.

*Impossible* (`id="design-impossible"`): the reason, the suggested tools as badges, and the try-again link.

*Failed* (`id="design-failed"`): the reason, and the try-again link.

**`:design_saved` from another tab:** re-read the session and show the saved state.

**Components.** Put reusable pieces in `lib/karakuri_web/live/designer/components.ex` (`attempt/1`, `reasoning/1`, `status_badge/1`). Render step outputs as maps of field → value and never `inspect` a whole struct. The same fix applies to W3: `workflow_step` in `workflow/components.ex` inspects the whole execution step today; change it to show the output fields.

### 5. Executor-side web and server bugs the demo hits

- **S1:** `Executor.Server` with an unknown workflow name must not crash. `start_workflow` returns `{:error, :not_found}`.
- **S2:** `start_workflow` becomes a **call** returning `:ok | {:error, :busy | :not_found}`. `WorkflowLive.Show` shows a flash for the errors and "started" only on `:ok`.
- **W1:** `WorkflowLive.Show` updates on any notification for `@workflow.name`, not only after you click Start.
- **W4:** an unknown `/workflows/:workflow` shows a not-found state (`id="workflow-not-found"`) and doesn't crash.
- **W5:** remove the `dbg` in `handle_info`, fix the `flash_notfication` typo, fix `tabindex="2  "`.
- **T1:** `workflow_live_test.exs` waits for the `:workflow_finished` broadcast before asserting results.

Tests for each, in `server_test.exs` and `workflow_live_test.exs`.

### 6. Tests (`test/karakuri_web/live/designer_live_test.exs`)

Use the mock agent's `"wait: …"` scenario so the test subscribes before the agent starts, then release it with `:go` as the registry tests do. Put a helper in `test/support/` (e.g. `DesignerHelpers.release_agent/1`) rather than reaching into Registry state from each test. That also improves B3: have the Registry expose a test-only `agent_task_pid/2` or similar if needed, and say what you chose.

- **New form:**
  - empty fields show errors and start nothing
  - a valid submit navigates to `/designer/:id`
  - query params prefill the form
- **Happy path (mock default scenario):**
  - while waiting, `#design-running` shows
  - after release: `#attempt-1` (invalid) and `#attempt-2` (passed) appear, `#design-status` is completed, and `#design-review` shows the extracted value `"42"` for the sample `"The answer is 42"`
- **Save:**
  - save with the model's name: `#saved-workflow-link` points to `/workflows/find_number`
  - navigate there, submit the input form with `"Total: 7"`, wait for `:workflow_finished`, and see `"7"`: the saved workflow runs with no designer involved
- **Name collision:** pre-add a workflow named `find_number`, then save gives a field error. Saving under another name works.
- **Invalid model name:** seed a completed session whose workflow name is `"Find Number"`. The field starts empty and Save without a name shows the error.
- **Impossible scenario:** `#design-impossible` shows the suggested tools.
- **Give-up scenario:** `#design-failed` shows, and `#try-again-link` carries the requirement and sample.
- **Reconnect/late mount:** let the mock finish **before** mounting the Show page. The page still shows both attempts and the review, built from the session alone.
- **Reasoning:** seed a session whose `messages` contain an `:llm_completed` with `thinking_content`. A closed `#reasoning-…` details element is rendered.
- **Unknown session id:** `#design-not-found`.

### 7. Optional: one real run

If `ANTHROPIC_API_KEY` is set:
- Start the server with the real agent (`MOCK_AGENT` unset), design the invoice case from the spike in the browser, save it, and run it on a different invoice text.
- Report in the outcome: what the timeline showed (did text, reasoning and check results appear as expected?), the time to completion, and anything that looked wrong.
- Don't change the agent prompt. Write proposals down instead.

## Done when

- `mix precommit` passes and the whole suite is green.
- The boundary grep from earlier prompts finds nothing.
- `grep -rn "Process.sleep\|dbg\|String.to_atom" lib test` finds nothing, except `String.to_atom` in generated Phoenix code if any. Name it if so.
- In KARAKURI.md:
  - "Demo" step 1 describes the browser flow.
  - The open question "Does the designer's dry run show in the UI timeline?" is answered (yes, on review, via `workflow_steps`) and removed.
- In TODO.md:
  - Mark Next 10 (UI) done, and S1, S2, W1, W3, W4, W5, T1 and B3 fixed.
  - Note anything new under a "Designer UI" heading.
