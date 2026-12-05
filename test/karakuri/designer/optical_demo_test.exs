defmodule Karakuri.Designer.OpticalDemoTest do
  # Demo 2. Not async: the Req.Test stubs are shared with the agent's and the
  # runs' processes, and the saved workflow runs on the application's Runner.
  use ExUnit.Case, async: false

  alias Karakuri.Designer
  alias Karakuri.Designer.Registry
  alias Karakuri.DesignerHelpers
  alias Karakuri.Executor.Runner
  alias Karakuri.Executor.WorkflowStore

  @requirement "Measure the optical levels of the given port and return the rx levels with their status."

  setup do
    Req.Test.set_req_test_to_shared()
    # the dry runs' requests and the mock's callback both go into this app
    Req.Test.stub(Karakuri.Executor.Tool.Http, KarakuriWeb.Endpoint)
    Req.Test.stub(Karakuri.Api.OpticalLevelMeasurements, KarakuriWeb.Endpoint)

    WorkflowStore.reset()
    on_exit(fn -> WorkflowStore.reset() end)

    %{registry: start_supervised!({Registry, name: nil})}
  end

  defp sample, do: ~s({"device": "ipd-#{System.unique_integer([:positive])}", "port": "2"})

  test "designs, saves and runs the measurement", %{registry: registry} do
    {:ok, session} = Designer.start_session("wait: " <> @requirement, sample(), registry)
    Phoenix.PubSub.subscribe(Karakuri.PubSub, Designer.topic(session.id))
    DesignerHelpers.release_agent(session.id, registry)
    assert_receive {:design_ended, id, :completed}, 5_000

    {:ok, session} = Registry.get_session(registry, id)
    measure = Enum.find(session.execution.steps, &(&1.name == "measure"))
    assert is_integer(measure.output.measurement_id)
    assert %{"rx_levels" => [_, _], "statuses" => [_, _]} = session.execution.output

    assert {:ok, name} = Designer.save_workflow(id, nil, registry)

    Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")
    request = ~s({"device": "ipd-#{System.unique_integer([:positive])}", "port": "7"})
    assert :ok = Runner.start(name, %{"request" => request})

    assert_receive {:notify, :workflow_finished, ^name,
                    %{status: :completed, output: %{"rx_levels" => [_, _]}}},
                   5_000

    # the runner stores the final status before it broadcasts
    execution = Runner.last_execution(name)
    assert execution.status == :completed
    assert Enum.all?(execution.steps, &(&1.status == :completed))
    port = Enum.find(execution.steps, &(&1.name == "port"))
    assert port.output.value == "7"
  end
end
