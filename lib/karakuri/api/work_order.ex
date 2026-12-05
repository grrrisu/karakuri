defmodule Karakuri.Api.WorkOrder do
  @moduledoc """
  Mock of the IPlan Work Order API (Swisscom WOM, TMF697 v5): lists the work
  orders whose work has a given `Hostname` characteristic.

  Only the filter IPlan sends is understood:

      exists($.workOrderItem[*].work.workCharacteristic ? (@.name == "Hostname" && @.value == "<hostname>"))

  optionally followed by any number of `&& $.state != "<state>"` or
  `&& $.state == "<state>"`. Anything else is refused.

  There is no store: every hostname has exactly one work order. It is the
  `CREATE_FANO` work order in `priv/api/work_order.json` (one device with
  cards, SFPs and links, `inProgress`), with the hostname in its id and in the
  device's `Hostname` characteristic.

  The requested dates are relative to the moment the work order is built, so
  a check that now is within them passes:

    * `requestedStartDate` is an hour ago, `requestedCompletionDate` in 4 hours
    * a hostname with `-early-` starts tomorrow: the window hasn't begun
    * a hostname with `-late-` was to be completed yesterday: the window is over

  `orderDate` stays as in the example.

  A hostname with `-done-` has a `completed` work order, so a search for an
  `inProgress` one finds nothing.

  `complete/2` answers a PATCH to `completed` with the completed work order,
  but stores nothing: the next search still finds it `inProgress`, so dry runs
  and repeated demos keep working.
  """

  @path "/tmf-api/workOrderManagement/v5/workOrder"

  @example_path Path.expand("../../../priv/api/work_order.json", __DIR__)
  @external_resource @example_path
  @example @example_path |> File.read!() |> Jason.decode!()

  @id ~r/^WO-([A-Za-z0-9._-]+)$/

  @hostname_clause ~r/^exists\(\s*\$\.workOrderItem\[\*\]\.work\.workCharacteristic\s*\?\s*\(\s*@\.name\s*==\s*"Hostname"\s*&&\s*@\.value\s*==\s*"([^"]*)"\s*\)\s*\)\s*(.*)$/s
  @state_clause ~r/^&&\s*\$\.state\s*(==|!=)\s*"(\w+)"\s*(.*)$/s

  @doc """
  The work orders matching the `filter` and, if given, the `category` query
  params.
  """
  def list(params, now \\ DateTime.utc_now()) do
    with {:ok, hostname, states} <- filter(params["filter"]) do
      {:ok,
       [work_order(hostname, now)]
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

  @doc """
  The one work order of the hostname: the FANO example with its id, hostname
  and requested dates around `now`.
  """
  def work_order(hostname, now \\ DateTime.utc_now()) do
    id = "WO-#{hostname}"
    {start, completion} = window(hostname, DateTime.truncate(now, :millisecond))

    @example
    |> Map.merge(%{
      "id" => id,
      "href" => "#{@path}/#{id}",
      "state" => if(hostname =~ "-done-", do: "completed", else: @example["state"]),
      "requestedStartDate" => DateTime.to_iso8601(start),
      "requestedCompletionDate" => DateTime.to_iso8601(completion)
    })
    |> Map.update!("workOrderItem", &Enum.map(&1, fn item -> put_hostname(item, hostname) end))
  end

  @doc """
  Sets the work order with `id` (`WO-<hostname>`) to the `state` in `body`,
  which must be `"completed"`. Returns `{:ok, work_order}` without storing it,
  or `{:error, :not_found | :bad_request | :conflict, message}`.
  """
  def complete(id, body, now \\ DateTime.utc_now()) do
    with {:ok, hostname} <- hostname(id),
         :ok <- completed_state(body),
         %{"state" => "inProgress"} = work_order <- work_order(hostname, now) do
      {:ok, %{work_order | "state" => "completed"}}
    else
      %{"state" => state} ->
        {:error, :conflict, "work order is #{state}, expected inProgress"}

      error ->
        error
    end
  end

  defp hostname(id) do
    case Regex.run(@id, id) do
      [_, hostname] -> {:ok, hostname}
      nil -> {:error, :not_found, "work order #{id} not found"}
    end
  end

  defp completed_state(%{"state" => "completed"}), do: :ok

  defp completed_state(_body),
    do: {:error, :bad_request, "only state completed is supported"}

  @hour 3_600
  @day 86_400

  defp window(hostname, now) do
    cond do
      hostname =~ "-early-" ->
        start = DateTime.add(now, @day)
        {start, DateTime.add(start, 5 * @hour)}

      hostname =~ "-late-" ->
        completion = DateTime.add(now, -@day)
        {DateTime.add(completion, -5 * @hour), completion}

      true ->
        {DateTime.add(now, -@hour), DateTime.add(now, 4 * @hour)}
    end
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
