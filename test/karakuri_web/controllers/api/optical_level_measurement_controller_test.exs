defmodule KarakuriWeb.Api.OpticalLevelMeasurementControllerTest do
  # not async: the callback runs in another process and reads a shared Req.Test stub
  use KarakuriWeb.ConnCase, async: false

  alias Karakuri.Api.OpticalLevelMeasurements

  setup :set_req_test_to_shared

  setup %{conn: conn} do
    test_pid = self()

    Req.Test.stub(OpticalLevelMeasurements, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:callback, conn.request_path, Jason.decode!(body)})
      Req.Test.json(conn, %{})
    end)

    {:ok, conn: authorized(conn)}
  end

  defp set_req_test_to_shared(context), do: Req.Test.set_req_test_to_shared(context)

  defp authorized(conn) do
    put_req_header(
      conn,
      "authorization",
      Plug.BasicAuth.encode_basic_auth("karakuri", "karakuri")
    )
  end

  defp request(attrs) do
    Map.merge(
      %{
        "cc" => 4711,
        "access_device" => "zhh-ag-01-#{System.unique_integer([:positive])}",
        "access_interface" => "1/1/3",
        "callback_url" => "http://caller.test/oma/callback"
      },
      attrs
    )
  end

  test "requests a measurement, calls back, then shows the results", %{conn: conn} do
    body = request(%{"user_id" => "taadiale"})

    conn = post(conn, ~p"/api/optical_level_measurements", optical_level_measurement: body)
    assert %{"optical_level_measurement_id" => id} = json_response(conn, 200)

    assert_receive {:callback, "/oma/callback", %{"optical_level_measurement_id" => ^id}}

    conn = get(authorized(build_conn()), ~p"/api/optical_level_measurements/#{id}")
    assert %{"optical_level_measurement" => measurement} = json_response(conn, 200)

    assert %{
             "id" => ^id,
             "aasm_state" => "finished",
             "cc" => 4711,
             "user_id" => "taadiale",
             "callback_url" => "http://caller.test/oma/callback",
             "optical_level_results" => [site_a, site_b]
           } = measurement

    assert %{"site_end" => "A", "port" => "1/1/3", "tx" => [_], "rx" => [_]} = site_a
    assert site_a["device"] == body["access_device"]
    assert %{"site_end" => "B"} = site_b
  end

  test "accepts cc without access_interface", %{conn: conn} do
    body = request(%{}) |> Map.delete("access_interface")

    conn = post(conn, ~p"/api/optical_level_measurements", optical_level_measurement: body)
    assert %{"optical_level_measurement_id" => id} = json_response(conn, 200)
    assert_receive {:callback, _path, %{"optical_level_measurement_id" => ^id}}
  end

  test "rejects a request without callback_url", %{conn: conn} do
    body = request(%{}) |> Map.delete("callback_url")

    conn = post(conn, ~p"/api/optical_level_measurements", optical_level_measurement: body)
    assert %{"error_message" => "callback_url is required"} = json_response(conn, 400)
  end

  test "rejects an ill-formed cc", %{conn: conn} do
    body = request(%{"cc" => "47x11"})

    conn = post(conn, ~p"/api/optical_level_measurements", optical_level_measurement: body)
    assert %{"error_message" => "cc is ill-formed"} = json_response(conn, 400)
  end

  test "rejects a request with neither cc nor access_interface", %{conn: conn} do
    body = request(%{}) |> Map.drop(["cc", "access_interface"])

    conn = post(conn, ~p"/api/optical_level_measurements", optical_level_measurement: body)

    assert %{"error_message" => "either cc or access_interface is required"} =
             json_response(conn, 400)
  end

  test "rejects a second measurement on a port that is still running", %{conn: conn} do
    config = Application.get_env(:karakuri, OpticalLevelMeasurements)

    Application.put_env(
      :karakuri,
      OpticalLevelMeasurements,
      Keyword.put(config, :callback_delay, 300)
    )

    on_exit(fn -> Application.put_env(:karakuri, OpticalLevelMeasurements, config) end)

    body = request(%{})

    first = post(conn, ~p"/api/optical_level_measurements", optical_level_measurement: body)
    assert %{"optical_level_measurement_id" => id} = json_response(first, 200)

    second = post(conn, ~p"/api/optical_level_measurements", optical_level_measurement: body)

    assert %{"error_message" => "a measurement is already running" <> _} =
             json_response(second, 400)

    conn = get(conn, ~p"/api/optical_level_measurements/#{id}")

    assert %{
             "optical_level_measurement" => %{
               "aasm_state" => "running",
               "optical_level_results" => []
             }
           } =
             json_response(conn, 200)

    assert_receive {:callback, _path, %{"optical_level_measurement_id" => ^id}}, 2000
  end

  test "returns 404 for an unknown measurement", %{conn: conn} do
    assert %{"error_message" => _} =
             conn |> get(~p"/api/optical_level_measurements/999999999") |> json_response(404)

    assert %{"error_message" => _} =
             conn |> get(~p"/api/optical_level_measurements/abc") |> json_response(404)
  end

  test "requires basic auth" do
    conn =
      post(build_conn(), ~p"/api/optical_level_measurements",
        optical_level_measurement: request(%{})
      )

    assert response(conn, 401)
  end
end
