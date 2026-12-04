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

  test "entry_for_module/1 finds an entry by its tool module" do
    assert {:ok, %{key: "http@1"}} = Toolbox.entry_for_module(Karakuri.Executor.Tool.Http)
    assert :error = Toolbox.entry_for_module(String)
  end
end
