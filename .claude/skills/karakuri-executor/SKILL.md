---
name: karakuri-executor
description: How Karakuri's execution engine works and the rules for changing it. Use when adding or modifying a tool, touching the interpreter or input resolution, changing execution notifications or the store, or writing executor tests. Also use before adding dependencies to the executor, or when something tempts you to put branching, loops or expressions into a workflow definition.
---

# Karakuri executor

The executor runs workflow definitions. Definitions are **data**; the executor is a fixed interpreter that walks them. An AI agent (the designer) produces definitions, but executing one never involves the designer — that independence is the point of the project. Concept: `KARAKURI.md`. Known bugs and next steps: `TODO.md`.

Independence from the designer is not the same as "no external calls." A tool may call a service — even a model — for a value: one request, one response. What the executor must never contain is an *agent*: anything that decides what happens next. The sequence of steps comes from the definition and nowhere else.

## Layout

| Module | Role |
| --- | --- |
| `Karakuri.Executor` | The interpreter. Takes a workflow and args, returns an `%Execution{}`. |
| `Karakuri.Executor.Workflow` | Definition structs — `%Workflow{}`, `%Workflow.Step{}` — plus the seeded `example_extract_number/0`. |
| `Karakuri.Executor.Execution` | Run record — `%Execution{}`, `%Execution.Step{}`. |
| `Karakuri.Executor.Tool` | Behaviour every tool implements: `execute/1` and `definition/0`, the tool's catalog entry. |
| `Karakuri.Executor.Tool.*` | The tools: `Regex`, `Http`, `Json`, `Template`, `Callback`, `CallbackUrl`, `Uuid`, the guard `DateWindow`, and the domain tools `AttenuationComposite` / `AttenuationElixir`, `IplanWorkOrder`, `IplanCompleteWorkOrder`, `TmfReader`, `WlaZtdStart` (`Composite` runs a definition as a tool body; `Params` checks inputs with messages like `port must be a string, got a list`, and `Params.hostname/2` the hostnames that go into paths and filters). |
| `Karakuri.Executor.Apis` | The named APIs (`config :karakuri, :apis`: base URL + auth; `"oma"`, `"iplan"`, `"wla"`) and the callbacks' base URL. `http@1` with `api` + `path`, the domain tools and the compiler's url guard read config only through it. |
| `Karakuri.Executor.Callbacks` | Inbox for inbound `/callbacks/<key>` requests; `callback@1` waits on it. Monitors waiters and drops dead ones. |
| `Karakuri.Toolbox` | The catalog: `@tools`, the ordered list of tool modules (the order the agent's prompt lists them in), and `catalog/0`, each module's `definition/0` plus `:module` — key, description, params, output fields, example, `deterministic?`, `side_effects?`, optional `designer?: false`. Built once into `:persistent_term` (no definition reads config). `entry_for_module/1` maps a compiled step back to its entry. |
| `Karakuri.Compiler` | Spec JSON (string or decoded map) → `%Workflow{}`. Executor side: anything that loads a spec uses it, not only the designer. Validates in phases (shape, tools, params, refs, output) and returns `{:error, [String.t()]}` with every error of the failing phase, written for the model. |
| `Karakuri.Designer` | Design-time context, not part of the executor. `run/2` compiles a spec and dry-runs it on the sample; its agent-facing functions are exposed to the Jido agent as tools. It never runs a stored workflow; `save_workflow` hands an accepted one to `WorkflowStore.add/2`. Its internals: skill `karakuri-designer`. |
| `Karakuri.Executor.WorkflowStore` | Stored workflows only: `list_names/1`, `get/2`, `put/2` (seeds), `add/2` (only under a free name, `{:error, :already_exists}` otherwise, never overwrites), `reset/1`. Seeds the examples on start. In memory: persistence is out of scope for the PoC. No runs, no PubSub. |
| `Karakuri.Executor.Runner` | Runs and their records: `start/3` (`:ok \| {:error, :busy \| :not_found}`, looks the workflow up in the store), `last_execution/2`, `executions/2`. Owns the run lock, the task supervision and the `"execution_event"` broadcasts — **the only executor module that uses PubSub**. No reset. |

Both take the server as an optional first argument and `name: nil` for per-test processes (`Runner` also `store:`). Neither knows about the designer — design sessions live in `Karakuri.Designer.Registry`.
| `KarakuriWeb.WorkflowLive.*` | Index and Show (run a stored workflow), plus shared components (`workflow_steps`, `output_fields`). `KarakuriWeb.DesignerLive.*` is the designer's UI and reuses `workflow_steps` to show a dry run. |

Definition vs record: `%Workflow.Step{}` says what *should* happen, `%Execution.Step{}` records what *did*. They share `name`, and that is how the UI zips them together.

## How a run works

1. `Runner.start/3` (a call: `:ok | {:error, :busy | :not_found}`) gets the workflow from `WorkflowStore` and starts `Executor.execute/3` under `Karakuri.Executor.TaskSupervisor` with `async_nolink`, passing the runner's pid. One run at a time.
2. `Executor.execute/3` folds over `workflow.steps` with `Enum.reduce_while`, halting on the first failure.
3. Per step: notify `:step_started`, resolve the input, call the tool, notify `:step_finished`. The announcement comes first, so a step whose input doesn't resolve still finishes a step that was started.
4. After the fold: notify `:workflow_finished` with `%{status: :completed | :failed, output: output}` (`output` is `nil` when the output's ref didn't resolve).
5. The executor `send`s `{:notify, event, workflow_name, payload}` to that pid and does nothing else with it.
6. `Runner` updates its record — including the final status on `:workflow_finished` — and *then* broadcasts on the `"execution_event"` PubSub topic.
7. The task's return value is the authoritative `%Execution{}`; `Runner` stores it when the result arrives and releases the lock. A crashed task produces a `:workflow_failed` broadcast from `Runner`. A run keeps going if its workflow leaves the store; its execution is stored under the workflow's name.

## Input resolution

A step's `input` map holds literals or refs:

- `{:args, name}` — the run's arguments
- `{:ref, "step_name", :field}` — an earlier step's output field
- anything else — a literal, passed through

`extract_input/3` resolves these against the already-executed steps, with `Enum.reduce_while` and no `raise`/`rescue`: `{:ok, input}` or `{:error, {:input_error, %{ref: ref, problem: :missing_arg | :unknown_step | :missing_field}}}`. Refs can only point backwards, because only completed steps are in scope.

The workflow's `output` is one ref, or named refs `[{name, ref}]` (names are strings, from the spec's `"output"` object, in its order). A run's output is the ref's value, or a map from name to value; a failed run keeps the names whose ref resolved, and `nil` if none did. The compiler keeps the order by decoding the output with `Jason.OrderedObject`; a spec given as a decoded map gets sorted names.

