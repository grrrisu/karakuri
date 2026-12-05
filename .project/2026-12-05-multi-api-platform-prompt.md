# Prompt: platform for several APIs (named APIs, compact reports, date window, compiler fixes, prompt caching)

- Date: 2026-12-05
- Branch: `design-fano-like` (base: `e02919d`)
- Follows: `2026-12-04-oma-designer-outcome.md`
- When you write your outcome to `.project/2026-12-05-multi-api-platform-outcome.md`, **delete the previous outcome file**. `.project` only keeps the most recent prompt and outcome.

---

You are working in **Karakuri**. Follow `AGENTS.md`, including **no git writes**. Read these first:
- `KARAKURI.md`, `.claude/skills/karakuri-executor/SKILL.md`, TODO.md (section "OMA designer", O1–O7)
- `.project/2026-12-04-oma-designer-outcome.md`
- the IPlan work: `lib/karakuri/api/work_order.ex`, `priv/api/work_order.json`, `lib/karakuri/executor/tool/{iplan_work_order,tmf_reader}.ex`
- `lib/karakuri/designer/{report,prompt}.ex`, `lib/karakuri/compiler.ex`, `lib/karakuri/toolbox.ex`, `lib/karakuri/executor/tool/http.ex`

## Why

A third API (Netcracker) comes next. The target requirement is:

> The field service enters a hostname. Get the corresponding IPlan work order and check that now is within its requested start and completion date. Start the ZTD predeployment with WLA. Measure the device on the port of the work order. Set the work order to completed.

This step builds what several APIs need. Netcracker, the PATCH and the full demo are the next step.

**Decided (2026-12-05):**
- Only `inProgress` work orders are of interest.
- The date check passes when **now** is between `requestedStartDate` and `requestedCompletionDate`, **both limits included**.
- The work order update is a PATCH to `state: "completed"`. That comes in the next step.

## Rules

These are unchanged.
- Definitions are data: literals or whole refs, no expressions, no branching. A condition is a **guard tool** that returns `{:error, _}` when it doesn't hold, so the run halts.
- The executor must not reference the designer, Jido, Phoenix or KarakuriWeb.
- Never `String.to_atom` on spec data.
- Credentials and hosts come from config, **never from a definition**.
- Tests use `assert_receive` / monitors / `:sys.get_state`, never `Process.sleep`.
- Look up any Jido / jido_ai / req_llm API in `deps/`, and name the file and function in the outcome.

## Tasks

### 1. Named APIs in one config (O1)

Replace `config :karakuri, :attenuation`, `config :karakuri, :iplan` and `Tool.Http`'s `credentials` with one map:

```elixir
config :karakuri, :apis, %{
  "oma"   => %{base_url: "http://localhost:4000/api", auth: {:basic, "karakuri:karakuri"}},
  "iplan" => %{base_url: "http://localhost:4000/api", auth: {:basic, "karakuri:karakuri"}}
}
config :karakuri, :callbacks, base_url: "http://localhost:4000/callbacks"
```

- `runtime.exs` keeps following `PORT` for both, outside test.
- Keep the attenuation tools' timeout where it fits.
- `Tool.Http` (`http@1`):
  - New params `api` (string, the name in `:apis`) and `path` (string, starting with `/`, may contain a query string).
  - Exactly one of `url` and `api`+`path` must be given, else `{:error, "give either url, or api and path"}`.
  - With `api`, the base URL and auth come from config, and an unknown api is an error that lists the configured names.
  - The `auth` param is removed. Auth always comes from the api entry. A plain `url` gets no auth.
- New tool **`callback_url@1`** (`Tool.CallbackUrl`), with no input and output `%{key: uuid, url: "<callbacks base_url>/<key>"}`.
  - It replaces the `uuid@1` + `template@1` pair for callbacks, so no definition ever contains our own host.
  - `deterministic?: false`, `side_effects?: false`.
  - Keep `uuid@1`.
- Domain tools (`attenuation_*`, `iplan_work_order@1`, `Tool.Composite` users) read their api from `:apis` by name.
- Update `Workflow.example_oma_attenuation/0`, the composite definition, the catalog examples and `priv/designer/apis/oma_attenuation.md`:
  - The API reference shows **api names and paths only, no hosts**, e.g. "`http@1` with `api: "oma"`, `path: "/optical_level_measurements"`".
  - Callbacks use `callback_url@1`.
  - `Prompt.apis/0` still never prints credentials.
- **Compiler guard:** an `http@1` literal `url` whose host matches a configured api's or the callbacks' base URL is a compile error: `step "x": use api: "oma" and path instead of a url to a configured API`. Hosts are read from config at compile time of the spec, not of the code.
- Tests:
  - `http@1` with `api` (with `Req.Test`), unknown api, both or neither given
  - `callback_url@1`
  - the compiler guard
  - `Prompt.apis/0` contains no `localhost` and no credential
  - the existing OMA and work-order workflow tests pass on the new config

### 2. IPlan: only `inProgress`, and the dates

`iplan_work_order@1`:
- The filter becomes `&& $.state == "inProgress"` (instead of `!= "cancelled"`).
- New output fields `requested_start_date` and `requested_completion_date` (strings, ISO 8601, straight from the work order), next to `id` and `state`.
- Update its catalog entry, and add an IPlan API reference file `priv/designer/apis/iplan.md`: what the tool returns, the dates, and that `tmf_reader@1` reads `"port"`. No raw TMF schema.

**Mock** (`Karakuri.Api.WorkOrder`). The example's dates are fixed in July 2026, so a date check would always fail. Make them **relative to now** when the work order is built:
- `requestedStartDate` = now minus 1 hour
- `requestedCompletionDate` = now plus 4 hours
- **unless** the hostname contains `-early-` (start is tomorrow) or `-late-` (completion was yesterday). That gives demos and tests a failing case.
- `orderDate` stays as is. Document this in the moduledoc and test it.

