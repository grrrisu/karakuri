defmodule Karakuri.Executor.Tool.AttenuationElixir do
  @moduledoc """
  Optical level measurement of one port through the OMA Attenuation API,
  written as Elixir that calls the `http@1`, `json@1` and `callback@1` tools.
  Same input and output as `Tool.AttenuationComposite`, so the two can be
  compared side by side. Calls the API configured as `"oma"`.
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Apis
  alias Karakuri.Executor.Tool
  alias Karakuri.Executor.Tool.Params

  @api "oma"
  @path "/optical_level_measurements"

  # Decision 8: the agent sees the composite tool only; both run hand-built workflows.
  @impl true
  def definition do
    "attenuation_elixir@1"
    |> Tool.AttenuationContract.definition("Written in Elixir.")
    |> Map.put(:designer?, false)
  end

  @impl true
  def execute(input) do
    with {:ok, device} <- Params.string(input, :device),
         {:ok, port} <- Params.string(input, :port) do
      measure(device, port)
    end
  end

  defp measure(device, port) do
    timeout = Application.fetch_env!(:karakuri, :attenuation)[:timeout]
    callback_key = "attenuation-#{System.unique_integer([:positive])}"

    request = %{
      optical_level_measurement: %{
        access_device: device,
        access_interface: port,
        callback_url: Apis.callback_url(callback_key)
      }
    }

    with {:ok, %{body: started}} <-
           step(
             "start",
             Tool.Http.execute(%{method: "POST", api: @api, path: @path, body: request})
           ),
         {:ok, %{value: id}} <-
           step(
             "measurement_id",
             Tool.Json.execute(%{json: started, paths: "optical_level_measurement_id"})
           ),
         {:ok, _callback} <-
           step("done", Tool.Callback.execute(%{key: callback_key, timeout: timeout})),
         {:ok, %{body: details}} <-
           step("details", Tool.Http.execute(%{api: @api, path: "#{@path}/#{id}"})),
         {:ok, %{value: results}} <-
           step(
             "results",
             Tool.Json.execute(%{
               json: details,
               paths: "optical_level_measurement.optical_level_results"
             })
           ) do
      {:ok,
       %{
         measurement_id: id,
         results: results,
         rx: Enum.map(results, &List.first(&1["rx"])),
         status_messages: Enum.map(results, & &1["status_message"])
       }}
    end
  end

  defp step(_name, {:ok, output}), do: {:ok, output}
  defp step(name, {:error, reason}), do: {:error, "#{name}: #{reason}"}
end
