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
          "name" => "within_dates",
          "tool" => "date_window@1",
          "input" => %{
            "from" => ["ref", "work_order", "requested_start_date"],
            "to" => ["ref", "work_order", "requested_completion_date"]
          }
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

    {:ok, workflow} = Compiler.compile(spec)
    %{workflow: workflow}
  end

  test "measures the first port of a device's work order within its dates", %{workflow: workflow} do
    hostname = "ipd-#{System.unique_integer([:positive])}-olt-fh-01"
    execution = Executor.execute(workflow, %{"hostname" => hostname})

    assert execution.status == :completed
    assert [a, b] = execution.output
    assert %{"site_end" => "A", "device" => ^hostname, "port" => "1.1.1"} = a
    assert %{"site_end" => "B", "port" => "1.1.1"} = b
  end

  test "halts at the date check when the work order is overdue", %{workflow: workflow} do
    execution = Executor.execute(workflow, %{"hostname" => "ipd-late-olt-fh-01"})

    assert execution.status == :failed
    assert ["work_order", "within_dates"] = Enum.map(execution.steps, & &1.name)
    assert {:tool_result, "" <> reason} = List.last(execution.steps).error
    assert reason =~ "is after to"
  end
end
