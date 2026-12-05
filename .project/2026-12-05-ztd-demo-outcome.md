# Outcome: WLA ZTD mock, IPlan completion, and demo 3

- Date: 2026-12-05
- Branch: `design-fano-like` (base: `9a36b3c`, HEAD `95c99f9`)
- Prompt: `.project/2026-12-05-ztd-demo-prompt.md`
- Commit: none, the changes are uncommitted. As asked, the previous outcome file is deleted.

## Result

Demo 3 works end to end: the agent designs it, the human saves it, and it runs from the UI. The mock agent covers it in tests. Haiku built it in three real runs:
- normal sample: designed on the first check
- `--generic-only`: designed on the first check
- `-late-` sample: failed at the date guard, as decided for M1

In every run, the ZTD start came before the measurement and "set to completed" was the last step.

Checks:
- `mix precommit` passes. The **whole suite is green: 317 tests** (280 before), across three full runs.
- The boundary grep (`Phoenix|KarakuriWeb|Jido|Designer` in `executor.ex`, `executor/` except `server.ex`, `compiler.ex`, `toolbox.ex`) finds nothing.
- `grep -rn "Process.sleep\|dbg\|String.to_atom" lib test` finds nothing.
- `grep -rn "localhost" lib priv` finds only `priv/static/assets/js/app.js`, the built bundle.

## Decided here (the user may override)

- **The mocks are stateless.**
  - A PATCH to `completed` answers with the completed work order and stores nothing. The next GET still finds it `inProgress`.
  - A ZTD start can be repeated for the same hostname.
  - Both moduledocs say so. Tests: `work_order_test` › "complete/3 answers with the completed work order and stores nothing", and `wla_test` › "is stateless".
- **M1: the gate stays strict.**
  - The New form has `#sample-hint`: "The sample must pass the workflow's checks, e.g. a hostname whose work order is due now: a workflow is only saved after a test run that reached its last step."
  - A failed session whose last attempt is a failed dry run shows `#failed-check`. It contains the step (`#failed-check-step`), the error (`#failed-check-error`), and why the workflow can't be saved: the steps after a failed one were never tried. If the step is a check, it suggests trying a sample that passes it.
  - There is no new outcome, and the gate is unchanged. A session whose last check didn't compile ("give up") shows no `#failed-check`. A test checks that.
- **The ESN is a literal.** `wla.md` says any value works for the PoC and gives `"ESN-POC-0001"` as an example. All three real runs used exactly that value.

## 1. WLA mock
- `Karakuri.Api.Wla.start/3` takes the hostname, the decoded body and `now`, and returns `{:ok, started}` or `{:error, :bad_request | :conflict, message}`.
- `KarakuriWeb.Api.WlaController.start/2` is routed as `post "/cip-routes/provisioning/ztd/:hostname/start"` in a new `scope "/wla"`, with `[:api, :api_auth]`.
- **Validation** answers 400 with `{"code": "400", "reason": "Bad Request", "message": …}`:
  - `sourceSystem must be a non-empty string`
  - `resourceItems must be a non-empty list`
  - `every resourceItem needs a non-empty resourceSerialNumber`
  - `invalid hostname "…"`, with the same pattern as `iplan_work_order@1`
- **`-ztdfail-`** gives 409 `{"code": "409", "reason": "Conflict", "message": "ZTD predeployment already running for <hostname>"}`.
- **Success** gives 200 with `hostname`, `status: "started"`, `sourceSystem`, `resourceSerialNumbers`, and `startedAt` (ISO 8601, ms).
- **Config:** `"wla" => %{base_url: ".../wla", auth: …}` is in `:apis`, in both `config.exs` and `runtime.exs` (follows `PORT`). `test.exs` needed nothing, because it uses `config.exs`'s map.
- **Tests:** `test/karakuri/api/wla_test.exs` and `test/karakuri_web/controllers/api/wla_controller_test.exs` cover success, statelessness, each validation error, `-ztdfail-`, and basic auth.

