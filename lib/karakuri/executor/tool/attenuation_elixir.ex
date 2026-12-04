defmodule Karakuri.Executor.Tool.AttenuationElixir do
  @moduledoc """
  Optical level measurement of one port through the OMA Attenuation API,
  written as Elixir that calls the `http@1`, `json@1` and `callback@1` tools.
  Same input and output as `Tool.AttenuationComposite`, so the two can be
  compared side by side.
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Tool

  @impl true
  def execute(%{device: device, port: port})
      when is_binary(device) and device != "" and is_binary(port) and port != "" do
    config = Application.fetch_env!(:karakuri, :attenuation)
    measurements_url = "#{config[:api_url]}/optical_level_measurements"
    callback_key = "attenuation-#{System.unique_integer([:positive])}"

    request = %{
      optical_level_measurement: %{
        access_device: device,
        access_interface: port,
        callback_url: "#{config[:callback_url]}/#{callback_key}"
      }
    }

    with {:ok, %{body: started}} <-
           step(
             "start",
             Tool.Http.execute(%{
               method: "POST",
               url: measurements_url,
               body: request,
               auth: config[:auth]
             })
           ),
         {:ok, %{value: id}} <-
           step(
             "measurement_id",
             Tool.Json.execute(%{json: started, paths: "optical_level_measurement_id"})
           ),
         {:ok, _callback} <-
           step("done", Tool.Callback.execute(%{key: callback_key, timeout: config[:timeout]})),
         {:ok, %{body: details}} <-
           step(
             "details",
             Tool.Http.execute(%{url: "#{measurements_url}/#{id}", auth: config[:auth]})
           ),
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

  def execute(_input), do: {:error, "device and port are required"}

  defp step(_name, {:ok, output}), do: {:ok, output}
  defp step(name, {:error, reason}), do: {:error, "#{name}: #{reason}"}
end