### 3. Guard tool `date_window@1`

`Tool.DateWindow`:
- Input `from` (string), `to` (string), and an optional `at` (string, default: now in UTC).
- All three are ISO 8601 datetimes **with an offset** (`DateTime.from_iso8601/1`).
- It passes when `from <= at <= to`, both inclusive, and returns `%{ok: true, at: <at as ISO 8601>}`.
- Otherwise it returns `{:error, "<at> is before from <from>"}` or `{:error, "<at> is after to <to>"}`.
- An unparsable value is `{:error, "<param> is not an ISO 8601 datetime with offset: <value>"}`.
- Catalog: `deterministic?: false` (reads the clock), `side_effects?: false`. The description says it is a guard: "fails the run when `at` is outside the window, so later steps don't run".
- Tests: inside, on both limits, before, after, a given `at`, and unparsable input.

A workflow test: hostname → `iplan_work_order@1` → `date_window@1` (`from`/`to` refs to the two date fields) → `tmf_reader@1` → `attenuation_composite@1`.
- It completes for a normal hostname.
- With a `-late-` hostname it halts at the date step with `{:tool_result, _}`, and the measurement step never runs.

### 4. Compact check reports for large outputs

`Designer.Report` today only shortens strings, so `iplan_work_order@1`'s 15 KB `work_order` map would reach the agent whole in every check result.
- When a step output **field** (or the workflow output) encodes to more than **1 500 bytes of JSON**, replace it in the report with a summary string:
  - for a map: `"<object, 15562 bytes, keys: id, href, state, …, workOrderItem; read values with a tool>"`
  - for a list: `"<array of N items, M bytes>"`
  - for a string: keep the existing 500-character cut
- Only the report changes. The stored `%Execution{}` and the UI keep full values.
- Tests in `report_test.exs`: a big map, a big list, a small map left unchanged, and nested small values left unchanged.

### 5. Compiler and prompt fixes from the last real runs (O2, O3, O4, O6)

- **O2, ref types:** when a param is given a ref, compare the referenced output field's catalog type with the param's type.
  - Compatible: equal types; either side `:any`; `:integer` into `:number`.
  - Otherwise: `step "x": param "port" expects a string, but step "y" field "values" is a list`.
  - `{:args, _}` refs are `:string` (the input is a string), so `["args", "x"]` into a `:map` param is an error.
  - One test per case.
- **O3:** the attenuation and IPlan tools name the param and the received type when an input is wrong, e.g. `port must be a string, got a list`.
- **O4:** add to the agent prompt: *"The workflow has exactly one input. If the sample is JSON, it arrives as one string; read its fields with json@1."*
- **O6:** `Designer.run/2` compiles against the **agent-visible** catalog (`Prompt.catalog/0`), so hidden tools are neither usable by the agent nor listed in its "unknown tool" messages. Hand-built workflows (the Server, examples) still compile against the full catalog. Test both.

### 6. Prompt caching

With three API references, the system prompt is large and is resent every turn.
- Turn on Anthropic prompt caching for the system prompt through req_llm. Look up the option (e.g. `anthropic_prompt_cache` in `deps/req_llm`'s Anthropic provider) and how it reaches the request through `use Jido.AI.Agent`'s `llm_opts` / `provider_options`.
- It must survive `RequestTransformer`, which replaces the system message and drops `previous_response_id`.
- Add the cache read/write token counts to `mix karakuri.design`'s report if `usage` carries them.
- Test: the transformer keeps the cache option.

### 7. Real run (if `ANTHROPIC_API_KEY` is set)

```
mix karakuri.design "The field service enters a hostname. Get the corresponding IPlan work order and check that now is within its requested start and completion date. Measure the device on the port of the work order." --sample "ipd-mus999-olt-fh-01"
```

Run it once normally and once with `--generic-only`, plus once normally with the hostname `ipd-late-olt-fh-01`. For that last one, report whether the agent submits a workflow whose dry run fails at the date step, or reports it impossible. Either is acceptable; record which.

Report for each run: checks used, LLM calls, input tokens with cache reads/writes, the output, and whether it used `date_window@1`, `tmf_reader@1` and `callback_url@1`. Don't tune the prompt beyond factual errors.

## Done when

- `mix precommit` passes and the whole suite is green.
- The boundary grep finds nothing.
- `grep -rn "Process.sleep\|dbg\|String.to_atom" lib test` finds nothing.
- `grep -rn "localhost" lib priv` finds nothing outside config defaults.
- KARAKURI.md: named APIs, `callback_url@1`, guard tools (with `date_window@1` as the example), compact reports.
- TODO.md: O1–O4 and O6 done. Add a "Next" entry for step 8, with these notes (verbatim facts from the user, 2026-12-05):
  - **WLA mock (ZTD predeployment):** WLA is its own API (`api: "wla"` in `:apis`, base URL from `WLA_BASE_URL` in the real system). Sync call, no callback:
    `POST /cip-routes/provisioning/ztd/<hostname>/start` with JSON body `{"sourceSystem": "access-pfm", "resourceItems": [{"resourceSerialNumber": "<esn>"}]}` and `Content-Type: application/json`. For the PoC the ESN can be any value.
  - **IPlan `PATCH /workOrder/{id}`** with `{"state": "completed"}`; only `inProgress` work orders matter.
  - **Demo 3:** hostname → IPlan work order → `date_window@1` → WLA ZTD start → measure the work order's port → PATCH completed.
  Anything new goes under "Multi-API".
