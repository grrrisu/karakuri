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

  test "requires basic auth" do
    conn =
      get(build_conn(), ~p"/api/tmf-api/workOrderManagement/v5/workOrder?#{query("zhh-ag-01")}")

    assert response(conn, 401)
  end
end
