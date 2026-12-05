defmodule Karakuri.ToolboxTest do
  use ExUnit.Case, async: true

  alias Karakuri.Compiler
  alias Karakuri.Toolbox

  test "every param and output type is one the compiler checks" do
    for entry <- Toolbox.catalog(),
        {name, opts} <- Enum.to_list(entry.input) ++ Enum.to_list(entry.output) do
      assert opts[:type] in Compiler.types(), "#{entry.key} #{name}: #{inspect(opts[:type])}"
    end
  end

  test "every entry has a module and both flags" do
    for entry <- Toolbox.catalog() do
      assert Code.ensure_loaded?(entry.module), entry.key
      assert is_boolean(entry.deterministic?), entry.key
      assert is_boolean(entry.side_effects?), entry.key
    end
  end

  test "every example compiles as a step of its tool" do
    for entry <- Toolbox.catalog() do
      assert entry.example.tool == entry.key
      params = entry.input |> Keyword.keys() |> Enum.map(&Atom.to_string/1)
      for {name, _value} <- entry.example.input, do: assert(to_string(name) in params)
    end
  end

  @required [:key, :description, :input, :output, :deterministic?, :side_effects?, :example]

  test "every tool module implements the behaviour and defines every required field" do
    for module <- Toolbox.tools() do
      behaviours = module.module_info(:attributes) |> Keyword.get_values(:behaviour)
      assert [Karakuri.Executor.Tool] in behaviours, inspect(module)

      definition = module.definition()
      for field <- @required, do: assert(Map.has_key?(definition, field), "#{module} #{field}")
      refute Map.has_key?(definition, :module), inspect(module)
    end
  end

  test "keys are unique" do
    keys = Toolbox.tool_keys()
    assert keys == Enum.uniq(keys)
  end

  test "entry_for_module/1 finds an entry by its tool module" do
    assert {:ok, %{key: "http@1"}} = Toolbox.entry_for_module(Karakuri.Executor.Tool.Http)
    assert :error = Toolbox.entry_for_module(String)
  end
end
