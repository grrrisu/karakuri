defmodule Karakuri.Executor.ExecutorTest do
  use ExUnit.Case

  alias Karakuri.Executor
  alias Karakuri.Executor.Workflow
  alias Karakuri.Executor.Workflow.Step, as: WorkflowStep
  alias Karakuri.Executor.Execution.Step, as: ExecutionStep
  alias Karakuri.Executor.Tool.Regex, as: RegexTool

  setup do
    step = %WorkflowStep{
      name: "one",
      tool: RegexTool,
      input: %{text: {:args, "text"}, pattern: "\\d+"}
    }

    workflow = %Workflow{name: "test", steps: [step], output: {:ref, "one", :match}}
    {:ok, workflow: workflow}
  end

  describe "extract_input/3" do
    test "extract input with literal value" do
      input = %{text: "literal", var: "a_value"}
      args = %{"text" => "The answer is 42"}

      assert {:ok, %{text: "literal", var: "a_value"}} ==
               Executor.extract_input(input, [], args)
    end

    test "extract input from args" do
      input = %{text: {:args, "text"}, var: "a_value"}
      args = %{"text" => "The answer is 42"}

      assert {:ok,
              %{
                text: "The answer is 42",
                var: "a_value"
              }} == Executor.extract_input(input, [], args)
    end

    test "extract input from previous step" do
      input = %{text: {:ref, "step1", :match}, var: "a_value"}
      args = %{"text" => "The answer is 42"}
      steps = [%ExecutionStep{name: "step1", output: %{match: "42"}}]

      assert {:ok, %{text: "42", var: "a_value"}} ==
               Executor.extract_input(input, steps, args)
    end

    test "a ref to a step that didn't run is an input error" do
      ref = {:ref, "nonexistent_step", :match}
      input = %{text: ref, var: "a_value"}

      assert {:error, {:input_error, %{ref: ^ref, problem: :unknown_step}}} =
               Executor.extract_input(input, [], %{})
    end

    test "a ref to a field the step didn't output is an input error" do
      ref = {:ref, "step1", :value}
      steps = [%ExecutionStep{name: "step1", output: %{match: "42"}}]

      assert {:error, {:input_error, %{ref: ^ref, problem: :missing_field}}} =
               Executor.extract_input(%{text: ref}, steps, %{})
    end

    test "a missing arg is an input error" do
      assert {:error, {:input_error, %{ref: {:args, "text"}, problem: :missing_arg}}} =
               Executor.extract_input(%{text: {:args, "text"}}, [], %{})
    end
  end

  def notify(_notification, _step) do
    :ok
  end

  describe "execute/2" do
    test "execute workflow", %{workflow: workflow} do
      execution = Executor.execute(workflow, %{"text" => "The answer is 42"})
      assert execution.status == :completed
      last_step = List.last(execution.steps)
      assert execution.output == "42"
      assert last_step.output.match == "42"
      assert last_step.status == :completed
    end

    test "a named output is a map from name to value" do
      workflow = %Workflow{
        name: "named",
        steps: [
          %WorkflowStep{
            name: "one",
            tool: RegexTool,
            input: %{text: {:args, "text"}, pattern: "\\d+"}
          },
          %WorkflowStep{
            name: "two",
            tool: RegexTool,
            input: %{text: {:args, "text"}, pattern: "[a-z]+"}
          }
        ],
        output: [{"number", {:ref, "one", :match}}, {"word", {:ref, "two", :match}}]
      }

      execution = Executor.execute(workflow, %{"text" => "The answer is 42"})

      assert execution.output == %{"number" => "42", "word" => "he"}
      assert_received {:notify, :workflow_finished, "named", %{output: %{"number" => "42"}}}
    end

    test "a failed run keeps the named outputs whose step ran" do
      workflow = %Workflow{
        name: "partial",
        steps: [
          %WorkflowStep{
            name: "one",
            tool: RegexTool,
            input: %{text: {:args, "text"}, pattern: "\\d+"}
          },
          %WorkflowStep{
            name: "two",
            tool: RegexTool,
            input: %{text: {:args, "text"}, pattern: "x"}
          }
        ],
        output: [{"number", {:ref, "one", :match}}, {"x", {:ref, "two", :match}}]
      }

      execution = Executor.execute(workflow, %{"text" => "The answer is 42"})

      assert execution.status == :failed
      assert execution.output == %{"number" => "42"}
    end

    test "a named output with nothing resolved is nil" do
      workflow = %Workflow{
        name: "nothing",
        steps: [
          %WorkflowStep{
            name: "one",
            tool: RegexTool,
            input: %{text: {:args, "text"}, pattern: "x"}
          }
        ],
        output: [{"x", {:ref, "one", :match}}]
      }

      assert Executor.execute(workflow, %{"text" => "42"}).output == nil
    end

    test "execute workflow with no match", %{workflow: workflow} do
      execution = Executor.execute(workflow, %{"text" => "No numbers here"})
      assert execution.status == :failed
      last_step = List.last(execution.steps)
      assert execution.output == nil
      assert last_step.error == {:tool_result, "no match"}
      assert last_step.status == :failed
    end

    test "fails executing workflow", %{workflow: workflow} do
      execution = Executor.execute(workflow, %{"text" => nil})
      assert execution.status == :failed
      last_step = List.last(execution.steps)
      assert execution.output == nil
      assert {:tool_error, _} = last_step.error
      assert last_step.status == :failed
    end

    test "a broken reference results in a failed execution" do
      workflow = %Workflow{
        name: "bad_ref",
        steps: [
          %WorkflowStep{
            name: "one",
            tool: RegexTool,
            input: %{text: {:ref, "unknown", :match}, pattern: "\\d+"}
          }
        ]
      }

      execution = Executor.execute(workflow, %{})

      assert execution.output == nil
      assert execution.status == :failed
      assert [step] = execution.steps
      assert step.status == :failed
    end

    test "process a text over multiple steps" do
      text = """
      Some unrelated "wired crazy stuff" with another number 36.
      I sat at my desk, stared into the garden and thought "42 will do" I typed it out.
      End of story.
      """

      step1 = %WorkflowStep{
        name: "sentence",
        tool: RegexTool,
        input: %{text: {:args, "text"}, pattern: "I sat at my desk[^.]+."}
      }

      step2 = %WorkflowStep{
        name: "quote",
        tool: RegexTool,
        input: %{text: {:ref, "sentence", :match}, pattern: "\"(.+?)\""}
      }

      step3 = %WorkflowStep{
        name: "number",
        tool: RegexTool,
        input: %{text: {:ref, "quote", :match}, pattern: "\\d+"}
      }

      workflow = %Workflow{
        name: "test",
        steps: [step1, step2, step3],
        output: {:ref, "number", :match}
      }

      execution = Executor.execute(workflow, %{"text" => text})

      step_1 = Enum.at(execution.steps, 0)

      assert step_1.status == :completed

      assert step_1.output.match ==
               "I sat at my desk, stared into the garden and thought \"42 will do\" I typed it out."

      step_2 = Enum.at(execution.steps, 1)
      assert step_2.status == :completed
      assert step_2.output.match == "42 will do"

      step_3 = Enum.at(execution.steps, 2)
      assert step_3.status == :completed
      assert step_3.output.match == "42"

      assert execution.output == "42"
      assert execution.status == :completed
    end

    test "a step whose input doesn't resolve is announced before it finishes (E1)" do
      workflow = %Workflow{
        name: "bad_ref",
        steps: [
          %WorkflowStep{name: "bad", tool: RegexTool, input: %{text: {:ref, "nope", :match}}}
        ],
        output: {:ref, "bad", :match}
      }

      execution = Executor.execute(workflow, %{})

      assert [%{name: "bad", status: :failed, error: {:input_error, _}}] = execution.steps
      assert_received {:notify, :step_started, "bad_ref", %ExecutionStep{name: "bad"}}
      assert_received {:notify, :step_finished, "bad_ref", %ExecutionStep{name: "bad"}}
    end

    test "receive notifications", %{workflow: workflow} do
      Executor.execute(workflow, %{"text" => "The answer is 42"})
      assert_received {:notify, :step_started, "test", %ExecutionStep{}}
      assert_received {:notify, :step_finished, "test", %ExecutionStep{}}
      assert_received {:notify, :workflow_finished, "test", %{status: :completed, output: "42"}}
    end
  end
end