In spec JSON the same refs are lists, and `Karakuri.Compiler` turns them into the tuples above:

| JSON | Executor |
| --- | --- |
| `["args", "text"]` | `{:args, "text"}` |
| `["ref", "find_total", "match"]` | `{:ref, "find_total", :match}` — field name looked up in the catalog, never `String.to_atom` |

The executor only ever sees tuples. Don't teach it to understand the list form; that's the compiler's job.

**Names:** arg names are strings (`{:args, "text"}`, `%Workflow{input: "text"}`, run args `%{"text" => …}`), because they come from the model. Step names are strings too. Param and output field names come from the catalog and stay atoms; the compiler maps the spec's strings to them by lookup, so an unknown name is a validation error.

## Error shape

Failures are tagged tuples on `%Execution.Step{error: ...}`:

| Tag | Meaning |
| --- | --- |
| `{:input_error, %{ref, problem}}` | A ref didn't resolve, or an arg was missing. Should be impossible for a compiled workflow — if you see one, the compiler has a hole. `Designer.Report` renders it in the spec's ref syntax. |
| `{:tool_result, reason}` | The tool returned `{:error, reason}`. A normal outcome, e.g. a regex that didn't match. |
| `{:tool_error, _}` | The tool raised (caught with `catch :error`, formatted). A bug. |
| `{:exit, reason}` | The tool exited. |

