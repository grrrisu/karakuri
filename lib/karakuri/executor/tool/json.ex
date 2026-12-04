defmodule Karakuri.Executor.Tool.Json do
  @moduledoc """
  Reads values out of JSON.

  `json` is a JSON string or an already decoded map or list. `paths` is one
  path, or several separated by commas. A path is dot-separated: keys select
  from objects, numbers index into arrays, `*` takes every element of an array.

      "optical_level_measurement.optical_level_results.*.rx.0"

  `values` holds one value per path, in order; `value` is the first of them.
  """
  @behaviour Karakuri.Executor.Tool

  @impl true
  def execute(%{json: json, paths: paths}) when is_binary(paths) do
    with {:ok, data} <- decode(json),
         {:ok, paths} <- split_paths(paths),
         {:ok, values} <- fetch_all(data, paths) do
      {:ok, %{value: hd(values), values: values}}
    end
  end

  def execute(_input), do: {:error, "json and paths are required"}

  defp decode(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, data} -> {:ok, data}
      {:error, error} -> {:error, "invalid JSON: #{Exception.message(error)}"}
    end
  end

  defp decode(data) when is_map(data) or is_list(data), do: {:ok, data}
  defp decode(_json), do: {:error, "json must be a JSON string, an object or an array"}

  defp split_paths(paths) do
    case paths |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == "")) do
      [] -> {:error, "paths is empty"}
      paths -> {:ok, paths}
    end
  end

  defp fetch_all(data, paths) do
    Enum.reduce_while(paths, {:ok, []}, fn path, {:ok, values} ->
      case fetch(data, String.split(path, ".")) do
        {:ok, value} -> {:cont, {:ok, values ++ [value]}}
        :error -> {:halt, {:error, "path not found: #{path}"}}
      end
    end)
  end

  defp fetch(data, []), do: {:ok, data}

  defp fetch(list, ["*" | rest]) when is_list(list) do
    Enum.reduce_while(list, {:ok, []}, fn element, {:ok, values} ->
      case fetch(element, rest) do
        {:ok, value} -> {:cont, {:ok, values ++ [value]}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp fetch(list, [segment | rest]) when is_list(list) do
    case Integer.parse(segment) do
      {index, ""} when index >= 0 and index < length(list) -> fetch(Enum.at(list, index), rest)
      _ -> :error
    end
  end

  defp fetch(map, [key | rest]) when is_map(map) do
    case Map.fetch(map, key) do
      {:ok, value} -> fetch(value, rest)
      :error -> :error
    end
  end

  defp fetch(_data, _path), do: :error
end
