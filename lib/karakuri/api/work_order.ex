defmodule Karakuri.Api.WorkOrder do
  @moduledoc """
  Mock of the IPlan Work Order API (Swisscom WOM, TMF697 v5): lists the work
  orders whose work has a given `Hostname` characteristic.

  Only the filter IPlan sends is understood:

      exists($.workOrderItem[*].work.workCharacteristic ? (@.name == "Hostname" && @.value == "<hostname>"))

  optionally followed by any number of `&& $.state != "<state>"` or
  `&& $.state == "<state>"`. Anything else is refused.

  There is no store: every hostname has exactly one work order, the same on
  every call. It is the `CREATE_FANO` work order in `priv/api/work_order.json`
  (one device with cards, SFPs and links, `inProgress`), with the hostname in
  its id and in the device's `Hostname` characteristic.
  """

  @path "/tmf-api/workOrderManagement/v5/workOrder"

  @example_path Path.expand("../../../priv/api/work_order.json", __DIR__)
  @external_resource @example_path
  @example @example_path |> File.read!() |> Jason.decode!()

  @hostname_clause ~r/^exists\(\s*\$\.workOrderItem\[\*\]\.work\.workCharacteristic\s*\?\s*\(\s*@\.name\s*==\s*"Hostname"\s*&&\s*@\.value\s*==\s*"([^"]*)"\s*\)\s*\)\s*(.*)$/s
  @state_clause ~r/^&&\s*\$\.state\s*(==|!=)\s*"(\w+)"\s*(.*)$/s

  @doc """
  The work orders matching the `filter` and, if given, the `category` query
  params.
  """
  def list(params) do
    with {:ok, hostname, states} <- filter(params["filter"]) do
      {:ok,
       [work_order(hostname)]
       |> Enum.filter(&(state?(&1, states) and category?(&1, params["category"])))}
    end
  end

  defp filter(filter) when is_binary(filter) and filter != "" do
    with [_, hostname, rest] <- Regex.run(@hostname_clause, String.trim(filter)),
         {:ok, states} <- states(rest, []) do
      {:ok, hostname, states}
    else
      _ ->
        {:error, "unsupported filter, only the Hostname characteristic and state are supported"}
    end
  end

  defp filter(_filter), do: {:error, "filter is required"}

  defp states("", acc), do: {:ok, Enum.reverse(acc)}

  defp states(rest, acc) do
    case Regex.run(@state_clause, rest) do
      [_, op, state, rest] -> states(rest, [{op, state} | acc])
      nil -> :error
    end
  end

  defp state?(work_order, states) do
    Enum.all?(states, fn
      {"==", state} -> work_order["state"] == state
      {"!=", state} -> work_order["state"] != state
    end)
  end

  defp category?(_work_order, nil), do: true
  defp category?(work_order, category), do: work_order["category"] == category

  @doc "The one work order of the hostname: the FANO example with its id and hostname."
  def work_order(hostname) do
    id = "WO-#{hostname}"

    @example
    |> Map.merge(%{"id" => id, "href" => "#{@path}/#{id}"})
    |> Map.update!("workOrderItem", &Enum.map(&1, fn item -> put_hostname(item, hostname) end))
  end

  defp put_hostname(item, hostname) do
    update_in(item, ["work", "workCharacteristic"], fn characteristics ->
      Enum.map(characteristics, fn
        %{"name" => "Hostname"} = characteristic -> %{characteristic | "value" => hostname}
        characteristic -> characteristic
      end)
    end)
  end
end