`:tool_result` and `:tool_error` are different on purpose: the first means the workflow needs fixing, the second means the code does. Don't collapse them.

## Adding a tool

One module plus one line: implement `Karakuri.Executor.Tool` — `execute/1` and `definition/0` — and add the module to `@tools` in `Karakuri.Toolbox`, where its position is its place in the agent's prompt. The definition is where a tool is described, and the compiler validates specs against it. The designer's prompt is generated from it at runtime (`Karakuri.Designer.Prompt`), so the definition is all the model sees: write the description and docs for it. Don't read config in `definition/0`: the catalog is cached. `toolbox_test.exs` checks every module implements the behaviour and defines every required field, keys are unique, both flags are set, and only types the compiler supports (`string`, `integer`, `number`, `boolean`, `map`, `list`, `any`). A tool that calls an API also needs its reference in `priv/designer/apis/` (`oma_attenuation.md`, `iplan.md`, `wla.md`). The mocks it calls live in `Karakuri.Api.*` with controllers in `KarakuriWeb.Api.*`; they are stateless, and failure cases come from the input (hostnames with `-early-`, `-late-`, `-done-`, `-ztdfail-`).

```elixir
defmodule Karakuri.Executor.Tool.Example do
  @behaviour Karakuri.Executor.Tool

  @impl true
  def definition do
    %{
      key: "example@1",
      deterministic?: true,
      side_effects?: false,
      description: "What it does, for the model.",
      input: [some_input: [type: :string, required: true, doc: "…"]],
      output: %{result: [type: :string, doc: "…"]},
      example: %{name: "step_name", tool: "example@1", input: %{some_input: ["args", "text"]}}
    }
  end

  @impl true
  def execute(%{some_input: value}) do
    {:ok, %{result: transformed}}
  end
end
```

Rules:

- **Output is always a map with fixed, named fields**, the same for every call. Refs point at field names, so a bare value can't be referenced, and a field whose name depends on the input can't be checked by the compiler.
- **Return `{:error, reason}` for expected failures.** Don't raise for "no match" or "file not found" — those are results, not bugs.
- **Inputs and outputs are JSON-serializable.** Definitions come from JSON. No compiled regexes, pids, refs or funs — a tool that needs a compiled form compiles it itself.
- **Retry inside the tool, never in the executor.** A network retry belongs in the tool so it re-fetches without re-running upstream steps.
- **Shell out with MuonTrap, not `System.cmd`** — timeouts, and no orphaned OS processes when the task dies.
- **Declare `deterministic?` and `side_effects?` in the definition.** A tool that calls a model, reads the clock, makes up values or hits a changing source is not deterministic; one that changes or consumes something outside the run (a POST, a callback) has side effects. Don't claim otherwise to make a workflow look better — dry runs run side effects for real, and the review page lists them.
- **No fixed callback keys.** A workflow that waits for a callback takes its key and URL from `callback_url@1`, so concurrent runs don't take each other's callback.
- **No hosts in definitions.** Call a configured API by name (`http@1` with `api` + `path`, or `Apis.fetch/1` in a domain tool); a plain `url` gets no auth.
- **A condition is a guard tool:** return `{:error, _}` when it doesn't hold, so the run halts (`date_window@1`).

### `Tool.Regex`

Input `%{pattern, text}`, both strings; output `%{match: string}`. The tool compiles the pattern itself with the `"u"` (unicode) flag; an invalid one is `{:error, "invalid pattern: <reason> at <position>"}`.

