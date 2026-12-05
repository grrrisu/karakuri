defmodule Karakuri.Executor.Tool.WlaZtdStartTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Tool.Http
  alias Karakuri.Executor.Tool.WlaZtdStart

  test "starts the predeployment in the mock API" do
    Req.Test.stub(Http, KarakuriWeb.Endpoint)

    assert {:ok, %{status: "started", started_at: started_at}} =
             WlaZtdStart.execute(%{hostname: "ipd-01", esn: "ESN-POC-0001"})

    assert {:ok, _at, 0} = DateTime.from_iso8601(started_at)
  end

  test "posts to the wla api, with its credentials" do
    test_pid = self()

    Req.Test.stub(Http, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:request, conn.method, conn.request_path, conn.req_headers, body})
      Req.Test.json(conn, %{"status" => "started", "startedAt" => "2026-12-05T10:00:00.000Z"})
    end)

    assert {:ok, _} = WlaZtdStart.execute(%{hostname: "ipd-01", esn: "ESN-1"})

    assert_receive {:request, "POST", "/wla/cip-routes/provisioning/ztd/ipd-01/start", headers,
                    body}

    assert Jason.decode!(body) == %{
             "sourceSystem" => "access-pfm",
             "resourceItems" => [%{"resourceSerialNumber" => "ESN-1"}]
           }

    assert {"authorization", "Basic " <> _} = List.keyfind(headers, "authorization", 0)
    assert {"content-type", "application/json"} = List.keyfind(headers, "content-type", 0)
  end

  test "a conflict fails the step" do
    Req.Test.stub(Http, KarakuriWeb.Endpoint)

    assert {:error, "HTTP 409: " <> body} =
             WlaZtdStart.execute(%{hostname: "ipd-ztdfail-01", esn: "ESN-1"})

    assert body =~ "ZTD predeployment already running for ipd-ztdfail-01"
  end

  test "an unexpected answer fails the step" do
    Req.Test.stub(Http, &Req.Test.json(&1, %{"ok" => true}))

    assert {:error, "expected a ZTD start with status and startedAt" <> _} =
             WlaZtdStart.execute(%{hostname: "ipd-01", esn: "ESN-1"})
  end

  test "checks its params" do
    assert {:error, "hostname is required"} = WlaZtdStart.execute(%{esn: "ESN-1"})
    assert {:error, "esn is required"} = WlaZtdStart.execute(%{hostname: "ipd-01"})

    assert {:error, "esn must be a string, got a list"} =
             WlaZtdStart.execute(%{hostname: "ipd-01", esn: ["ESN-1"]})

    assert {:error, ~s(invalid hostname "ipd/01")} =
             WlaZtdStart.execute(%{hostname: "ipd/01", esn: "ESN-1"})
  end
end
