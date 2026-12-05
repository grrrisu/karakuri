# Outcome: platform for several APIs (named APIs, compact reports, date window, compiler fixes, prompt caching)

- Date: 2026-12-05
- Branch: `design-fano-like` (base: `e02919d`)
- Prompt: `.project/2026-12-05-multi-api-platform-prompt.md`
- Commit: none, the changes are uncommitted. As asked, the previous outcome file is deleted.

## Result

Everything in the prompt is done. The three real runs of the IPlan requirement all designed the right workflow on the first check. Two completed. The third (`-late-` hostname) found a gap in the design loop: a guard that fails on the sample can't be submitted (M1, below).

Checks:
- `mix precommit` passes, and the **whole suite is green: 280 tests** (248 before).
- The boundary grep (`Phoenix|KarakuriWeb|Jido|Designer` in `executor.ex`, `executor/` except `server.ex`, `compiler.ex`, `toolbox.ex`) finds nothing.
- `grep -rn "Process.sleep\|dbg\|String.to_atom" lib test` finds nothing.
- `grep -rn "localhost" lib priv` finds only `priv/static/assets/js/app.js`, the built JS bundle (git-ignored, not ours). The only defaults are in `config/`.

## 1. Named APIs (O1)
- **Config.** `config :karakuri, :apis` maps `"oma"` and `"iplan"` to `%{base_url, auth}`. `config :karakuri, :callbacks` has `base_url`. The attenuation timeout stays in `config :karakuri, :attenuation, timeout:`. `Tool.Http`'s `credentials`, `:attenuation`'s URLs and `:iplan` are gone.
- **`runtime.exs`** still follows `PORT` outside test. A map isn't deep-merged, so it restates both entries (mock auth in one variable).
- **`Karakuri.Executor.Apis`** (new) is the only module that reads this config:
  - `fetch/1`: an unknown name gives `unknown api "x" (configured: iplan, oma)`
  - `names/0`, `callback_url/1`
  - `owner/1`: which configured APIs, or the callbacks, a URL points at, by host and port
- **`http@1`:**
  - new params `api` and `path`, and `auth` is removed
  - exactly one of `url` or `api` + `path`, else `give either url, or api and path`
  - `path` must start with `/`
  - a plain `url` gets no auth
- **`callback_url@1`** (`Tool.CallbackUrl`): no input, output `%{key, url}`, `deterministic?: false`, `side_effects?: false`. `uuid@1` stays; its description now points to `callback_url@1` for callbacks.
- **Domain tools call their API by name:**
  - `attenuation_elixir@1` and the composite definition use `api: "oma"`, a path, and `Apis.callback_url/1`
  - the composite's `details_url` step is now `details_path`
  - `iplan_work_order@1` uses `api: "iplan"`
- **Updated:**
  - `Workflow.example_oma_attenuation/0`: `callback_url@1` replaces `uuid@1` + `template@1`, and `details_path` replaces the details URL
  - the catalog examples (`http@1` with `api` and `path`, `template@1` building a path)
  - the `callback@1` description, which no longer contains a host
  - `priv/designer/apis/oma_attenuation.md`: API name and paths only
- **`Prompt.apis/0`** reads every `priv/designer/apis/*.md` in name order. There are no placeholders left.
- **Compiler guard.** An `http@1` literal `url` whose host and port match a configured API is refused with `step "x": use api: "iplan" or "oma" and path instead of a url to a configured API`. Hosts are read from config when the spec is compiled.
  - **Deviation:** in the default config both APIs share `localhost:4000`. "The first API with this host" would tell the agent to use `iplan` for an OMA URL, so the message names every API on that host.
  - A URL to the callbacks' host only gives `use callback_url@1 instead of a url to this server's callbacks`.
- **Tests:**
  - `http_test`: api + path with `Req.Test` (URL, auth header, body), a plain url without auth, unknown api, the both/neither/partial cases, a path without `/`
  - `callback_url_test`
  - compiler › "urls to configured APIs"
  - `apis_test`: `owner/1`, and the callbacks guard with changed config, `async: false`
  - `prompt_test`: `apis/0` names every configured API and has no `localhost`, no `http://` and no base URL; the whole system prompt has no credential value
  - the OMA and work-order workflow tests pass on the new config

