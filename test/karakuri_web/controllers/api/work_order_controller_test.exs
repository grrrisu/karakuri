defmodule KarakuriWeb.Api.WorkOrderControllerTest do
  use KarakuriWeb.ConnCase, async: true

  setup %{conn: conn} do
    {:ok, conn: authorized(conn)}
  end

  defp authorized(conn) do
    put_req_header(
      conn,
      "authorization",
      Plug.BasicAuth.encode_basic_auth("karakuri", "karakuri")
    )
  end

  # the query IPlan sends
  defp query(hostname) do
    [
      filter:
        ~s/exists($.workOrderItem[*].work.workCharacteristic ? (@.name == "Hostname" && @.value == "#{hostname}")) && $.state != "cancelled"/,
      category: "CREATE_FANO"
    ]
  end

  test "finds the work order of a hostname", %{conn: conn} do
    hostname = "zhh-ag-01"

    conn = get(conn, ~p"/api/tmf-api/workOrderManagement/v5/workOrder?#{query(hostname)}")

    assert [work_order] = json_response(conn, 200)
    assert get_resp_header(conn, "x-total-count") == ["1"]
    assert get_resp_header(conn, "x-result-count") == ["1"]

    assert %{
             "@type" => "WorkOrder",
             "id" => "WO-zhh-ag-01",
             "category" => "CREATE_FANO",
             "state" => "inProgress",
             "workOrderItem" => [%{"work" => %{"workCharacteristic" => characteristics}} | _]
           } = work_order

    assert %{"value" => ^hostname} = Enum.find(characteristics, &(&1["name"] == "Hostname"))
  end

  test "refuses an unsupported filter", %{conn: conn} do
    conn =
      get(
        conn,
        ~p"/api/tmf-api/workOrderManagement/v5/workOrder?#{[filter: ~s/$.state != "cancelled"/]}"
      )

    assert %{"@type" => "Error", "code" => "400", "message" => "unsupported filter" <> _} =
             json_response(conn, 400)
  end

  describe "PATCH" do
    test "completes the work order", %{conn: conn} do
      conn =
        patch(conn, ~p"/api/tmf-api/workOrderManagement/v5/workOrder/WO-zhh-ag-01", %{
          "state" => "completed"
        })

      assert %{"id" => "WO-zhh-ag-01", "state" => "completed", "@type" => "WorkOrder"} =
               json_response(conn, 200)
    end

    test "an unknown id gives 404", %{conn: conn} do
      conn =
        patch(conn, ~p"/api/tmf-api/workOrderManagement/v5/workOrder/17", %{
          "state" => "completed"
        })

      assert %{"code" => "404", "reason" => "Not Found", "@type" => "Error"} =
               json_response(conn, 404)
    end

    test "another state gives 400", %{conn: conn} do
      conn =
        patch(conn, ~p"/api/tmf-api/workOrderManagement/v5/workOrder/WO-zhh-ag-01", %{
          "state" => "cancelled"
        })

      assert %{"code" => "400", "message" => "only state completed is supported"} =
               json_response(conn, 400)
    end

    test "a completed work order gives 409", %{conn: conn} do
      conn =
        patch(conn, ~p"/api/tmf-api/workOrderManagement/v5/workOrder/WO-ipd-done-01", %{
          "state" => "completed"
        })

      assert %{"code" => "409", "message" => "work order is completed, expected inProgress"} =
               json_response(conn, 409)
    end
  end

  test "requires basic auth" do
    conn =
      get(build_conn(), ~p"/api/tmf-api/workOrderManagement/v5/workOrder?#{query("zhh-ag-01")}")

    assert response(conn, 401)
  end
end