## 2. IPlan PATCH
- `patch "/tmf-api/workOrderManagement/v5/workOrder/:id"` → `WorkOrderController.update/2` → `WorkOrder.complete/3`.
- **404:** an id not of the form `WO-<hostname>` (hostname pattern as above).
- **400:** a missing or other `state` gives "only state completed is supported".
- **`-done-`:** `work_order/2` now builds the work order with `state: "completed"`. A search for `inProgress` finds nothing, and a PATCH gives 409 "work order is completed, expected inProgress".
- **Success:** 200 with the work order from `work_order/2` and `state: "completed"`. Nothing is stored.
- Errors keep the TMF shape (`code`, `reason`, `message`, `"@type": "Error"`). The reason phrase comes from `Plug.Conn.Status`.
- Tests are in `work_order_test` and `work_order_controller_test`, one per case.

## 3. Tools
- **`Tool.Params.hostname/2`** (new) is the hostname check shared by the tools: a non-empty string of `[A-Za-z0-9._-]`. `iplan_work_order@1` now uses it, and its messages are unchanged.
- **`wla_ztd_start@1`** (`Tool.WlaZtdStart`):
  - input `hostname`, `esn`; output `%{status, started_at}`
  - POST through `http@1` with `api: "wla"`
  - `deterministic?: false`, `side_effects?: true`
  - Errors go through `Params`. An unexpected answer gives `expected a ZTD start with status and startedAt, got: …`.
- **`iplan_complete_work_order@1`** (`Tool.IplanCompleteWorkOrder`):
  - input `id`; output `%{id, state}`
  - PATCH through `http@1` with `api: "iplan"`; the id is percent-encoded into the path
  - same flags as `wla_ztd_start@1`
- **Catalog examples:**
  - `wla_ztd_start@1`: `hostname: ["args", "hostname"], esn: "ESN-POC-0001"`. `iplan_work_order@1` has no hostname output to ref.
  - `iplan_complete_work_order@1`: `id: ["ref", "work_order", "id"]`.
- **Tool tests** (`wla_ztd_start_test`, `iplan_complete_work_order_test`):
  - against the mock endpoint
  - the exact request (method, path, body, auth, content type)
  - 409 cases, unexpected answers, param errors, id encoding
- **`--generic-only` still hides only `attenuation_composite@1`.**
  - The IPlan search has no raw endpoint in `iplan.md`, so `iplan_work_order@1` must stay.
  - The two new tools are one call each, and the generic form of both is documented and tested (below). Hiding them would only test the agent's JSON body writing, not the wiring that `--generic-only` is for.
  - The mix task's moduledoc and the README say this.
- **API references:**
  - `priv/designer/apis/wla.md` (new): the endpoint, the body, the literal-ESN advice, 409, and that `wla_ztd_start@1` does the same in one step.
  - `iplan.md` gets a step 3: `iplan_complete_work_order@1`, and the same with `http@1` (PATCH, path built with `template@1` `encoding: "url"`, body `{"state": "completed"}`).
  - No hosts or credentials. `prompt_test` checks that every configured API name appears, and it caught the missing `wla.md` before the file existed.
- **Generic path:**
  - `http@1` allows `PATCH` (it is in `@methods`).
  - `body` is `:any`, and a literal map is sent as JSON.
  - Two executor tests in `ztd_demo_workflow_test.exs` › "the same calls with generic tools":
    - `template@1` (url) → `http@1` POST with a literal body → `json@1` gives `"started"`
    - `iplan_work_order@1` → `template@1` (url) → `http@1` PATCH → `json@1` gives `"completed"`
- **Changed messages:** adding `"wla"` changed three test expectations: the "unknown api" lists, `Apis.owner/1`, and the compiler's url guard. The guard now reads `use api: "iplan" or "oma" or "wla" and path …`. I left the wording as it is.

