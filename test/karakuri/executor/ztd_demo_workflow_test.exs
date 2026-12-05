defmodule Karakuri.Executor.ZtdDemoWorkflowTest do
  # Demo 3, compiled and run by the executor alone. Not async: the stubs are
  # shared with the run's processes.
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

  defp step(name, tool, input), do: %{"name" => name, "tool" => tool, "input" => input}

  defp hostname(kind \\ ""),
    do: "ipd-#{kind}#{System.unique_integer([:positive])}-olt-fh-01"

  defp run(spec, hostname) do
    {:ok, workflow} = Compiler.compile(spec)
    Executor.execute(workflow, %{"hostname" => hostname})
  end

  describe "the demo 3 workflow" do
    setup do
      spec = %{
        "name" => "ztd_predeployment",
        "input" => "hostname",
        "steps" => [
          step("work_order", "iplan_work_order@1", %{"hostname" => ["args", "hostname"]}),
          step("within_dates", "date_window@1", %{
            "from" => ["ref", "work_order", "requested_start_date"],
            "to" => ["ref", "work_order", "requested_completion_date"]
          }),
          step("ztd", "wla_ztd_start@1", %{
            "hostname" => ["args", "hostname"],
            "esn" => "ESN-POC-0001"
          }),
          step("port", "tmf_reader@1", %{
            "work_order" => ["ref", "work_order", "work_order"],
            "property" => "port"
          }),
          step("measure", "attenuation_composite@1", %{
            "device" => ["args", "hostname"],
            "port" => ["ref", "port", "value"]
          }),
          step("complete", "iplan_complete_work_order@1", %{"id" => ["ref", "work_order", "id"]})
        ],
        "output" => ["ref", "measure", "results"]
      }

      %{spec: spec}
    end

    test "completes for a hostname whose work order is due", %{spec: spec} do
      hostname = hostname()
      execution = run(spec, hostname)

      assert execution.status == :completed

      assert [%{"site_end" => "A", "device" => ^hostname, "port" => "1.1.1"}, _] =
               execution.output

      outputs = Map.new(execution.steps, &{&1.name, &1.output})
      assert %{status: "started"} = outputs["ztd"]
      assert outputs["complete"] == %{id: "WO-#{hostname}", state: "completed"}
    end

    test "halts at the date check when the work order is overdue; ZTD never starts", %{
      spec: spec
    } do
      execution = run(spec, hostname("late-"))

      assert execution.status == :failed
      assert ["work_order", "within_dates"] = Enum.map(execution.steps, & &1.name)
      assert {:tool_result, "" <> reason} = List.last(execution.steps).error
      assert reason =~ "is after to"
    end

    test "halts at ZTD when WLA refuses; nothing is measured", %{spec: spec} do
      execution = run(spec, hostname("ztdfail-"))

      assert execution.status == :failed
      assert ["work_order", "within_dates", "ztd"] = Enum.map(execution.steps, & &1.name)
      assert {:tool_result, "HTTP 409: " <> _} = List.last(execution.steps).error
    end

    test "halts at the work order when it is already completed", %{spec: spec} do
      execution = run(spec, hostname("done-"))

      assert execution.status == :failed
      assert ["work_order"] = Enum.map(execution.steps, & &1.name)
      assert {:tool_result, "no work order for " <> _} = List.last(execution.steps).error
    end
  end

  describe "the same calls with generic tools" do
    test "ZTD start: a url-encoded path and a literal body" do
      spec = %{
        "name" => "ztd_generic",
        "input" => "hostname",
        "steps" => [
          step("path", "template@1", %{
            "template" => "/cip-routes/provisioning/ztd/{a}/start",
            "encoding" => "url",
            "a" => ["args", "hostname"]
          }),
          step("start", "http@1", %{
            "api" => "wla",
            "method" => "POST",
            "path" => ["ref", "path", "text"],
            "body" => %{
              "sourceSystem" => "access-pfm",
              "resourceItems" => [%{"resourceSerialNumber" => "ESN-POC-0001"}]
            }
          }),
          step("status", "json@1", %{"json" => ["ref", "start", "body"], "paths" => "status"})
        ],
        "output" => ["ref", "status", "value"]
      }

      execution = run(spec, hostname())

      assert execution.status == :completed
      assert execution.output == "started"
    end

    test "completion: a PATCH with a literal body" do
      spec = %{
        "name" => "complete_generic",
        "input" => "hostname",
        "steps" => [
          step("work_order", "iplan_work_order@1", %{"hostname" => ["args", "hostname"]}),
          step("path", "template@1", %{
            "template" => "/tmf-api/workOrderManagement/v5/workOrder/{a}",
            "encoding" => "url",
            "a" => ["ref", "work_order", "id"]
          }),
          step("complete", "http@1", %{
            "api" => "iplan",
            "method" => "PATCH",
            "path" => ["ref", "path", "text"],
            "body" => %{"state" => "completed"}
          }),
          step("state", "json@1", %{"json" => ["ref", "complete", "body"], "paths" => "state"})
        ],
        "output" => ["ref", "state", "value"]
      }

      execution = run(spec, hostname())

      assert execution.status == :completed
      assert execution.output == "completed"
    end
  end
end
