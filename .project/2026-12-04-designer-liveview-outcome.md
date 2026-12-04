# Outcome: designer LiveView (describe → watch → review → save → run)

- Date: 2026-12-04
- Branch: `designer-workflow-2` (base: `a91a4d3`)
- Prompt: `.project/2026-12-04-designer-liveview-prompt.md`
- Commit: none yet. The changes are uncommitted, and TODO.md uses `<hash>` as a placeholder. As asked, the previous outcome file is deleted.

## Result

The PoC loop works in the browser: **describe → the agent designs it live → review the extracted values → save → run, with no designer involved.** It is built and tested with the mock agent, and the user also ran it once with the real model (section 7).

Checks:
- `mix precommit` passes with the **whole suite green: 149 tests**, across four full runs.
- The boundary grep finds nothing.
- `grep -rn "Process.sleep\|dbg\|String.to_atom" lib test` finds nothing; there is no generated `String.to_atom`. To get there I removed a commented-out `# _ <- Process.sleep(500),` from `lib/karakuri/executor.ex`.

## 1. Backend: the model's name on Save
- `Designer.valid_name?/1` is public: `^[a-z][a-z0-9_]*$`, at most 64 characters, binaries only.
- `save_workflow/4` applies the same rule to the model's name when `name` is nil. An invalid one returns `{:error, :invalid_name}`.
- Tests in `designer_test.exs`:
  - `valid_name?/1`, including `nil` and an atom
  - a model name `"Find Number"` is refused, and saving under a user name then works

## 2. Routes and navigation
- `router.ex` has `live "/designer", DesignerLive.New` and `live "/designer/:session_id", DesignerLive.Show` in the existing scope.
- `WorkflowLive.Index` has a "Design a workflow" link (`#new-design-link`).
- **HomeLive is unchanged.** It has one call to action ("Start here" → `/workflows`), not a list of entry points, and the designer is one click from there.

## 3. `DesignerLive.New`
- The form is `to_form(…, as: :design)`, `#design-form`, with two `<.input type="textarea">` fields and the labels from the prompt. The hint under the sample is there too.
- Blank fields, after trimming, become field errors through `to_form(params, errors: …)`, and nothing starts.
- The requirement is trimmed. **The sample is kept as typed**, because whitespace can matter to a pattern.
- `?requirement=…&sample=…` prefill the form in `handle_params/3`.
- On submit, `Designer.start_session/2`:
  - `{:ok, session}` → `push_navigate` to `/designer/:id`
  - `{:error, reason}` → a flash error, and the form keeps its values

## 4. `DesignerLive.Show`
- **Mount:** subscribe first (when connected), then `Registry.get_session/1`. An unknown id shows `#design-not-found` with a link back.
- **Header:**
  - the requirement as the title
  - `#design-status`, a status badge with `data-status`
  - `#design-checks` ("Checks used n of 3")
  - the sample in `<details id="design-sample">`
- **Timeline** (`#design-timeline`):
  - A **LiveView stream** of entries built by a new pure module, `KarakuriWeb.DesignerLive.Timeline`.
  - Every entry has a stable id: `tool-<tool_call_id>`, `attempt-<n>` (n from the oldest), `text-<call_id>`, `reasoning-<call_id>` or `warning-<event id>`.
  - The struct remembers the ids it has produced. An event that arrives both in the session and live gives no second entry and doesn't bump "Checking draft n…"; a re-inserted id would update in place anyway.
- **Entries:**
  - `:tool_started` → "Checking draft n…", "Submitting…" or "Reporting impossible…"
  - attempts → `attempt/1` (`#attempt-n`, `data-status`). It shows the output and each step's output for `passed`, the error list for `invalid`, and the failed step plus the outputs of the steps that ran for `failed`. Submits are labelled "Submit n".
  - `:llm_completed` → the agent's text, and the thinking as `reasoning/1`: `<details id="reasoning-<call_id>">`, closed by default. **Thinking stays on.**
  - `:request_failed` / `:request_cancelled` → a warning
  - everything else is ignored
