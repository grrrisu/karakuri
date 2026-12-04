# Outcome: make a JSON workflow spec runnable without the agent

- Date: 2026-12-04
- Branch: `designer-workflow-2`
- Commit: `8906ecf` ("workflow compiler", committed by the user)
- Prompt: "Copilot prompt: make a JSON workflow spec runnable without the agent" (pasted in the session, not stored in `.project`)

## Result

A JSON spec now compiles into a `%Karakuri.Executor.Workflow{}` and runs on `Karakuri.Executor.execute/3`. No designer, agent or Jido is involved.

`mix precommit` compiles with `--warnings-as-errors` and formatting is clean. The suite is **74/75**. The one failure was already failing before this change (see "Pre-existing failure").

Done-when checks:

- `grep -rn "String.to_atom\|to_existing_atom" lib/karakuri/compiler.ex` finds nothing.
- `grep -rn "Designer\|Jido\|Phoenix\|KarakuriWeb" lib/karakuri/compiler.ex lib/karakuri/toolbox.ex lib/karakuri/executor.ex lib/karakuri/executor/tool` finds nothing.
- The seeded `extract_number` workflow runs from the UI. `workflow_live_test.exs` submits `"text"` and runs it end to end. It was not checked manually in a browser.

## Changes by task

### 1. `Karakuri.Toolbox`
- `regex@1` has `module: Karakuri.Executor.Tool.Regex`.
- The example uses the list ref form: `text: ["args", "text"]`.
- Added `fetch_tool/1` (`{:ok, entry} | :error`) and `tool_keys/0`.

### 2. `Karakuri.Executor.Tool.Regex`
- Takes a string pattern and compiles it with `Regex.compile/1`. An invalid pattern returns `{:error, "invalid pattern: <reason> at <position>"}`.
- Matching: no group → whole match, one group → that group, more groups → `{:error, "pattern has more than one capture group"}`, no match → `{:error, "no match"}`.
- Removed the `named_captures: true` clause.
- Tests use string patterns. Removed the named-captures test and added an invalid-pattern test.

### 3. String arg names
- `Workflow.example_extract_number/0` uses string patterns, `input: "text"` and `{:args, "text"}`. The struct default is now `input: nil`.
- `WorkflowLive.Show` no longer calls `Atom.to_string/1` and passes `%{workflow.input => value}`.
- `executor_test.exs` and `server_test.exs` use string arg keys and string patterns.

### 4. `Karakuri.Compiler` (`lib/karakuri/compiler.ex`)
- Replaces `Karakuri.Designer.Compiler`, which is deleted.
- `compile/1` accepts a JSON string or a decoded map and returns `{:ok, Workflow.t()} | {:error, [String.t()]}`.
- Five phases: shape → tool resolution → params → refs → output. Each phase collects every error and stops the compilation if it found any.
- Param names, tool keys and output fields are looked up in the catalog, never turned into atoms with `String.to_atom`.
- `type_ok?/2` and `type_name/1` handle `:string` only. To support another type, add one clause to each.

### 5. Tests
- `test/karakuri/compiler_test.exs`:
  - The KARAKURI.md example compiles to the exact expected `%Workflow{}`.
  - A decoded map compiles the same as its JSON string.
  - One test per error message.
  - Multiple errors in one phase are all returned. A shape error stops before tool resolution.
  - A list literal that isn't a ref fails the type check.
  - A template string is just a literal.
- `test/karakuri/compiler_executor_test.exs`:
  - `extract_number` compiled from JSON runs to `"42"`, and its step inputs equal the seeded workflow's.
  - A spec whose regex doesn't match fails with `{:tool_result, "no match"}`.

### 6. `Karakuri.Designer`
- Aliases `Karakuri.Compiler`.
- `compile/1` stores the compiled workflow in the session. On an error it sets `status: :failed, reason: Enum.join(messages, "\n")` instead of crashing.
- Side effect: the mock agent's `"the json spec"` no longer crashes (C7).

### TODO.md
- Next 2 (catalog example only), 3 and 5 are marked done.
- Decision 8 is marked decided.
- E3/E4 (Executor) are marked fixed.
- The entries have dates but **no commit hashes**. The commit came after the edit. Add `8906ecf` if you want it in there.

## Where this deviates from the prompt

- The literal-output message reads `workflow: output must be ["args", "<name>"] or ["ref", "<step>", "<field>"]`. The prompt had `["args", …]`; `"<name>"` matches the malformed-ref messages.
- Step positions count from 1 (`step #2: …`).
- The prompt didn't specify these messages, so I chose them:
  - `workflow: missing "<key>"`
  - `workflow: "<key>" must be a non-empty string`
  - `workflow: "steps" must be a non-empty list`
  - `step #N: must be an object`
  - `step "x": unknown key "k" (allowed: input, name, tool)`
  - `step "x": "tool" must be a string`
  - `step "x": "input" must be an object`
- A malformed ref names where it is: `param "<name>": ` in a step, `output: ` for the workflow output.
- Added `@type t :: %__MODULE__{}` to `Workflow`, because the compiler's spec refers to `Workflow.t()`.
- The compiler is 286 lines, against the suggested 150–200. Most of the difference is `mix format` wrapping the long messages.

## Pre-existing failure

`test/karakuri/designer/registry_test.exs:16` fails the same way on the code before this change. The mock agent calls `Designer.check_workflow/2`, which uses the globally named Registry. The test starts its own unnamed Registry, so `{:ok, session} = Registry.get_session(session_id)` at `designer.ex:16` raises a `MatchError`. This is in the Registry and mock agent, which the prompt put out of scope.

## Open follow-ups

- `.claude/skills/karakuri-executor/SKILL.md` is out of date:
  - It calls `Karakuri.Compiler` a stub.
  - It says arg names are atoms today.
  - It says the regex tool receives compiled `~r//` patterns and that `named_captures` is slated for removal.
- TODO.md decision 3 (where string patterns become regexes) is effectively decided too: the tool compiles them. It isn't marked yet.
- KARAKURI.md says the compiler should reject a catalog entry with a list-typed param, because its literal value could look like a ref. That check isn't implemented. No catalog tool has a list param yet.
- To run tests where `$USER` isn't set (like the agent's shell), use `USER=$(whoami) mix test`. `config/test.exs` has the DB username commented out, and Postgrex falls back to `$USER`.

## Process notes

- `git rm` and `git add` were run during the session before the "no git writes" rule existed. A commit was attempted and declined. The rule is now in AGENTS.md and saved to memory.
