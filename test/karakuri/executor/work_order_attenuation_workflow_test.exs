defmodule Karakuri.Executor.WorkOrderAttenuationWorkflowTest do
  # not async: both stubs are shared with the run's processes
  use ExUnit.Case, async: false

  alias Karakuri.Compiler
  alias Karakuri.Executor

  setup do
    Req.Test.set_req_test_to_shared()
    # requests from http@1 and the mock's callback both go into this app
    Req.Test.stub(Karakuri.Executor.Tool.Http, KarakuriWeb.Endpoint)
    Req.Test.stub(Karakuri.Api.OpticalLevelMeasurements, KarakuriWeb.Endpoint)
    :ok
  end

  test "measures the first port of a device's work order" do
    spec = %{
      "name" => "measure_work_order_port",
      "input" => "hostname",
      "steps" => [
        %{
          "name" => "work_order",
          "tool" => "iplan_work_order@1",
          "input" => %{"hostname" => ["args", "hostname"]}
        },
        %{
          "name" => "port",
          "tool" => "tmf_reader@1",
          "input" => %{"work_order" => ["ref", "work_order", "work_order"], "property" => "port"}
        },
        %{
          "name" => "measure",
          "tool" => "attenuation_composite@1",
          "input" => %{"device" => ["args", "hostname"], "port" => ["ref", "port", "value"]}
        }
      ],
      "output" => ["ref", "measure", "results"]
    }

    assert {:ok, workflow} = Compiler.compile(spec)

    hostname = "ipd-#{System.unique_integer([:positive])}-olt-fh-01"
    execution = Executor.execute(workflow, %{"hostname" => hostname})

    assert execution.status == :completed
    assert [a, b] = execution.output
    assert %{"site_end" => "A", "device" => ^hostname, "port" => "1.1.1"} = a
    assert %{"site_end" => "B", "port" => "1.1.1"} = b
  end
end
