defmodule Karakuri.Toolbox do
  @moduledoc """
  The tool catalog, read by the compiler and by the designer's prompt. Each
  tool describes itself (`c:Karakuri.Executor.Tool.definition/0`); the catalog
  is the definitions of `@tools`, in order, each with its `:module`. The order
  is the order the agent's prompt lists the tools in.

  Every definition declares:

    * `deterministic?` - the same input always gives the same output. False
      for anything that calls another system or makes up values.
    * `side_effects?` - running it changes or consumes something outside the
      run (a POST, a callback). A dry run runs these for real.
    * `designer?` (optional, default true) - false hides the tool from the
      designer agent. The compiler still accepts it.

  No definition reads config, so the catalog is built once, on first use, and
  kept in `:persistent_term`. A definition changed by the dev code reloader
  shows after a restart.
  """

  alias Karakuri.Executor.Tool

  @tools [
    Tool.Regex,
    Tool.Http,
    Tool.Json,
    Tool.Callback,
    Tool.Template,
    Tool.Uuid,
    Tool.CallbackUrl,
    Tool.DateWindow,
    Tool.IplanWorkOrder,
    Tool.TmfReader,
    Tool.IplanCompleteWorkOrder,
    Tool.WlaZtdStart,
    Tool.AttenuationComposite,
    Tool.AttenuationElixir
  ]

  @doc "The tool modules, in catalog order."
  def tools, do: @tools

  def catalog do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        catalog = Enum.map(@tools, &Map.put(&1.definition(), :module, &1))
        :persistent_term.put(__MODULE__, catalog)
        catalog

      catalog ->
        catalog
    end
  end

  def fetch_tool(key) do
    case Enum.find(catalog(), &(&1.key == key)) do
      nil -> :error
      entry -> {:ok, entry}
    end
  end

  def tool_keys, do: Enum.map(catalog(), & &1.key)

  @doc "The entry of the tool implemented by `module`."
  def entry_for_module(module) do
    case Enum.find(catalog(), &(&1.module == module)) do
      nil -> :error
      entry -> {:ok, entry}
    end
  end
end