## 2. IPlan: only inProgress, and the dates
- `iplan_work_order@1` filters `&& $.state == "inProgress"`.
- It outputs `requested_start_date` and `requested_completion_date`, straight from the work order. The catalog entry is updated.
- **`priv/designer/apis/iplan.md`** (new) covers:
  - what the tool returns, and that `work_order` is large: pass it to `tmf_reader@1`, don't read it with `json@1`
  - the dates and `date_window@1`
  - `tmf_reader@1` with `"port"`
  - no TMF schema
- **Mock:** `WorkOrder.work_order/2` and `list/2` take `now` (default `DateTime.utc_now/0`).
  - Normally: start = now − 1 h, completion = now + 4 h, at millisecond precision.
  - `-early-`: start = now + 1 day, completion 5 h later.
  - `-late-`: completion = now − 1 day, start 5 h earlier.
  - `orderDate` is unchanged. The moduledoc says all of this, and `work_order_test` tests it with a fixed `now`.

## 3. `date_window@1`
- `Tool.DateWindow`, as specified. It uses `DateTime.from_iso8601/1`, so an offset is required.
- In the error messages, `<at>` is rendered as ISO 8601 in UTC, and `from`/`to` are shown as given.
- Catalog: `deterministic?: false`, `side_effects?: false`, described as a guard.
- Tests:
  - inside, both limits, before, after
  - another offset (compares moments)
  - a given `at`, and the default of now
  - unparsable values, missing values, non-strings
- `work_order_attenuation_workflow_test` runs hostname → `iplan_work_order@1` → `date_window@1` → `tmf_reader@1` → `attenuation_composite@1`. It completes for a normal hostname. For `ipd-late-olt-fh-01` it halts at `within_dates` with `{:tool_result, "… is after to …"}`, and the steps are only `work_order` and `within_dates`.

## 4. Compact reports
- In `Designer.Report`, every step output field, and the workflow output, that encodes to more than 1500 bytes of JSON becomes:
  - a map: `"<object, N bytes, keys: …; read values with a tool>"`. **Deviation:** it lists all keys, sorted, rather than eliding with "…". With 14 keys it's short, and the keys are what the agent needs for a path.
  - a list: `"<array of N items, M bytes>"`
  - a string: the 500-character cut as before
- Smaller values keep the old recursive truncation.
- Tests: a big map (the mock work order), a big list, small nested values unchanged, and the execution keeping the full value.

## 5. Compiler and prompt fixes
- **O2, ref types.** After a ref resolves, the referenced field's catalog type is compared with the param's. Compatible means equal, either side `:any`, or `:integer` into `:number`. `["args", _]` counts as `:string`.
  - Message: `step "sink": param "string" expects a string, but step "src" field "list" is an array`. **Deviation:** it says "an array" / "an object", like every other compiler message the model reads, not "a list".
  - Tests, one per case: equal types, `any` param, `any` field, integer → number (and not the other way), the mismatch message, `args` into string (ok) and into map (error).
- **O3.** `Tool.Params` (new) is shared by the attenuation tools, `iplan_work_order@1` and `tmf_reader@1`. Messages: `port must be a string, got a list`, `port is required`, `device must not be empty`, `work_order must be an object, got a list`. Tests are in each tool's test.
- **O4.** The rule "Exactly one input." became: *"The workflow has exactly one input. If the sample is JSON, it arrives as one string; read its fields with json@1."* `prompt_test` checks it.
- **O6.** `Designer.run/2` compiles with `catalog: Prompt.catalog()`.
  - `run_test`: `attenuation_elixir@1` is unknown to a dry run and not listed in its message, and `Compiler.compile/1` still accepts it.
  - The existing "invalid spec" test now expects the agent catalog's keys.
- **`--generic-only`.** I made it hide all three domain tools in `e02919d`. It now hides `attenuation_composite@1` only again. The IPlan tools are the only documented way to the IPlan API (`iplan.md` has no raw endpoint, as asked), and run 2 should show whether the agent wires the measurement with `callback_url@1`.
- The system prompt's API header is now "APIs" (was "call them with http@1").

