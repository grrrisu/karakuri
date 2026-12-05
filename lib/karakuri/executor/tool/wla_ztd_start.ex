defmodule Karakuri.Executor.Tool.WlaZtdStart do
  @moduledoc """
  Starts the ZTD predeployment of a device through WLA, with the `http@1` tool
  on the API configured as `"wla"`. Synchronous: WLA answers when it has
  started, there is no callback.

  `esn` is the device's serial number, sent as the one resource item.
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Tool
  alias Karakuri.Executor.Tool.Params

  @api "wla"
  @source_system "access-pfm"

  @impl true
  def execute(input) do
    with {:ok, hostname} <- Params.hostname(input, :hostname),
         {:ok, esn} <- Params.string(input, :esn),
         {:ok, %{body: body}} <-
           Tool.Http.execute(%{
             api: @api,
             method: "POST",
             path: "/cip-routes/provisioning/ztd/#{hostname}/start",
             body: %{
               "sourceSystem" => @source_system,
               "resourceItems" => [%{"resourceSerialNumber" => esn}]
             }
           }) do
      case Jason.decode(body) do
        {:ok, %{"status" => status, "startedAt" => started_at}} ->
          {:ok, %{status: status, started_at: started_at}}

        _ ->
          {:error, "expected a ZTD start with status and startedAt, got: #{body}"}
      end
    end
  end
end
