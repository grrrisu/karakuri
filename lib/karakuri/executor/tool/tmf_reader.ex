defmodule Karakuri.Executor.Tool.TmfReader do
  @moduledoc """
  Reads a property out of a TMF697 work order, such as the one
  `iplan_work_order@1` returns. `work_order` is the decoded object or its JSON.

  Properties:

    * `"port"` - the first `Port` characteristic that has a value, searching
      the work order items depth first, in order. In a FANO work order the
      ports sit on the SFPs under the cards, and an SFP may have a `Port`
      without a value.
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Tool.Params

  @properties ["port"]

  @impl true
  def definition do
    %{
      key: "tmf_reader@1",
      deterministic?: true,
      side_effects?: false,
      description: "Reads a property out of a TMF697 work order.",
      input: [
        work_order: [
          type: :any,
          required: true,
          doc: "The work order, e.g. iplan_work_order@1's work_order, or its JSON."
        ],
        property: [
          type: :string,
          required: true,
          doc:
            "What to read. Only \"port\": the first port of the work order that has a value, e.g. \"1.1.1\"."
        ]
      ],
      output: %{value: [type: :any, doc: "The property's value."]},
      example: %{
        name: "port",
        tool: "tmf_reader@1",
        input: %{work_order: ["ref", "work_order", "work_order"], property: "port"}
      }
    }
  end

  @impl true
  def execute(input) do
    with {:ok, property} <- Params.string(input, :property),
         {:ok, work_order} <- decode(Map.get(input, :work_order)) do
      read(work_order, property)
    end
  end

  defp decode(nil), do: {:error, "work_order is required"}
  defp decode(work_order) when is_map(work_order), do: {:ok, work_order}

  defp decode(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, work_order} when is_map(work_order) -> {:ok, work_order}
      _ -> {:error, "work_order must be a JSON object"}
    end
  end

  defp decode(work_order),
    do: {:error, "work_order must be an object, got #{Params.kind(work_order)}"}

  defp read(work_order, "port") do
    case work_order |> items() |> Enum.find_value(&characteristic(&1, "Port")) do
      nil -> {:error, "no port in work order #{work_order["id"]}"}
      port -> {:ok, %{value: port}}
    end
  end

  defp read(_work_order, property) do
    {:error,
     "unsupported property #{inspect(property)}, supported: #{Enum.join(@properties, ", ")}"}
  end

  # every item, depth first, in order
  defp items(%{"workOrderItem" => items}) when is_list(items),
    do: Enum.flat_map(items, &[&1 | items(&1)])

  defp items(_item), do: []

  defp characteristic(%{"work" => %{"workCharacteristic" => characteristics}}, name)
       when is_list(characteristics) do
    Enum.find_value(characteristics, fn
      %{"name" => ^name, "value" => value} when is_binary(value) and value != "" -> value
      _characteristic -> nil
    end)
  end

  defp characteristic(_item, _name), do: nil
end
