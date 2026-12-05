defmodule Karakuri.Executor.Tool.IplanWorkOrder do
  @moduledoc """
  Finds the `CREATE_FANO` work order of a hostname through the IPlan Work
  Order API (Swisscom WOM, TMF697), with the `http@1` tool on the API
  configured as `"iplan"`.

  Sends the filter IPlan uses: the work order whose work has a `Hostname`
  characteristic with this value and that is `inProgress`. Exactly one must
  match; none or several is an error.
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Tool
  alias Karakuri.Executor.Tool.Params

  @api "iplan"
  @path "/tmf-api/workOrderManagement/v5/workOrder"
  @category "CREATE_FANO"

  # the hostname is quoted into the filter, so a quote must not get in
  @hostname ~r/^[A-Za-z0-9._-]+$/

  @impl true
  def execute(input) do
    with {:ok, hostname} <- Params.string(input, :hostname),
         :ok <- check_hostname(hostname),
         {:ok, %{body: body}} <- Tool.Http.execute(%{api: @api, path: path(hostname)}),
         {:ok, work_orders} <- decode(body) do
      case work_orders do
        [work_order] ->
          {:ok,
           %{
             work_order: work_order,
             id: work_order["id"],
             state: work_order["state"],
             requested_start_date: work_order["requestedStartDate"],
             requested_completion_date: work_order["requestedCompletionDate"]
           }}

        [] ->
          {:error, "no work order for #{hostname}"}

        work_orders ->
          {:error, "#{length(work_orders)} work orders for #{hostname}, expected one"}
      end
    end
  end

  defp check_hostname(hostname) do
    if Regex.match?(@hostname, hostname),
      do: :ok,
      else: {:error, "invalid hostname #{inspect(hostname)}"}
  end

  defp path(hostname) do
    filter =
      ~s/exists($.workOrderItem[*].work.workCharacteristic ? (@.name == "Hostname" && @.value == "#{hostname}")) && $.state == "inProgress"/

    "#{@path}?" <> URI.encode_query(filter: filter, category: @category)
  end

  defp decode(body) do
    case Jason.decode(body) do
      {:ok, work_orders} when is_list(work_orders) -> {:ok, work_orders}
      _ -> {:error, "expected a JSON array of work orders"}
    end
  end
end
