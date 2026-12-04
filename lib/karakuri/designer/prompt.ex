defmodule Karakuri.Designer.Prompt do
  @moduledoc """
  The parts of the designer's system prompt that are generated: the step tools
  from `catalog/0`, and the reference of the APIs the
  generic tools can call, filled from config.

  Built at runtime, on every request (see `Karakuri.Designer.Agent.RequestTransformer`),
  so config changes and hidden tools apply without recompiling.
  """

  alias Karakuri.Toolbox

  @apis_dir "priv/designer/apis"

  @doc """
  The entries the agent may use: the catalog without `designer?: false` entries
  and without the keys in `config :karakuri, :designer_hidden_tools`.
  """
  def catalog do
    hidden = Application.get_env(:karakuri, :designer_hidden_tools, [])
    Enum.filter(Toolbox.catalog(), &(Map.get(&1, :designer?, true) and &1.key not in hidden))
  end

  @doc "Every tool the agent may use, with params, output, flags and an example step."
  def tools do
    Enum.map_join(catalog(), "\n\n", &tool/1)
  end

  defp tool(entry) do
    params =
      case entry.input do
        [] -> ["    (none; pass {})"]
        input -> Enum.map(input, fn {name, opts} -> field(name, opts, required(opts)) end)
      end

    outputs = Enum.map(entry.output, fn {name, opts} -> field(name, opts, nil) end)

    Enum.join(
      ["- #{entry.key}: #{entry.description}", flags(entry), "  input:"] ++
        params ++
        ["  output:"] ++
        outputs ++
        ["  example step:", indent(example(entry.example), "    ")],
      "\n"
    )
  end

  defp field(name, opts, required) do
    kind = Enum.reject([type(opts[:type]), required], &is_nil/1) |> Enum.join(", ")
    "    #{name} (#{kind})" <> if(opts[:doc], do: ": #{opts[:doc]}", else: "")
  end

  defp required(opts), do: if(opts[:required], do: "required", else: "optional")

  defp type(:map), do: "object"
  defp type(:list), do: "array"
  defp type(type), do: Atom.to_string(type)

  defp flags(%{side_effects?: true}),
    do: "  Calls an external system; runs for real when you check. Results differ between runs."

  defp flags(%{deterministic?: false}), do: "  Results differ between runs."
  defp flags(_entry), do: "  Deterministic: the same input always gives the same output."

  # name, tool, input: the order of the spec shape
  defp example(%{name: name, tool: tool, input: input}) do
    [name: name, tool: tool, input: input]
    |> Jason.OrderedObject.new()
    |> Jason.encode!(pretty: true)
  end

  defp indent(text, prefix),
    do: text |> String.split("\n") |> Enum.map_join("\n", &(prefix <> &1))

  @doc """
  The reference of the APIs reachable with http@1 and callback@1, with URLs and
  the credentials' name from config. Never the credentials themselves.
  """
  def apis do
    config = Application.fetch_env!(:karakuri, :attenuation)

    :karakuri
    |> Application.app_dir(Path.join(@apis_dir, "oma_attenuation.md"))
    |> File.read!()
    |> String.replace("{api_url}", config[:api_url])
    |> String.replace("{callback_url}", config[:callback_url])
    |> String.replace("{auth}", config[:auth])
  end
end
