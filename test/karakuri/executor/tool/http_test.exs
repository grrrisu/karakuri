defmodule Karakuri.Executor.Tool.HttpTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Tool.Http

  test "returns the body as a string, also for JSON responses" do
    Req.Test.stub(Http, &Req.Test.json(&1, %{"id" => 1}))

    assert {:ok, %{status: 200, body: ~s({"id":1})}} =
             Http.execute(%{url: "http://service.test/things/1"})
  end

  test "sends a JSON body with the method and named credentials" do
    test_pid = self()

    Req.Test.stub(Http, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      send(
        test_pid,
        {:request, conn.method, Plug.Conn.get_req_header(conn, "authorization"), body}
      )

      Plug.Conn.send_resp(conn, 201, "created")
    end)

    input = %{
      url: "http://service.test/things",
      method: "post",
      body: %{"name" => "a"},
      auth: "oma"
    }

    assert {:ok, %{status: 201, body: "created"}} = Http.execute(input)

    basic = "Basic " <> Base.encode64("karakuri:karakuri")
    assert_received {:request, "POST", [^basic], ~s({"name":"a"})}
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

  test "rejects unknown credentials and methods" do
    assert {:error, "unknown credentials" <> _} =
             Http.execute(%{url: "http://service.test", auth: "nope"})

    assert {:error, "unsupported method" <> _} =
             Http.execute(%{url: "http://service.test", method: "TRACE"})

    assert {:error, "url is required"} = Http.execute(%{method: "GET"})
  end
end
