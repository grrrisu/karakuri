defmodule Karakuri.Executor.Tool.IplanWorkOrder do
  @moduledoc """
  Finds the `CREATE_FANO` work order of a hostname through the IPlan Work
  Order API (Swisscom WOM, TMF697), with the `http@1` tool.

  Sends the filter IPlan uses: the work order whose work has a `Hostname`
  characteristic with this value, unless it is cancelled. Exactly one must
  match; none or several is an error.

  Config: `config :karakuri, :iplan, api_url: ..., auth: <credentials name>`.
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Tool

  @path "/tmf-api/workOrderManagement/v5/workOrder"
  @category "CREATE_FANO"

  # the hostname is quoted into the filter, so a quote must not get in
  @hostname ~r/^[A-Za-z0-9._-]+$/

  @impl true
  def execute(%{hostname: hostname}) when is_binary(hostname) do
    config = Application.fetch_env!(:karakuri, :iplan)

    with :ok <- check_hostname(hostname),
         {:ok, %{body: body}} <-
           Tool.Http.execute(%{url: url(config[:api_url], hostname), auth: config[:auth]}),
         {:ok, work_orders} <- decode(body) do
      case work_orders do
        [work_order] ->
          {:ok, %{work_order: work_order, id: work_order["id"], state: work_order["state"]}}

        [] ->
          {:error, "no work order for #{hostname}"}

        work_orders ->
          {:error, "#{length(work_orders)} work orders for #{hostname}, expected one"}
      end
    end
  end

  def execute(_input), do: {:error, "hostname is required"}

  defp check_hostname(hostname) do
    if Regex.match?(@hostname, hostname),
      do: :ok,
      else: {:error, "invalid hostname #{inspect(hostname)}"}
  end

  defp url(api_url, hostname) do
    filter =
      ~s/exists($.workOrderItem[*].work.workCharacteristic ? (@.name == "Hostname" && @.value == "#{hostname}")) && $.state != "cancelled"/

    "#{api_url}#{@path}?" <> URI.encode_query(filter: filter, category: @category)
  end

  defp decode(body) do
    case Jason.decode(body) do
      {:ok, work_orders} when is_list(work_orders) -> {:ok, work_orders}
      _ -> {:error, "expected a JSON array of work orders"}
    end
  end
end