## 4. Demo 3 workflow test
`test/karakuri/executor/ztd_demo_workflow_test.exs` runs `work_order` → `within_dates` → `ztd` (esn literal) → `port` → `measure` → `complete`, with output `["ref", "measure", "results"]`:
- **Normal hostname:** completes. Two site-end results on port `1.1.1`, `ztd` started, `complete` = `%{id: "WO-<hostname>", state: "completed"}`.
- **`-late-`:** steps are only `work_order` and `within_dates`, with "is after to".
- **`-ztdfail-`:** halts at `ztd` with `{:tool_result, "HTTP 409: …"}`. No `port`, no `measure`.
- **`-done-`:** halts at `work_order` with `{:tool_result, "no work order for …"}`.

## 5. Designer
- **MockAgent:** a `"ZTD"` scenario checks and submits the demo 3 spec. With a `-late-` sample, the check fails at `within_dates`, the submit is refused (free), the mock ends, and the session is `failed`, just like the real run 3.
- **`designer_live_test.exs`:**
  - "the sample hint is shown"
  - "give up" has no `#failed-check`
  - new `describe "demo 3: ZTD predeployment"`:
    - designs, saves and runs. `#side-effects-note` lists `wla_ztd_start@1`, `attenuation_composite@1` and `iplan_complete_work_order@1`. Saving as `ztd_predeployment` works. `/workflows/ztd_predeployment` runs with another normal hostname, and `:workflow_finished` has two results.
    - a `-late-` sample fails. `#failed-check-step` says `within_dates`, `#failed-check-error` says "is after to", and there is no save form.

## 6. Real runs
- Model: `:capable` → `anthropic:claude-haiku-5-5`.
- `PORT=4001`, because a server was running on 4000.
- Requirement exactly as in the Goal. Dumps: `/tmp/karakuri-runs/ztd-run{1,2,3}.txt`.

| | Run 1: normal | Run 2: `--generic-only` | Run 3: `ipd-late-olt-fh-01` |
| --- | --- | --- | --- |
| Status | completed | completed | failed (agent ended without submitting) |
| Checks used | 1 of 3 (passed) | 1 of 3 (passed) | 1 of 3 (failed at `within_dates`) |
| LLM calls | 3 | 3 | 2 |
| Input tokens, uncached | 4,391 | 9,485 | 1,572 |
| Cache read / written | 14,348 / 7,174 | 14,365 / 5,951 | 14,348 / 0 |
| Output tokens | 1,713 | 4,234 | 1,984 |
| Time | 16.5 s | 26.2 s | 11.7 s |
| Steps | 6 | 12 | 6 (checked) |
| ZTD before measurement | yes | yes | yes |
| Completion last | yes | yes | yes |

**Run 1:** `work_order` (`iplan_work_order@1`) → `within_dates` (`date_window@1`, refs to both dates) → `port` (`tmf_reader@1`) → `ztd` (`wla_ztd_start@1`, hostname = the input, esn `"ESN-POC-0001"`) → `measure` (`attenuation_composite@1`) → `complete` (`iplan_complete_work_order@1`, `id` ref). The output is `["ref", "complete", "state"]`, which gives `"completed"`.

**Run 2:**
- the same first four steps
- the measurement wired by hand: `callback` (`callback_url@1`) → `measurement_body` (`template@1`, json) → `start_measurement` (`http@1`, `api: "oma"`) → `measurement_id` (`json@1`) → `measurement_done` (`callback@1`, 60000) → `details_path` (`template@1`) → `measurement_result` (`http@1`)
- then `complete`

No host anywhere. Output is again `complete.state`.

**Run 3:** the same 6-step spec as run 1. The check halted at `within_dates` with `2026-12-05T12:33:38.948345Z is after to 2026-12-04T12:33:38.947Z`. The agent did not submit. Its final text explains that the guard worked as intended, that nothing after it ran, and it quotes the spec it would submit. With this step's UI, the page now shows the failing step and why the design can't be saved.

