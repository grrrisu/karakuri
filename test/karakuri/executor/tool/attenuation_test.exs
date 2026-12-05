defmodule Karakuri.Executor.Tool.AttenuationTest do
  # not async: stubs are shared with the run's processes, and one test changes app config
  use ExUnit.Case, async: false

  alias Karakuri.Executor
  alias Karakuri.Executor.Workflow
  alias Karakuri.Executor.Tool.AttenuationComposite
  alias Karakuri.Executor.Tool.AttenuationElixir

  setup do
    Req.Test.set_req_test_to_shared()
    # requests from http@1 and the mock's callback both go into this app
    Req.Test.stub(Karakuri.Executor.Tool.Http, KarakuriWeb.Endpoint)
    Req.Test.stub(Karakuri.Api.OpticalLevelMeasurements, KarakuriWeb.Endpoint)
    :ok
  end

  for {tool, example} <- [
        {AttenuationComposite, :example_oma_attenuation_composite},
        {AttenuationElixir, :example_oma_attenuation_elixir}
      ] do
    describe inspect(tool) do
      test "measures both site ends of a port" do
        device = "ipd-#{System.unique_integer([:positive])}"

        assert {:ok, output} = unquote(tool).execute(%{device: device, port: "2"})

        assert %{measurement_id: id, results: [a, b], rx: [_, _], status_messages: [_, _]} =
                 output

        assert is_integer(id)
        assert %{"site_end" => "A", "device" => ^device, "port" => "2"} = a
        assert %{"site_end" => "B"} = b
        assert output.rx == [hd(a["rx"]), hd(b["rx"])]
        assert output.status_messages == [a["status_message"], b["status_message"]]
      end

      test "runs as one step of the seeded example" do
        workflow = apply(Workflow, unquote(example), [])
        request = ~s({"device": "ipd-#{System.unique_integer([:positive])}", "port": "2"})

        execution = Executor.execute(workflow, %{"request" => request})

        assert execution.status == :completed
        assert Enum.map(execution.steps, & &1.name) == ["device", "port", "measure"]

        assert %{"rx_levels" => [_, _], "statuses" => [_, _], "measurement_id" => _} =
                 execution.output
      end

      test "fails the step when the API rejects the request" do
        Req.Test.stub(Karakuri.Executor.Tool.Http, &Plug.Conn.send_resp(&1, 400, "nope"))

        assert {:error, "start: HTTP 400: nope"} =
                 unquote(tool).execute(%{device: "ipd-504", port: "2"})
      end

      test "fails the step when the callback doesn't come" do
        Req.Test.stub(Karakuri.Api.OpticalLevelMeasurements, &Plug.Conn.send_resp(&1, 204, ""))
        config = Application.fetch_env!(:karakuri, :attenuation)
        Application.put_env(:karakuri, :attenuation, Keyword.put(config, :timeout, 50))
        on_exit(fn -> Application.put_env(:karakuri, :attenuation, config) end)

        device = "ipd-#{System.unique_integer([:positive])}"

        assert {:error, "done: no callback for attenuation-" <> _} =
                 unquote(tool).execute(%{device: device, port: "2"})
      end

      test "names the param that is wrong and what it got" do
        assert {:error, "port is required"} = unquote(tool).execute(%{device: "ipd-504"})

        assert {:error, "port must be a string, got a list"} =
                 unquote(tool).execute(%{device: "ipd-504", port: ["ipd-504", "2"]})

        assert {:error, "device must not be empty"} =
                 unquote(tool).execute(%{device: "", port: "2"})
      end
    end
  end
end
