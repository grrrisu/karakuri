defmodule Karakuri.Executor.Tool.IplanWorkOrderTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Tool.Http
  alias Karakuri.Executor.Tool.IplanWorkOrder

  test "finds the work order of a hostname in the mock API" do
    Req.Test.stub(Http, KarakuriWeb.Endpoint)

    assert {:ok, %{work_order: work_order, id: "WO-ipd-01", state: "inProgress"} = output} =
             IplanWorkOrder.execute(%{hostname: "ipd-01"})

    assert %{"category" => "CREATE_FANO", "workOrderItem" => [_ | _]} = work_order
    assert output.requested_start_date == work_order["requestedStartDate"]
    assert output.requested_completion_date == work_order["requestedCompletionDate"]
    assert {:ok, _start, 0} = DateTime.from_iso8601(output.requested_start_date)
  end

  test "sends the filter IPlan uses to the iplan api, with its credentials" do
    test_pid = self()

    Req.Test.stub(Http, fn conn ->
      conn = Plug.Conn.fetch_query_params(conn)
      send(test_pid, {:request, conn.request_path, conn.query_params, conn.req_headers})
      Req.Test.json(conn, [%{"id" => "WO-1", "state" => "inProgress"}])
    end)

    assert {:ok, %{id: "WO-1"}} = IplanWorkOrder.execute(%{hostname: "ipd-01"})

    assert_receive {:request, "/api/tmf-api/workOrderManagement/v5/workOrder", params, headers}

    assert params == %{
             "filter" =>
               ~s/exists($.workOrderItem[*].work.workCharacteristic ? (@.name == "Hostname" && @.value == "ipd-01")) && $.state == "inProgress"/,
             "category" => "CREATE_FANO"
           }

    assert {"authorization", "Basic " <> _} = List.keyfind(headers, "authorization", 0)
  end

  test "fails when no work order or several match" do
    Req.Test.stub(Http, &Req.Test.json(&1, []))
    assert {:error, "no work order for ipd-01"} = IplanWorkOrder.execute(%{hostname: "ipd-01"})

    Req.Test.stub(Http, &Req.Test.json(&1, [%{"id" => "WO-1"}, %{"id" => "WO-2"}]))

    assert {:error, "2 work orders for ipd-01, expected one"} =
             IplanWorkOrder.execute(%{hostname: "ipd-01"})
  end

  test "passes the API's errors on" do
    Req.Test.stub(Http, &Plug.Conn.send_resp(&1, 500, "down"))
    assert {:error, "HTTP 500: down"} = IplanWorkOrder.execute(%{hostname: "ipd-01"})

    Req.Test.stub(Http, &Req.Test.json(&1, %{"id" => "WO-1"}))

    assert {:error, "expected a JSON array of work orders"} =
             IplanWorkOrder.execute(%{hostname: "ipd-01"})
  end

  test "refuses a hostname that could break out of the filter" do
    assert {:error, "invalid hostname" <> _} =
             IplanWorkOrder.execute(%{hostname: ~s/x") || (true/})

    assert {:error, "hostname must not be empty"} = IplanWorkOrder.execute(%{hostname: ""})
    assert {:error, "hostname is required"} = IplanWorkOrder.execute(%{})

    assert {:error, "hostname must be a string, got a list"} =
             IplanWorkOrder.execute(%{hostname: ["ipd-01"]})
  end
end
