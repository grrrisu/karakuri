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

  @impl true
  def definition do
    %{
      key: "iplan_work_order@1",
      deterministic?: false,
      side_effects?: false,
      description:
        "Finds the CREATE_FANO work order of a device through the IPlan Work Order API (TMF697). Exactly one inProgress work order must exist for the hostname.",
      input: [
        hostname: [
          type: :string,
          required: true,
          doc: "Hostname of the device, e.g. \"ipd-mus999-olt-fh-01\"."
        ]
      ],
      output: %{
        work_order: [type: :map, doc: "The TMF697 work order. Read it with tmf_reader@1."],
        id: [type: :string, doc: "Id of the work order."],
        state: [type: :string, doc: "State of the work order, always \"inProgress\"."],
        requested_start_date: [
          type: :string,
          doc: "Requested start, ISO 8601, e.g. \"2026-07-01T08:00:00.000Z\"."
        ],
        requested_completion_date: [type: :string, doc: "Requested completion, ISO 8601."]
      },
      example: %{
        name: "work_order",
        tool: "iplan_work_order@1",
        input: %{hostname: ["args", "hostname"]}
      }
    }
  end

  @impl true
  def execute(input) do
    with {:ok, hostname} <- Params.hostname(input, :hostname),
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
