defmodule Karakuri.Executor.ServerTest do
  use ExUnit.Case, async: false

  alias Karakuri.Executor.Server
  alias Karakuri.Executor.Workflow

  setup do
    Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")
    Server.reset()
    :ok
  end

  test "runs the three-step extract number workflow" do
    text = "I sat at my desk, stared into the garden and thought \"42 will do\" I typed it out."
    assert :ok = Server.start_workflow("extract_number", %{"text" => text})

    assert_receive {:notify, :step_finished, "extract_number",
                    %{name: "number", status: :completed}}

    execution = Server.get_last_execution("extract_number")

    assert execution.status == :completed
    assert Enum.map(execution.steps, & &1.name) == ["sentence", "quote", "number"]
    assert Enum.map(execution.steps, & &1.status) == [:completed, :completed, :completed]
    assert List.last(execution.steps).output.match == "42"
  end

  test "receive execution notifications" do
    text = "I sat at my desk, stared into the garden and thought \"42 will do\" I typed it out."
    assert :ok = Server.start_workflow("extract_number", %{"text" => text})

    assert_receive {:notify, :step_started, "extract_number",
                    %{name: "sentence", status: :in_progress}}

    assert_receive {:notify, :step_finished, "extract_number",
                    %{name: "sentence", status: :completed}}

    assert_receive {:notify, :step_started, "extract_number",
                    %{name: "quote", status: :in_progress}}

    assert_receive {:notify, :step_finished, "extract_number",
                    %{name: "quote", status: :completed}}

    assert_receive {:notify, :step_started, "extract_number",
                    %{name: "number", status: :in_progress}}

    assert_receive {:notify, :step_finished, "extract_number",
                    %{name: "number", status: :completed}}
  end

  test "add_workflow stores a new name and never overwrites" do
    server = start_supervised!({Server, name: nil})
    workflow = %Workflow{name: "new_one", input: "text"}

    assert :ok = Server.add_workflow(server, workflow)
    assert Server.get_workflow(server, "new_one") == workflow

    assert {:error, :already_exists} = Server.add_workflow(server, %{workflow | input: "other"})
    assert Server.get_workflow(server, "new_one") == workflow

    assert {:error, :already_exists} =
             Server.add_workflow(server, %Workflow{name: "extract_number"})
  end

  test "starting an unknown workflow is an error and the server survives" do
    pid = Process.whereis(Server)

    assert {:error, :not_found} = Server.start_workflow("no_such_workflow", %{"text" => "x"})

    assert Process.whereis(Server) == pid
    assert "extract_number" in Server.get_workflow_names()
  end

  test "a second run while one is in progress is refused" do
    # A run in progress, without timing: the Server only checks its execution ref.
    :sys.replace_state(Server, &%{&1 | execution_ref: make_ref(), execution_workflow: "x"})

    on_exit(fn ->
      :sys.replace_state(Server, &%{&1 | execution_ref: nil, execution_workflow: nil})
    end)

    assert {:error, :busy} = Server.start_workflow("extract_number", %{"text" => "42"})
  end

  # The UI posts the input under the workflow's input name, a string.
  test "every seeded workflow reads its input under its string input name" do
    for name <- Server.get_workflow_names() do
      workflow = Server.get_workflow(name)
      assert is_binary(workflow.input), "#{name}: input #{inspect(workflow.input)}"

      for step <- workflow.steps, {:args, arg} <- Map.values(step.input) do
        assert arg == workflow.input, "#{name}/#{step.name}: reads args #{inspect(arg)}"
      end
    end
  end
end