## 6. Prompt caching
- **req_llm 1.28.0:**
  - `deps/req_llm/lib/req_llm/providers/anthropic.ex` declares the provider option `anthropic_prompt_cache` (schema, about line 84). `has_prompt_caching?/1` reads it (about line 985).
  - `maybe_apply_prompt_caching/2` (about line 1035) puts `cache_control` on the last tool, the system prompt and optionally a message (`anthropic_cache_messages`). It is called from `build_request_body/3` (about line 546), and `prompt-caching` is added to the beta header.
  - `deps/req_llm/lib/req_llm/provider/options.ex`, `process!/4` (about lines 367–425), merges `provider_options` into the top-level options, which is where `get_option/3` looks.
- **jido_ai 2.4.0:**
  - `deps/jido_ai/lib/jido_ai/agent.ex`, `__using__/1`, reads `:llm_opts` with `expand_and_eval_literal_option/2` (about line 355). **A module attribute is a compile error there** ("Module attributes … are not supported"), so the option is inline in `use Jido.AI.Agent`: `llm_opts: [provider_options: [anthropic_prompt_cache: true]]`.
  - `reasoning/react/config.ex`, `llm_opts/1`, puts it into every turn.
  - `runner.ex`, `build_turn_request/3` → `apply_request_overrides/3` → `Config.merge_llm_opts/4`, merges transformer overrides shallowly.
  - `DropPreviousResponseId` rebuilds `provider_options` from the request's own list minus `previous_response_id`, so the cache flag survives. Without `previous_response_id` it returns no `llm_opts` at all. No change was needed.
- **Test** (`prompt_test`): `Agent.strategy_opts()[:llm_opts]` has the flag; the transformer keeps it while dropping `previous_response_id`, and leaves `llm_opts` alone otherwise.
- **Usage.** `deps/jido_ai/lib/jido_ai/usage.ex`, `merge/2`, sums every `*_tokens` key across calls. req_llm names them `cache_read_tokens` and `cache_creation_tokens` (`usage.ex`). The mix task's `llm:` line now ends with `cache: <read> read / <written> written`. Anthropic's `input_tokens` counts only the uncached part.

## 7. Real runs
- Model: `:capable` → `anthropic:claude-haiku-5-5`.
- `PORT=4001`, because a server was already on 4000. The APIs and callbacks followed the port.
- Requirement as given; dumps in `/tmp/karakuri-runs/run{1,2,3}.txt`.

| | Run 1: normal | Run 2: `--generic-only` | Run 3: normal, `ipd-late-olt-fh-01` |
| --- | --- | --- | --- |
| Status | completed | completed | **failed** (agent ended without submitting) |
| Checks used | 1 of 3 (passed) | 1 of 3 (passed) | 1 of 3 (failed at `within_dates`, as it should) |
| LLM calls | 3 | 3 | 2 |
| Input tokens, uncached | 4,282 | 6,332 | 1,446 |
| Cache read / written | 11,986 / 5,993 | 12,003 / 4,770 | 6,814 / 5,172 |
| Output tokens | 1,472 | 2,350 | 1,607 |
| Time | 16.1 s | 18.1 s | 10.6 s |
| `date_window@1` | yes | yes | yes |
| `tmf_reader@1` | yes | yes | yes (in the checked spec) |
| `callback_url@1` | no, it used `attenuation_composite@1` | yes | no, it used `attenuation_composite@1` |

**Run 1:** `work_order` (`iplan_work_order@1`) → `within_dates` (`date_window@1`, from/to refs to both date fields) → `port` (`tmf_reader@1`, `"port"`) → `measure` (`attenuation_composite@1`, device = the input, port = `port.value`). Output: `["ref", "measure", "results"]`, both site ends' result objects, port `1.1.1`.

