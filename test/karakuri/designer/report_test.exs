defmodule Karakuri.Designer.ReportTest do
  use ExUnit.Case, async: true

  alias Karakuri.Designer.Report
  alias Karakuri.Executor.Execution
  alias Karakuri.Executor.Workflow

  defp step(name, attrs) do
    struct!(%Execution.Step{name: name, input: %{text: "x"}}, attrs)
  end

  test "a passed check lists every step's output" do
    execution = %Execution{
      status: :completed,
      output: "42",
      steps: [step("number", status: :completed, output: %{match: "42"})]
    }

    assert Report.check({:ok, %Workflow{}, execution}, 2) == %{
             status: "passed",
             output: "42",
             steps: [%{name: "number", output: %{match: "42"}}],
             checks_left: 2
           }
  end

  test "an invalid spec lists the compiler errors" do
    assert Report.check({:error, {:invalid, ["workflow: missing \"output\""]}}, 1) == %{
             status: "invalid",
             errors: ["workflow: missing \"output\""],
             checks_left: 1
           }
  end

  test "a failed dry run names the failed step and keeps the outputs before it" do
    execution = %Execution{
      status: :failed,
      steps: [
        step("sentence", status: :completed, output: %{match: "The answer"}),
        step("number", status: :failed, error: {:tool_result, "no match"})
      ]
    }

    assert Report.check({:error, {:dry_run_failed, execution}}, 0) == %{
             status: "failed",
             failed_step: "number",
             error: "tool_result: no match",
             steps: [
               %{name: "sentence", output: %{match: "The answer"}},
               %{name: "number", error: "tool_result: no match"}
             ],
             checks_left: 0
           }
  end

  test "non-string errors are rendered with inspect" do
    execution = %Execution{
      status: :failed,
      steps: [step("number", status: :failed, error: {:exit, {:timeout, {GenServer, :call, []}}})]
    }

    report = Report.check({:error, {:dry_run_failed, execution}}, 0)
    assert report.error == "exit: {:timeout, {GenServer, :call, []}}"
  end

  test "long strings are truncated" do
    long = String.duplicate("ä", 600)

    execution = %Execution{
      status: :completed,
      output: long,
      steps: [step("all", status: :completed, output: %{match: long})]
    }

    report = Report.check({:ok, %Workflow{}, execution}, 1)
    expected = String.duplicate("ä", 500) <> "…"

    assert report.output == expected
    assert [%{output: %{match: ^expected}}] = report.steps
  end

  test "refused" do
    assert Report.refused("session is completed") == %{
             status: "refused",
             reason: "session is completed"
           }
  end
end
