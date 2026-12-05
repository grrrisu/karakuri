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

  test "input errors name the ref as written in the spec" do
    for {ref, problem, text} <- [
          {{:ref, "quote", :match}, :unknown_step,
           ~s(input_error: ["ref", "quote", "match"]: no earlier step "quote" ran)},
          {{:ref, "quote", :value}, :missing_field,
           ~s(input_error: ["ref", "quote", "value"]: step "quote" has no output "value")},
          {{:args, "text"}, :missing_arg,
           ~s(input_error: ["args", "text"]: the workflow has no input "text")}
        ] do
      execution = %Execution{
        status: :failed,
        steps: [
          step("number", status: :failed, error: {:input_error, %{ref: ref, problem: problem}})
        ]
      }

      assert Report.check({:error, {:dry_run_failed, execution}}, 0).error == text
    end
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

  describe "large values" do
    defp passed(output, field_value) do
      execution = %Execution{
        status: :completed,
        output: output,
        steps: [
          step("work_order", status: :completed, output: %{work_order: field_value, id: "WO-1"})
        ]
      }

      Report.check({:ok, %Workflow{}, execution}, 1)
    end

    test "a big map becomes a summary with its size and keys" do
      big = Karakuri.Api.WorkOrder.work_order("ipd-01")
      bytes = byte_size(Jason.encode!(big))
      assert bytes > 1_500

      report = passed(big, big)
      [%{output: %{work_order: summary, id: "WO-1"}}] = report.steps

      assert summary ==
               "<object, #{bytes} bytes, keys: " <>
                 Enum.join(Enum.sort(Map.keys(big)), ", ") <> "; read values with a tool>"

      assert report.output == summary
    end

    test "a big list becomes a summary with its length and size" do
      big = for n <- 1..200, do: %{"n" => n}
      bytes = byte_size(Jason.encode!(big))

      assert [%{output: %{work_order: summary}}] = passed("x", big).steps
      assert summary == "<array of 200 items, #{bytes} bytes>"
    end

    test "small maps and lists stay as they are, nested values included" do
      small = %{"id" => "WO-1", "items" => [%{"port" => "1.1.1"}], "dates" => %{"from" => "a"}}

      report = passed(small, small)
      assert report.output == small
      assert [%{output: %{work_order: ^small}}] = report.steps
    end

    test "a named output is compacted per name" do
      big = Karakuri.Api.WorkOrder.work_order("ipd-01")

      execution = %Execution{
        status: :completed,
        output: %{"work_order" => big, "id" => "WO-1"},
        steps: [step("work_order", status: :completed, output: %{work_order: big, id: "WO-1"})]
      }

      named = %Workflow{
        output: [
          {"work_order", {:ref, "work_order", :work_order}},
          {"id", {:ref, "work_order", :id}}
        ]
      }

      assert %{"work_order" => "<object, " <> _, "id" => "WO-1"} =
               Report.check({:ok, named, execution}, 1).output
    end

    test "only the report shortens; the execution keeps the full value" do
      big = Karakuri.Api.WorkOrder.work_order("ipd-01")

      execution = %Execution{
        status: :completed,
        output: big,
        steps: [step("work_order", status: :completed, output: %{work_order: big})]
      }

      Report.check({:ok, %Workflow{}, execution}, 1)
      assert [%{output: %{work_order: ^big}}] = execution.steps
    end
  end
end
