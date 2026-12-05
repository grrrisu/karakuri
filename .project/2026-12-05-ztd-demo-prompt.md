# Prompt: WLA ZTD mock, IPlan completion, and demo 3

- Date: 2026-12-05
- Branch: `design-fano-like` (base: `9a36b3c`)
- Follows: `2026-12-05-multi-api-platform-outcome.md`
- When you write your outcome to `.project/2026-12-05-ztd-demo-outcome.md`, **delete the previous outcome file**. `.project` only keeps the most recent prompt and outcome.

---

You are working in **Karakuri**. Follow `AGENTS.md`, including **no git writes**. Read these first:
- `KARAKURI.md`
- the `karakuri-executor` and `karakuri-designer` skills in `.claude/skills/`
- TODO.md: "Next" step 8, and "Multi-API" M1–M4
- `.project/2026-12-05-multi-api-platform-outcome.md`
- the IPlan pieces: `lib/karakuri/api/work_order.ex`, `KarakuriWeb.Api.WorkOrderController`, `iplan_work_order@1`, `priv/designer/apis/iplan.md`
- `Karakuri.Executor.Apis`, `http@1`, `Tool.Params`

## Goal

**Demo 3** end to end: designed by the agent, saved, and run from the UI.

> The field service enters a hostname. Get the corresponding IPlan work order and check that now is within its requested start and completion date. Start the ZTD predeployment with WLA. Measure the device on the port of the work order. Then set the work order to completed.

**Netcracker is left out.** The ZTD start goes to **WLA**, a sync API, so no Netcracker mock is needed for this demo.

## Facts from the user (2026-12-05)

- **WLA ZTD start.** Sync, no callback.
  - `POST /cip-routes/provisioning/ztd/<hostname>/start`
  - header `Content-Type: application/json`
  - body `{"sourceSystem": "access-pfm", "resourceItems": [{"resourceSerialNumber": "<esn>"}]}`
  - For the PoC the ESN can be any value. In the real system the base URL comes from `WLA_BASE_URL`.
- **IPlan completion.** `PATCH /tmf-api/workOrderManagement/v5/workOrder/{id}` with `{"state": "completed"}`. Only `inProgress` work orders matter.

## Decided here (say so in the outcome; the user may override)

- **The mocks stay stateless,** so dry runs and repeated demos keep working.
  - A PATCH to `completed` answers with the completed work order but changes nothing stored: the next GET for that hostname still returns it `inProgress`.
  - A ZTD start can be repeated for the same hostname.
  - Document this in both moduledocs.
- **M1, a guard failing on the sample:** keep the submit gate strict. A workflow is only saved after a dry run that reached its last step, because the steps after a failed guard are unverified.
  - The New form's sample hint says the sample must pass the workflow's checks, e.g. "a hostname whose work order is due now".
  - On a failed session, `DesignerLive.Show` shows the last attempt's failing step and error prominently (`id="failed-check"`). Then "the date guard failed on your sample" is obvious.
  - No new outcome and no gate change.
- The ESN is a literal in the definition. The WLA API reference says any value works for the PoC and gives `"ESN-POC-0001"` as an example.

## Rules

These are unchanged.
- Definitions are data: literals and whole refs only.
- No hosts in definitions. Use `api` + `path`.
- The executor must not reference the designer, Jido, Phoenix or KarakuriWeb.
- No `String.to_atom` on spec data. Credentials come from config.
- Tests use `assert_receive` / monitors / `:sys.get_state`, never `Process.sleep`.
- Look up Jido and req_llm APIs in `deps/`.

## Tasks

### 1. WLA mock API

- Module `Karakuri.Api.Wla` and controller `KarakuriWeb.Api.WlaController`.
- Route `post "/cip-routes/provisioning/ztd/:hostname/start"` under a new `scope "/wla"`. It uses the same `:api, :api_auth` pipelines, so the configured `base_url` is `http://localhost:4000/wla`.
- Validation, each returning 400 with `{"code": "400", "reason": "Bad Request", "message": …}`:
  - `sourceSystem` must be a non-empty string
  - `resourceItems` must be a non-empty list, and every item needs a non-empty string `resourceSerialNumber`
  - the hostname must match the same pattern as `iplan_work_order@1` uses
- **Failing case for demos:** a hostname containing `-ztdfail-` gets 409, with the message "ZTD predeployment already running for <hostname>".
- Success: 200 with `{"hostname": …, "status": "started", "sourceSystem": …, "resourceSerialNumbers": [...], "startedAt": <now ISO 8601>}`.
- Config: add `"wla" => %{base_url: ".../wla", auth: …}` to `:apis` in `config.exs` and `runtime.exs` (follow `PORT`). `test.exs` gets it too if needed.
- Tests: the controller (success, each validation error, `-ztdfail-`) and the module.

### 2. IPlan PATCH (mock)