- **Decisions come from the session only.** On `:design_checked`, `:design_ended` and `:design_saved`, the page re-reads the session. New attempts come from `session.attempts` (`Timeline.attempts/2`), and the end state comes from `@session.status`. `:design_event` only feeds the timeline.
- **Rebuilding on mount:** `Timeline.from_session/1` walks `session.messages` and places each attempt after the `tool_completed` of the check or submit that recorded it (its result status is passed/invalid/failed). Attempts it can't place go at the end (see U2).
- **Running:** `#design-running` with a dots spinner.
- **Completed** (`#design-review`):
  - "Extracted values" and the warning sentence, then the existing `workflow_steps` with `session.workflow.steps` and `session.execution`. The sample is shortened in the input slot, and the result shows prominently as `#design-output` in the output slot.
  - The save form `#save-form` (`#save_name`): prefilled with the model's name, or empty with `#name-hint` when `valid_name?/1` is false. On submit:
    - `{:ok, _}` → `#design-saved` with `#saved-workflow-link` to `/workflows/<name>`
    - `:already_exists` and `:invalid_name` → field errors
    - `:already_saved` → re-read the session
- **Impossible** (`#design-impossible`): the reason, plus the suggested tools as badges `#suggested-tool-<tool>`.
- **Failed** (`#design-failed`): the reason.
- **Try again:** `#try-again-link` ("Discard and try again" when completed) goes to `/designer?requirement=…&sample=…`.
- **Saved from another tab:** `:design_saved` → re-read the session → the saved state.
- **Components** (`lib/karakuri_web/live/designer/components.ex`): `status_badge/1`, `timeline_entry/1`, `attempt/1`, `reasoning/1`. Step outputs go through `output_fields/1`, which lists field → value; whole structs are never `inspect`ed.

## 5. Executor-side web and server bugs
- **S1/S2:** `Executor.Server.start_workflow/2` is now a **call**, returning `:ok | {:error, :busy | :not_found}`. An unknown name no longer crashes the Server. The cast clauses are gone.
- **W1:** `WorkflowLive.Show` updates on any notification for `@workflow.name`.
- **W3:** `workflow_step` shows `output_fields/1`, plus `Error: tag: reason` for a failed step, instead of `inspect(@execution_step)`. `format_value/1` and `format_error/1` are public for the designer page.
- **W4:** `/workflows/<unknown>` renders `#workflow-not-found`.
- **W5:** the `dbg` is removed, `flash_notfication` is renamed to `flash_notification`, and `tabindex="2  "` is now `"2"`. The result `<span>` got `id="workflow-result"` for tests.
- **S2 in the page:** `:ok` flashes "started"; `:busy` and `:not_found` flash an error.
- **T1:** the run test subscribes, waits for `{:notify, :workflow_finished, …}`, calls `:sys.get_state(Server)` (so the view has the broadcast too), and only then asserts.