**Run 2:** 10 steps.
- the same three IPlan steps
- `callback` (`callback_url@1`)
- `request_body` (`template@1`, `encoding: "json"`, `c` = `callback.url`)
- `start_measurement` (`http@1`, `api: "oma"`, `path: "/optical_level_measurements"`, POST)
- `measurement_id` (`json@1`)
- `measurement_done` (`callback@1`, key = `callback.key`, 60000)
- `details_path` (`template@1`, `"/optical_level_measurements/{a}"`)
- `results` (`http@1`, `api: "oma"`, path ref)

No host anywhere in the spec. The output was `["ref", "results", "body"]`: the raw details body as a JSON string (M2).

**Run 3:** the agent checked the same 4-step spec as run 1. It halted at `within_dates` with `tool_result: 2026-12-05T11:28:38.251427Z is after to 2026-12-04T11:28:38.246Z`. **It neither submitted a workflow nor reported it impossible.** Submitting requires a passing check, and the requirement is possible, so it explained in text that the guard worked as designed and the workflow "will only complete when the current time is inside the work order's window", then ended. The session is `failed`. This is a third outcome, recorded as M1.

**Cost compared with the last runs:** on 2026-12-04, about 30k input tokens for 4–5 calls. Now most of the prompt is read from cache. The system prompt is about 14.3 KB.

## Findings (TODO.md › Multi-API)
- **M1. A guard that fails on the sample ends the session as failed.** The submit gate needs a passing dry run. Options:
  - a catalog flag `guard?: true`, so that a dry run halting at a guard counts as passing and is shown as such on review
  - a second sample that passes the guard

  Decide before demo 3, whose samples will trip guards.
- **M2.** The generic-only run returned the raw details body. Same family as O5.
- **M3.** The url guard covers `http@1` literals only. A `template@1` that builds a full URL and passes it in as a ref isn't caught. Not seen in the runs.
- **M4.** API references name APIs as written (`api: "oma"`). Renaming a config key needs the reference edited too; `prompt_test` catches a missing name.

## Docs
- **KARAKURI.md:**
  - named APIs (with the compiler guard)
  - `callback_url@1`
  - guard tools, with `date_window@1` as the example
  - compact reports
  - the flags table with the new tools
  - prompt caching
  - O6 and `--generic-only` under "Which tools the agent sees"
  - ref types under Compiler
  - the open question is now M1 (O1 is done)
  - demo 2's generic chain
- **TODO.md:**
  - nine "Decided" lines for 2026-12-05
  - O1–O4 and O6 removed as done; O5 notes it was seen again
  - "Next" is step 8, with the WLA, PATCH and demo 3 facts verbatim
  - new section "Multi-API" (M1–M4)
  - prompt caching removed from Later
- **Skills:**
  - `karakuri-executor`: the tool list, `Apis`, callback keys from `callback_url@1`, no hosts in definitions, guard tools
  - `karakuri-designer`: Report summaries, `Prompt.apis/0` without placeholders, run/2 on the agent catalog, `--generic-only`, prompt tests
- **README:** `--generic-only` description.

## Files
- **New:**
  - `lib/karakuri/executor/apis.ex`
  - `lib/karakuri/executor/tool/{callback_url,date_window,params}.ex`
  - `priv/designer/apis/iplan.md`
  - tests: `test/karakuri/executor/apis_test.exs`, `test/karakuri/executor/tool/{callback_url,date_window}_test.exs`
- **Deleted:** `.project/2026-12-04-oma-designer-outcome.md`
- **Changed:**
  - config: `config/{config,runtime,test}.exs`
  - executor side: `compiler.ex`, `toolbox.ex`, `executor/workflow.ex`, `executor/tool/{http,uuid,attenuation_composite,attenuation_elixir,iplan_work_order,tmf_reader}.ex`
  - mock: `api/work_order.ex`
  - designer: `designer.ex`, `designer/{prompt,report}.ex`, `designer/agent/agent.ex`, `mix/tasks/karakuri.design.ex`, `priv/designer/apis/oma_attenuation.md`
  - tests: `compiler_test`, `designer/{prompt,report,run}_test`, `api/work_order_test`, `oma_attenuation_workflow_test`, `work_order_attenuation_workflow_test`, `tool/{http,attenuation,iplan_work_order,tmf_reader}_test`
  - docs: `KARAKURI.md`, `TODO.md`, `README.md`, both skills
