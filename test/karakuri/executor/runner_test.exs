defmodule Karakuri.Executor.RunnerTest do
  # Not async: runners broadcast on the shared "execution_event" topic.
  use ExUnit.Case, async: false

  alias Karakuri.Executor.Callbacks
  alias Karakuri.Executor.Runner
  alias Karakuri.Executor.Tool
  alias Karakuri.Executor.Workflow
  alias Karakuri.Executor.WorkflowStore

  @text "I sat at my desk, stared into the garden and thought \"42 will do\" I typed it out."

  setup do
    Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")
    store = start_supervised!({WorkflowStore, name: nil})
    runner = start_supervised!({Runner, name: nil, store: store})
    %{store: store, runner: runner}
  end

  test "runs the three-step extract number workflow", %{runner: runner} do
    assert :ok = Runner.start(runner, "extract_number", %{"text" => @text})

    assert_receive {:notify, :workflow_finished, "extract_number",
                    %{status: :completed, output: "42"}}

    # updated before the broadcast, so the record already has the final status
    execution = Runner.last_execution(runner, "extract_number")

    assert execution.status == :completed
    assert execution.output == "42"
    assert Enum.map(execution.steps, & &1.name) == ["sentence", "quote", "number"]
    assert Enum.map(execution.steps, & &1.status) == [:completed, :completed, :completed]
    assert [%{status: :completed}] = Runner.executions(runner, "extract_number")
  end

  test "broadcasts every step", %{runner: runner} do
    assert :ok = Runner.start(runner, "extract_number", %{"text" => @text})

    for name <- ["sentence", "quote", "number"] do
      assert_receive {:notify, :step_started, "extract_number",
                      %{name: ^name, status: :in_progress}}

      assert_receive {:notify, :step_finished, "extract_number",
                      %{name: ^name, status: :completed}}
    end
  end

  test "a failed run finishes as failed, without output", %{runner: runner} do
    assert :ok = Runner.start(runner, "extract_number", %{"text" => "no desk here"})

    assert_receive {:notify, :workflow_finished, "extract_number",
                    %{status: :failed, output: nil}}

    execution = Runner.last_execution(runner, "extract_number")
    assert execution.status == :failed
    assert [%{name: "sentence", status: :failed}] = execution.steps
  end

  test "an input error finishes its own step and keeps the earlier ones (E1)", %{
    store: store,
    runner: runner
  } do
    :ok =
      WorkflowStore.add(store, %Workflow{
        name: "bad_ref",
        input: "text",
        steps: [
          %Workflow.Step{
            name: "number",
            tool: Tool.Regex,
            input: %{text: {:args, "text"}, pattern: "\\d+"}
          },
          %Workflow.Step{
            name: "bad",
            tool: Tool.Regex,
            input: %{text: {:ref, "nope", :match}, pattern: "x"}
          }
        ],
        output: {:ref, "bad", :match}
      })

    assert :ok = Runner.start(runner, "bad_ref", %{"text" => "42"})
    assert_receive {:notify, :step_started, "bad_ref", %{name: "bad"}}
    assert_receive {:notify, :workflow_finished, "bad_ref", %{status: :failed, output: nil}}

    assert %{status: :failed, steps: [number, bad]} = Runner.last_execution(runner, "bad_ref")
    assert %{name: "number", status: :completed, output: %{match: "42"}} = number

    assert %{name: "bad", status: :failed, error: {:input_error, %{problem: :unknown_step}}} =
             bad
  end

  test "starting an unknown workflow is an error and the runner survives", %{runner: runner} do
    assert {:error, :not_found} = Runner.start(runner, "no_such_workflow", %{"text" => "x"})
    assert Runner.last_execution(runner, "no_such_workflow") == nil
    assert Runner.executions(runner, "extract_number") == []
  end

  test "a second run while one is in progress is refused", %{runner: runner} do
    # A run in progress, without timing: the runner only checks its run.
    :sys.replace_state(runner, &%{&1 | run: {make_ref(), "x"}})

    assert {:error, :busy} = Runner.start(runner, "extract_number", %{"text" => "42"})
  end

  test "a store reset during a run doesn't wedge the lock", %{store: store, runner: runner} do
    key = "runner-test-#{System.unique_integer([:positive])}"

    :ok =
      WorkflowStore.add(store, %Workflow{
        name: "wait_for_callback",
        input: "text",
        steps: [
          %Workflow.Step{
            name: "wait",
            tool: Tool.Callback,
            input: %{key: key, timeout: 5_000}
          }
        ],
        output: {:ref, "wait", :params}
      })

    tasks = Task.Supervisor.children(Karakuri.Executor.TaskSupervisor)
    assert :ok = Runner.start(runner, "wait_for_callback", %{"text" => ""})
    [task] = Task.Supervisor.children(Karakuri.Executor.TaskSupervisor) -- tasks
    task_ref = Process.monitor(task)
    assert_receive {:notify, :step_started, "wait_for_callback", _step}

    :ok = WorkflowStore.reset(store)
    assert WorkflowStore.get(store, "wait_for_callback") == nil
    Callbacks.deliver(key, %{"done" => "yes"})

    assert_receive {:notify, :workflow_finished, "wait_for_callback",
                    %{status: :completed, output: %{"done" => "yes"}}}

    # the task sent its result to the runner before it exited
    assert_receive {:DOWN, ^task_ref, :process, ^task, _reason}
    assert %{status: :completed} = Runner.last_execution(runner, "wait_for_callback")
    assert :ok = Runner.start(runner, "extract_number", %{"text" => @text})
    assert_receive {:notify, :workflow_finished, "extract_number", %{status: :completed}}
  end
end