**Order against the requirement:** all runs read the port (`tmf_reader@1`, a pure read) before the ZTD start. The requirement's order of *actions* is kept: date check → ZTD → measurement → completion.

## Findings (TODO.md › ZTD demo)
- **Z1.** In all three runs the output is the completion state, not the measurement, so a run from `/workflows/<name>` shows only "completed". Proposal: a prompt rule to return the data the steps produced when the requirement names no output. Same family as O5 and M2. Not changed (no prompt tuning).
- **Z2.** The prompt rule "Every step's output is used by a later step or is the workflow's output" didn't fit guards and side-effect steps, and the agent rightly ignored it. **Removed afterwards at the user's request:** the rule in `Designer.Agent`'s instructions is now just "Fewest steps that do the job." Recorded under Decided in TODO.md.
- **Z3.** The ESN is a literal in every saved workflow. Before a real WLA it needs a source, probably a device characteristic in the work order read with `tmf_reader@1`.
- **Z4.** `WLA_BASE_URL` isn't read. `"wla"` follows `PORT` like the other mocks. A real environment needs base URLs and credentials from env vars, for all three APIs.
- **Z5.** The stateless mocks only refuse a repeated completion or start for `-done-` / `-ztdfail-` hostnames. The real systems would refuse it every time.

## Docs
- **KARAKURI.md:**
  - demo 3, without Netcracker
  - the side-effect flags of the new tools
  - `"wla"` in the API list
  - a paragraph on the stateless mocks and the failure hostnames
  - M1 as decided (strict gate, explained in the UI)
  - the open question is now Z1
- **TODO.md:**
  - three Decided lines (stateless mocks, M1, no Netcracker)
  - PATCH and `--generic-only` lines updated
  - Next step 8 renamed "WLA ZTD mock, IPlan completion and demo 3" and marked done
  - M1 marked decided
  - new section "ZTD demo" (Z1–Z5)
- **Skills:**
  - `karakuri-executor`: the new tools, `Params.hostname/2`, the three API names, the API reference files, and the stateless mocks with their failure hostnames
  - `karakuri-designer`: `#sample-hint` / `#failed-check`, the M1 rule under "The gate is code", the `"ZTD"` mock scenario, and the mock-API test setup
- **README** and the `mix karakuri.design` moduledoc: the demo 3 command, `PORT`, and what `--generic-only` keeps.

## Files
- **New:**
  - `lib/karakuri/api/wla.ex`, `lib/karakuri_web/controllers/api/wla_controller.ex`
  - `lib/karakuri/executor/tool/{wla_ztd_start,iplan_complete_work_order}.ex`
  - `priv/designer/apis/wla.md`
  - tests: `test/karakuri/api/wla_test.exs`, `test/karakuri_web/controllers/api/wla_controller_test.exs`, `test/karakuri/executor/tool/{wla_ztd_start,iplan_complete_work_order}_test.exs`, `test/karakuri/executor/ztd_demo_workflow_test.exs`
- **Deleted:** `.project/2026-12-05-multi-api-platform-outcome.md`
- **Changed:**
  - config: `config/{config,runtime}.exs`
  - routes and mocks: `router.ex`, `api/work_order.ex`, `api/work_order_controller.ex`
  - executor side: `toolbox.ex`, `tool/{params,iplan_work_order}.ex`
  - designer: `designer/agent/mock_agent.ex`, `designer_live/{new,show}.ex`, `mix/tasks/karakuri.design.ex`, `priv/designer/apis/iplan.md`
  - tests: `api/work_order_test`, `work_order_controller_test`, `compiler_test`, `apis_test`, `tool/http_test`, `designer_live_test`
  - docs: `KARAKURI.md`, `TODO.md`, `README.md`, both skills
