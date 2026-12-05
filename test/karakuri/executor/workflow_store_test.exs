defmodule Karakuri.Executor.WorkflowStoreTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Workflow
  alias Karakuri.Executor.WorkflowStore

  setup do
    %{store: start_supervised!({WorkflowStore, name: nil})}
  end

  test "is seeded with the examples", %{store: store} do
    assert "extract_number" in WorkflowStore.list_names(store)
    assert %Workflow{name: "extract_number"} = WorkflowStore.get(store, "extract_number")
    assert WorkflowStore.get(store, "no_such_workflow") == nil
  end

  test "add/2 stores a new name and never overwrites", %{store: store} do
    workflow = %Workflow{name: "new_one", input: "text"}

    assert :ok = WorkflowStore.add(store, workflow)
    assert WorkflowStore.get(store, "new_one") == workflow

    assert {:error, :already_exists} =
             WorkflowStore.add(store, %{workflow | input: "other"})

    assert WorkflowStore.get(store, "new_one") == workflow

    assert {:error, :already_exists} =
             WorkflowStore.add(store, %Workflow{name: "extract_number"})
  end

  test "put/2 replaces a workflow of the same name", %{store: store} do
    workflow = %Workflow{name: "extract_number", input: "other"}

    assert :ok = WorkflowStore.put(store, workflow)
    assert WorkflowStore.get(store, "extract_number") == workflow
  end

  test "reset/1 drops added workflows and seeds the examples again", %{store: store} do
    :ok = WorkflowStore.add(store, %Workflow{name: "new_one", input: "text"})
    :ok = WorkflowStore.put(store, %Workflow{name: "extract_number", input: "other"})

    assert :ok = WorkflowStore.reset(store)

    assert WorkflowStore.get(store, "new_one") == nil
    assert WorkflowStore.get(store, "extract_number") == Workflow.example_extract_number()
  end

  # The UI posts the input under the workflow's input name, a string.
  test "every seeded workflow reads its input under its string input name", %{store: store} do
    for name <- WorkflowStore.list_names(store) do
      workflow = WorkflowStore.get(store, name)
      assert is_binary(workflow.input), "#{name}: input #{inspect(workflow.input)}"

      for step <- workflow.steps, {:args, arg} <- Map.values(step.input) do
        assert arg == workflow.input, "#{name}/#{step.name}: reads args #{inspect(arg)}"
      end
    end
  end
end
