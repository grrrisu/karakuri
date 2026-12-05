defmodule KarakuriWeb.Api.WlaControllerTest do
  use KarakuriWeb.ConnCase, async: true

  @body %{
    "sourceSystem" => "access-pfm",
    "resourceItems" => [%{"resourceSerialNumber" => "ESN-POC-0001"}]
  }

  setup %{conn: conn} do
    {:ok,
     conn:
       put_req_header(
         conn,
         "authorization",
         Plug.BasicAuth.encode_basic_auth("karakuri", "karakuri")
       )}
  end

  test "starts the ZTD predeployment", %{conn: conn} do
    conn = post(conn, ~p"/wla/cip-routes/provisioning/ztd/ipd-01/start", @body)

    assert %{
             "hostname" => "ipd-01",
             "status" => "started",
             "sourceSystem" => "access-pfm",
             "resourceSerialNumbers" => ["ESN-POC-0001"],
             "startedAt" => started_at
           } = json_response(conn, 200)

    assert {:ok, _at, 0} = DateTime.from_iso8601(started_at)
  end

  test "refuses each invalid part of the request with 400", %{conn: conn} do
    for {hostname, body, message} <- [
          {"ipd-01", Map.delete(@body, "sourceSystem"), "sourceSystem must be"},
          {"ipd-01", %{@body | "resourceItems" => []}, "resourceItems must be"},
          {"ipd-01", %{@body | "resourceItems" => [%{}]}, "every resourceItem needs"},
          {"ipd%2001", @body, "invalid hostname"}
        ] do
      conn = post(conn, "/wla/cip-routes/provisioning/ztd/#{hostname}/start", body)

      assert %{"code" => "400", "reason" => "Bad Request", "message" => text} =
               json_response(conn, 400)

      assert String.starts_with?(text, message)
    end
  end

  test "a -ztdfail- hostname gives 409", %{conn: conn} do
    conn = post(conn, ~p"/wla/cip-routes/provisioning/ztd/ipd-ztdfail-01/start", @body)

    assert %{
             "code" => "409",
             "message" => "ZTD predeployment already running for ipd-ztdfail-01"
           } = json_response(conn, 409)
  end

  test "requires basic auth" do
    conn = post(build_conn(), ~p"/wla/cip-routes/provisioning/ztd/ipd-01/start", @body)
    assert response(conn, 401)
  end
end