## 6. Tests
- **`test/karakuri_web/live/designer_live_test.exs`** (13 tests, sync because it uses the application's Registry and Server):
  - **New form:**
    - blank fields give `textarea-error` on both and no session
    - a valid submit opens `/designer/:id` (`#design-running` shows)
    - query params prefill the form
  - **Happy path:**
    - `#design-running` shows while the mock waits
    - after the release: `#attempt-1` invalid, `#attempt-2` passed, no `#attempt-3`, status completed, `#design-output` "42", "2 of 3"
  - **Impossible:** `#design-impossible` and `#suggested-tool-pdf2text`.
  - **Give up:** `#design-failed`, and the exact `#try-again-link` href with the requirement and sample.
  - **Late mount:** the mock finishes before the page is opened; both attempts and the review are built from the session alone.
  - **Reasoning:** a seeded session with `thinking_content` renders `details#reasoning-call-1` without `open`.
  - **Unknown id:** `#design-not-found`.
  - **Save + run:**
    - save under the model's name → `#saved-workflow-link[href='/workflows/find_number']`
    - `Registry.clear()`, open the workflow page, submit `"Total: 7"`, wait for `:workflow_finished` → `#workflow-result` "7"
  - **Name collision:** pre-added `find_number` → `#save_name.input-error`; `find_number_2` saves.
  - **Invalid model name:** a seeded `"Find Number"` session → the field starts empty with `#name-hint`; saving with an empty name gives a field error; a valid name saves.
  - **Saved from another tab:** `Designer.save_workflow/1` outside the page → the page shows `#saved-workflow-link`.
- **`test/karakuri_web/live/designer/timeline_test.exs`:**
  - dedupe and draft counting
  - attempts that were already shown
  - placement of attempts and reasoning/text when rebuilding from a session
  - unplaced attempts going to the end
- **`workflow_live_test.exs`:**
  - T1 (waits for the broadcast)
  - W1 (a run started outside the page shows up)
  - S2 (busy → `#flash-error`, no `#flash-info`)
  - W4 (not found)
  - the new link on the index
- **`server_test.exs`:**
  - S1: unknown name → `:not_found`, same pid, the workflows are still there
  - S2: busy → `:busy`. The test sets a fake `execution_ref` with `:sys.replace_state` instead of racing a real run.
- **Test helpers (B3):** `Karakuri.Designer.Registry.agent_task_pid/2`, a public call documented "for tests and tooling", plus `test/support/designer_helpers.ex`:
  - `release_agent/2` sends `:go` to that pid
  - `seed_session/2` puts a session into the application's Registry with `:sys.replace_state`. LiveViews use the global Registry, so `start_supervised` with `sessions:` doesn't help there (U3).
  - `completed_session/3` builds a completed session from a spec with `Designer.run/2`
  - `registry_test.exs` now uses `release_agent/2`
- **Mock agent:** it now gives every event an `id` and gives tool events a `tool_call_id`, like real Jido events, so the timeline can key them. It also emits an `:llm_completed` with text ("Let me try a first draft."). `registry_test`'s expected message list includes it.

## 7. Real run (optional)
- My server on port 4000 couldn't start: an existing `beam.smp` (PID 13920, started 14:31, most likely the user's own `mix phx.server`) already holds the port. I didn't stop it.
- I started a second server on **4005** (`PORT=4005 mix phx.server`, real agent; `MOCK_AGENT` is commented out in `.env.dev`). It was later stopped when its background time limit ran out, so nothing of mine is left running.
- The browser run was driven by **the user**. My browser-tool calls (open/read page) were interrupted, so I couldn't watch the timeline myself or measure time to completion.
- What I can confirm:
  - The user reported "works", and the shared page ends on `/workflows/extract_magic_number`, a workflow designed, saved and opened from the browser.
  - The server log shows one design session (`a6875371-…`) whose agent made **one** `check_workflow` call, and no errors or warnings apart from the known ephemeral-token warning.
  - The log contains no key material.
- Not confirmed by me: whether the reasoning and text entries rendered as intended, and the timing. Worth a look by the reviewer on the shared page's session.
- No agent prompt changes.

## Deviations
- **HomeLive has no new link.** It has a single call to action, not a list of entry points.
- **The sample isn't trimmed** on the New form; only the requirement is.
- **Timeline state is a pure module** (`DesignerLive.Timeline`) instead of being computed inside the LiveView, so dedupe and placement are unit-tested.
- **`#workflow-result`** was added to the workflow page's result span for the save-and-run test.
- **The mock agent got event and tool-call ids and one text event**, which the timeline keys and tests need.
- **The busy tests fake a run in progress** with `:sys.replace_state` on the Executor Server, rather than relying on timing.

## New (TODO.md, "Designer UI")
- **U1:** a running design can't be stopped from the page. That needs cancel (1d).
- **U2:** placing attempts when the page is opened mid-design is a heuristic based on result statuses. A failed submit at 0 checks lands at the end; timestamps on attempts would make it exact.
- **U3:** the LiveView tests seed sessions into the application's Registry with `:sys.replace_state`.
- **U4:** the start-error flash shows `inspect(reason)`.
- **U5:** sessions and their stored events grow without bound (see Later: expire sessions).
