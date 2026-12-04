defmodule Karakuri.Executor.Tool.CompositeTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Tool
  alias Karakuri.Executor.Workflow
  alias Karakuri.Executor.Workflow.Step

  defp composite(input, output) do
    %Workflow{
      name: "inner",
      steps: [%Step{name: "fill", tool: Tool.Template, input: input}],
      output: output
    }
  end

  test "maps args in and named refs out" do
    workflow =
      composite(%{template: "hello {a}", a: {:args, :who}}, %{greeting: {:ref, "fill", :text}})

    assert Tool.Composite.run(workflow, %{who: "ipd-504"}) == {:ok, %{greeting: "hello ipd-504"}}
  end

  test "returns an inner tool's error, naming the step" do
    workflow = composite(%{template: "{a}"}, %{text: {:ref, "fill", :text}})

    assert Tool.Composite.run(workflow, %{}) == {:error, "fill: no value for {a}"}
  end

  test "raises when an inner tool raised, so the outer step records a tool error" do
    # Jason can't encode a tuple
    workflow =
      composite(%{template: "{a}", encoding: "json", a: {1, 2}}, %{text: {:ref, "fill", :text}})

    assert_raise RuntimeError, ~r/step fill failed: \{:tool_error/, fn ->
      Tool.Composite.run(workflow, %{})
    end
  end

  test "raises when an inner ref doesn't resolve" do
    workflow = composite(%{template: "{a}", a: {:args, :missing}}, %{text: {:ref, "fill", :text}})

    assert_raise RuntimeError, ~r/step fill failed: \{:input_error/, fn ->
      Tool.Composite.run(workflow, %{})
    end
  end
end
