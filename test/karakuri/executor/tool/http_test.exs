defmodule Karakuri.Executor.Tool.HttpTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Tool.Http

  test "returns the body as a string, also for JSON responses" do
    Req.Test.stub(Http, &Req.Test.json(&1, %{"id" => 1}))

    assert {:ok, %{status: 200, body: ~s({"id":1})}} =
             Http.execute(%{url: "http://service.test/things/1"})
  end

  defp capture_requests do
    test_pid = self()

    Req.Test.stub(Http, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      url = "#{conn.scheme}://#{conn.host}:#{conn.port}#{conn.request_path}?#{conn.query_string}"
      auth = Plug.Conn.get_req_header(conn, "authorization")
      send(test_pid, {:request, conn.method, url, auth, body})
      Plug.Conn.send_resp(conn, 201, "created")
    end)
  end

  test "calls a configured api by name, with its base URL and credentials" do
    capture_requests()

    input = %{
      api: "oma",
      path: "/things?kind=a",
      method: "post",
      body: %{"name" => "a"}
    }

    assert {:ok, %{status: 201, body: "created"}} = Http.execute(input)

    %{base_url: base_url} = Application.fetch_env!(:karakuri, :apis)["oma"]
    url = "#{base_url}/things?kind=a"
    basic = "Basic " <> Base.encode64("karakuri:karakuri")
    assert_received {:request, "POST", ^url, [^basic], ~s({"name":"a"})}
  end

  test "sends a plain url without credentials" do
    capture_requests()

    assert {:ok, _} = Http.execute(%{url: "http://service.test/things"})
    assert_received {:request, "GET", "http://service.test:80/things?", [], ""}
  end

  test "sends a string body as is" do
    test_pid = self()

    Req.Test.stub(Http, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:request, Plug.Conn.get_req_header(conn, "content-type"), body})
      Plug.Conn.send_resp(conn, 200, "")
    end)

    assert {:ok, _} =
             Http.execute(%{url: "http://service.test", method: "POST", body: ~s({"a":1})})

    assert_received {:request, ["application/json"], ~s({"a":1})}
  end

  test "a non-2xx status is an error carrying the body" do
    Req.Test.stub(Http, &Plug.Conn.send_resp(&1, 400, ~s({"error_message":"cc is ill-formed"})))

    assert {:error, "HTTP 400: " <> body} = Http.execute(%{url: "http://service.test"})
    assert body =~ "cc is ill-formed"
  end

  test "a transport failure is an error" do
    Req.Test.stub(Http, &Req.Test.transport_error(&1, :econnrefused))

    assert {:error, "request failed: " <> _} = Http.execute(%{url: "http://service.test"})
  end

  test "an unknown api lists the configured ones" do
    assert {:error, ~s|unknown api "nope" (configured: iplan, oma, wla)|} =
             Http.execute(%{api: "nope", path: "/things"})
  end

  test "takes either url, or api and path" do
    message = "give either url, or api and path"

    assert {:error, ^message} = Http.execute(%{method: "GET"})
    assert {:error, ^message} = Http.execute(%{api: "oma"})
    assert {:error, ^message} = Http.execute(%{path: "/things"})
    assert {:error, ^message} = Http.execute(%{url: "http://service.test", api: "oma"})

    assert {:error, ^message} =
             Http.execute(%{url: "http://service.test", api: "oma", path: "/things"})

    assert {:error, ~s|path must start with "/"| <> _} =
             Http.execute(%{api: "oma", path: "things"})
  end

  test "rejects unsupported methods" do
    assert {:error, "unsupported method" <> _} =
             Http.execute(%{url: "http://service.test", method: "TRACE"})
  end
end
