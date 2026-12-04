defmodule Karakuri.CompilerExecutorTest do
  use ExUnit.Case, async: true

  alias Karakuri.Compiler
  alias Karakuri.Executor
  alias Karakuri.Executor.Workflow

  @extract_number ~S"""
  {
    "name": "extract_number",
    "input": "text",
    "steps": [
      { "name": "sentence", "tool": "regex@1",
        "input": { "text": ["args", "text"], "pattern": "I sat at my desk[^.]+." } },
      { "name": "quote", "tool": "regex@1",
        "input": { "text": ["ref", "sentence", "match"], "pattern": "\"(.+?)\"" } },
      { "name": "number", "tool": "regex@1",
        "input": { "text": ["ref", "quote", "match"], "pattern": "\\d+" } }
    ],
    "output": ["ref", "number", "match"]
  }
  """

  @no_match ~S"""
  {
    "name": "find_total",
    "input": "text",
    "steps": [
      { "name": "total", "tool": "regex@1",
        "input": { "text": ["args", "text"], "pattern": "Total:\\s*([0-9.,]+)" } }
    ],
    "output": ["ref", "total", "match"]
  }
  """

  test "a compiled spec runs on the executor" do
    text = """
    Some unrelated "wired crazy stuff" with another number 36.
    I sat at my desk, stared into the garden and thought "42 will do" I typed it out.
    End of story.
    """

    assert {:ok, workflow} = Compiler.compile(@extract_number)

    assert Enum.map(workflow.steps, & &1.input) ==
             Enum.map(Workflow.example_extract_number().steps, & &1.input)

    execution = Executor.execute(workflow, %{"text" => text})

    assert execution.status == :completed
    assert execution.output == "42"
    assert Enum.map(execution.steps, & &1.status) == [:completed, :completed, :completed]
  end

  test "a compiled spec that doesn't match fails with a tool result" do
    assert {:ok, workflow} = Compiler.compile(@no_match)

    execution = Executor.execute(workflow, %{"text" => "No total here"})

    assert execution.status == :failed
    assert execution.output == nil
    assert [step] = execution.steps
    assert step.error == {:tool_result, "no match"}
  end
end