- Route `patch "/tmf-api/workOrderManagement/v5/workOrder/:id"` → `WorkOrderController.update`.
- The id has the form `WO-<hostname>`. An unknown form gives 404.
- The body must be `{"state": "completed"}`. Any other state, or a missing one, gives 400 ("only state completed is supported").
- If the hostname contains `-done-`, the work order counts as already completed. A PATCH then gives 409 ("work order is completed, expected inProgress"), and a GET returns no `inProgress` work order for it.
- Success: 200 with the work order (built as in `list/2`) with `state: "completed"`. Nothing is stored.
- Tests for each case.

### 3. Tools

- **`wla_ztd_start@1`** (`Tool.WlaZtdStart`):
  - input `hostname` (string, required), `esn` (string, required)
  - output `%{status: string, started_at: string}`
  - calls `api: "wla"` through `http@1`
  - `deterministic?: false`, `side_effects?: true`
  - errors through `Tool.Params`
- **`iplan_complete_work_order@1`** (`Tool.IplanCompleteWorkOrder`):
  - input `id` (string, required): the `id` output of `iplan_work_order@1`
  - output `%{id, state}`
  - PATCH through `http@1` with `api: "iplan"`
  - `deterministic?: false`, `side_effects?: true`
- The catalog entries have examples using refs from earlier steps.
- Add both to the domain tools that `--generic-only` hides, if that list is used again. `attenuation_composite@1` stays the only hidden one, per the last outcome, unless you find a reason; explain your choice.
- **API references** (no hosts, no credentials):
  - `priv/designer/apis/wla.md`: the endpoint, the body, the literal ESN advice, the 409 case, and that `wla_ztd_start@1` does the same in one step.
  - Extend `iplan.md` with the completion PATCH and `iplan_complete_work_order@1`.
- **Generic path:** check that the agent could do both calls with `http@1` alone:
  - the path built by `template@1` with `encoding: "url"`
  - the body as a literal map; `http@1` `body` is `:any`
  - the method `"PATCH"`, which `http@1` must allow (it does, check it)

  Add an executor test for each generic call.

### 4. Demo 3 workflow test (executor only, no designer)

`test/karakuri/executor/ztd_demo_workflow_test.exs` compiles and runs:
- `work_order` (`iplan_work_order@1`)
- `within_dates` (`date_window@1`)
- `ztd` (`wla_ztd_start@1`, esn literal)
- `port` (`tmf_reader@1`)
- `measure` (`attenuation_composite@1`)
- `complete` (`iplan_complete_work_order@1`)

The output is `["ref", "measure", "results"]`.

Cases:
- a normal hostname completes
- `-late-` halts at `within_dates`, and `ztd` never runs
- `-ztdfail-` halts at `ztd` with `{:tool_result, _}`, and the measurement never runs
- `-done-` halts at `work_order` (no `inProgress` work order)

### 5. Designer: M1 UI, mock scenario, LiveView

- **M1 UI** (from "Decided here"): add `#failed-check` on the failed state, and the New form hint. Test both.
- **Mock agent:** a new scenario chosen by `"ZTD"` in the requirement. It checks and submits the demo 3 spec from task 4.
- **LiveView test:**
  - the design completes
  - the review shows `#side-effects-note` listing `wla_ztd_start@1`, `attenuation_composite@1` and `iplan_complete_work_order@1`
  - save works
  - running the saved workflow from `/workflows/<name>` with another normal hostname finishes
- **Mock scenario with a `-late-` sample:** the session fails, and `#failed-check` names `within_dates`.

### 6. Real runs (if `ANTHROPIC_API_KEY` is set)

Requirement exactly as in the Goal. Run with `mix karakuri.design` (it serves the endpoint itself):
1. sample `ipd-mus999-olt-fh-01`, normal
2. the same sample with `--generic-only`
3. sample `ipd-late-olt-fh-01`, normal, to confirm the M1 behaviour and the agent's final text

Report for each: status, checks used, LLM calls, input tokens with cache read/write, time, the steps it built, and whether every step order matches the requirement. In particular, is "set to completed" last, and does ZTD come before the measurement? Don't tune the prompt beyond factual errors. Write proposals down.

## Done when

- `mix precommit` passes and the whole suite is green.
- The boundary grep finds nothing.
- `grep -rn "Process.sleep\|dbg\|String.to_atom" lib test` finds nothing.
- `grep -rn "localhost" lib priv` finds nothing except the built JS bundle.
- **KARAKURI.md:**
  - Demo step 3 is this demo.
  - Describe the stateless mocks.
  - Mark M1 decided (strict gate, with the UI explaining it).
  - Say Netcracker isn't needed for demo 3.
- **TODO.md:**
  - Step 8 is done. Rename its heading, since it isn't about Netcracker.
  - Mark M1 decided.
  - Anything new goes under "ZTD demo".
- **Skills:** add the new tools and API references to `karakuri-executor` / `karakuri-designer` where those list them.
