defmodule Karakuri.Executor.OmaAttenuationWorkflowTest do
  # not async: both stubs are shared with the run's processes
  use ExUnit.Case, async: false

  alias Karakuri.Executor
  alias Karakuri.Executor.Workflow

  setup do
    Req.Test.set_req_test_to_shared()
    # requests from http@1 and the mock's callback both go into this app
    Req.Test.stub(Karakuri.Executor.Tool.Http, KarakuriWeb.Endpoint)
    Req.Test.stub(Karakuri.Api.OpticalLevelMeasurements, KarakuriWeb.Endpoint)
    :ok
  end

  test "measures a port: request, callback, details" do
    workflow = Workflow.example_oma_attenuation()
    request = ~s({"device": "ipd-504", "port": "2"})

    execution = Executor.execute(workflow, %{"request" => request})

    assert execution.status == :completed
    assert length(execution.steps) == length(workflow.steps)

    steps = Map.new(execution.steps, &{&1.name, &1.output})

    assert Jason.decode!(steps["request_body"].text) == %{
             "optical_level_measurement" => %{
               "access_device" => "ipd-504",
               "access_interface" => "2",
               "callback_url" => "http://localhost:4000/callbacks/oma"
             }
           }

    id = steps["measurement_id"].value

    assert steps["details_url"].text ==
             "http://localhost:4000/api/optical_level_measurements/#{id}"

    assert [[_rx_a, _rx_b], [status_a, status_b]] = execution.output
    assert is_binary(status_a) and is_binary(status_b)
  end
end
