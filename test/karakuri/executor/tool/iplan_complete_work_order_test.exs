defmodule Karakuri.Executor.Tool.IplanCompleteWorkOrderTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Tool.Http
  alias Karakuri.Executor.Tool.IplanCompleteWorkOrder

  test "completes the work order in the mock API" do
    Req.Test.stub(Http, KarakuriWeb.Endpoint)

    assert {:ok, %{id: "WO-ipd-01", state: "completed"}} =
             IplanCompleteWorkOrder.execute(%{id: "WO-ipd-01"})
  end

  test "patches the work order on the iplan api, with its credentials" do
    test_pid = self()

    Req.Test.stub(Http, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:request, conn.method, conn.request_path, conn.req_headers, body})
      Req.Test.json(conn, %{"id" => "WO-1", "state" => "completed"})
    end)

    assert {:ok, %{id: "WO-1", state: "completed"}} =
             IplanCompleteWorkOrder.execute(%{id: "WO-1"})

    assert_receive {:request, "PATCH", "/api/tmf-api/workOrderManagement/v5/workOrder/WO-1",
                    headers, ~s({"state":"completed"})}

    assert {"authorization", "Basic " <> _} = List.keyfind(headers, "authorization", 0)
  end

  test "the id is encoded into the path" do
    test_pid = self()

    Req.Test.stub(Http, fn conn ->
      send(test_pid, {:path, conn.request_path})
      Req.Test.json(conn, %{"id" => "a/b", "state" => "completed"})
    end)

    assert {:ok, _} = IplanCompleteWorkOrder.execute(%{id: "a/b"})
    assert_receive {:path, "/api/tmf-api/workOrderManagement/v5/workOrder/a%2Fb"}
  end

  test "a work order that isn't inProgress fails the step" do
    Req.Test.stub(Http, KarakuriWeb.Endpoint)

    assert {:error, "HTTP 409: " <> body} =
             IplanCompleteWorkOrder.execute(%{id: "WO-ipd-done-01"})

    assert body =~ "expected inProgress"
  end

  test "checks its params and the answer" do
    assert {:error, "id is required"} = IplanCompleteWorkOrder.execute(%{})

    assert {:error, "id must be a string, got an integer"} =
             IplanCompleteWorkOrder.execute(%{id: 1})

    Req.Test.stub(Http, &Req.Test.json(&1, []))

    assert {:error, "expected a work order with id and state" <> _} =
             IplanCompleteWorkOrder.execute(%{id: "WO-1"})
  end
end