Capture groups are counted from the **pattern**, not from the match, because `Regex.run/3` drops trailing groups that didn't participate. The count comes from a probe pattern, `(?:<pattern>\E)(*F)|()`: its first branch always fails, so the trailing empty group always participates and is the last capture.

- no group → the whole match
- one group that participated → the group (possibly `""`)
- one group that didn't participate (`(a)?b` on `"b"`) → `{:error, "capture group did not match"}`
- more than one group → `{:error, "pattern has more than one capture group"}`, checked before matching
- no match → `{:error, "no match"}`

### Tools that call an external service or a model

Same contract, plus: a timeout and retry-on-transient inside the tool; a stable output shape (ask the service for structured output, return named fields); base URL and credentials from `config :karakuri, :apis` by name, never from the definition — a definition is data that gets shown in a UI. A non-deterministic step can't be replayed, so its fixture tests assert on shape, not content.

## Rules that are easy to break

**No `Phoenix.*`, `KarakuriWeb`, `Jido` or designer modules in the executor** — meaning the interpreter and its data (`Karakuri.Executor`, `Workflow`, `Execution`, `Tool.*`). `Karakuri.Executor.Runner` is the one module under `Executor` that uses PubSub; nothing else there may (decision 6, resolved 2026-12-05). Broadcasting from the interpreter is the natural move under time pressure and it's wrong: the executor stays runnable from `iex` with nothing else started. Notify the pid; `Runner` decides what that means. Jido is the designer's agent framework; it can run action pipelines too, but saved workflows always run on our interpreter.

**The designer calls the executor, never the other way round.** Two calls, both one way: `Designer.run/2` compiles a spec and dry-runs it with `Executor.execute/3`, and `Designer.save_workflow` stores an accepted workflow with `WorkflowStore.add/2`. Nothing under `Karakuri.Executor`, `Karakuri.Compiler` or `Karakuri.Toolbox` references the designer.

**No agent in the executor.** No planner choosing the next step, no model interpreting the definition. Control flow comes from the definition, always.

**No expressions or templates in params.** A value is a whole ref or a literal. `"Total: {a.b}"` must stay invalid — allowing it makes the definition a programming language and makes static checking impossible. String building is a tool.

**No `foreach` or branching in the definition.** Iteration lives inside tools: lists in, lists out.

**`execution.steps` stays 1:1 with the steps that ran, in order.** The UI, the tests and the timeline depend on it. Retries go *inside* a step record, never as extra entries. Every step that ends up in the record must also have been announced with `:step_started`, or the runner's bookkeeping (`List.replace_at(steps, -1, step)`) drifts.

**Never `String.to_atom` on anything from a definition.** Tool keys and field names resolve through the catalog; an unknown name is a validation error, not an atom leak.

## Testing

- Assert on error **tags**, never on `Exception.format/2` output — that string changes between Elixir releases.
- `Executor.execute/3` is testable on its own with no server, no PubSub and no Phoenix, and it notifies the test process by default. Prefer that for interpreter behaviour.
- Runner and LiveView tests subscribe to `"execution_event"` and `assert_receive`. A run happens in another process, so wait for `:workflow_finished` before asserting on results; the runner's record already has the final status then. In a LiveView test, call `:sys.get_state(Karakuri.Executor.Runner)` after that, so the broadcast has reached the view too before you `render`/`has_element?`. Runner and store tests start their own: `start_supervised!({WorkflowStore, name: nil})`, `start_supervised!({Runner, name: nil, store: store})`.
- The runner keeps a lock (`run: {ref, name}`) while a run is in flight, until the task's result arrives — after `:workflow_finished`. To test `{:error, :busy}`, fake a run with `:sys.replace_state` instead of racing a real one; to start a second run, first wait for the task's `:DOWN` (see `runner_test.exs`).
- Failure paths need tests as much as happy paths — a failing step must still produce a complete `%Execution{}`, never raise out of `execute/3`.
