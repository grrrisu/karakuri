defmodule Karakuri.CompilerTest do
  use ExUnit.Case, async: true

  alias Karakuri.Compiler
  alias Karakuri.Executor.Workflow
  alias Karakuri.Executor.Tool.Regex, as: RegexTool
  alias Karakuri.Toolbox

  @example ~S"""
  {
    "name": "extract_total",
    "input": "text",
    "steps": [
      { "name": "find_total", "tool": "regex@1",
        "input": { "text": ["args", "text"], "pattern": "Total:\\s*([0-9.,]+)" } }
    ],
    "output": ["ref", "find_total", "match"]
  }
  """

  defp step(name, input \\ %{}) do
    %{
      "name" => name,
      "tool" => "regex@1",
      "input" => Map.merge(%{"text" => ["args", "text"], "pattern" => "\\d+"}, input)
    }
  end

  defp spec(overrides \\ %{}) do
    Map.merge(
      %{
        "name" => "test",
        "input" => "text",
        "steps" => [step("a"), step("b", %{"text" => ["ref", "a", "match"]})],
        "output" => ["ref", "b", "match"]
      },
      overrides
    )
  end

  defp errors(spec) do
    assert {:error, errors} = Compiler.compile(spec)
    errors
  end

  describe "valid specs" do
    test "the KARAKURI.md example compiles to a workflow" do
      assert {:ok, workflow} = Compiler.compile(@example)

      assert workflow == %Workflow{
               name: "extract_total",
               input: "text",
               output: {:ref, "find_total", :match},
               steps: [
                 %Workflow.Step{
                   name: "find_total",
                   tool: RegexTool,
                   input: %{text: {:args, "text"}, pattern: "Total:\\s*([0-9.,]+)"}
                 }
               ]
             }
    end

    test "a decoded map compiles the same as its JSON string" do
      assert Compiler.compile(Jason.decode!(@example)) == Compiler.compile(@example)
    end

    test "refs to earlier steps and args compile to tuples" do
      assert {:ok, workflow} = Compiler.compile(spec(%{"output" => ["args", "text"]}))
      assert [a, b] = workflow.steps
      assert a.input.text == {:args, "text"}
      assert b.input.text == {:ref, "a", :match}
      assert workflow.output == {:args, "text"}
    end
  end

  describe "shape" do
    test "invalid JSON" do
      assert ["workflow: invalid JSON: " <> _] = errors("{not json")
    end

    test "not an object" do
      assert "workflow: must be a JSON object" in errors("[1, 2]")
    end

    test "unknown top-level key" do
      assert ~s|workflow: unknown key "x" (allowed: input, name, output, steps)| in errors(
               spec(%{"x" => 1})
             )
    end

    test "name must be a non-empty string" do
      assert ~s|workflow: "name" must be a non-empty string| in errors(spec(%{"name" => ""}))
      assert ~s|workflow: missing "name"| in errors(Map.delete(spec(), "name"))
    end

    test "input must be a non-empty string" do
      assert ~s|workflow: "input" must be a non-empty string| in errors(spec(%{"input" => 1}))
      assert ~s|workflow: missing "input"| in errors(Map.delete(spec(), "input"))
    end

    test "steps must be a non-empty list" do
      assert ~s|workflow: "steps" must be a non-empty list| in errors(spec(%{"steps" => []}))
      assert ~s|workflow: "steps" must be a non-empty list| in errors(Map.delete(spec(), "steps"))
    end

    test "output must be present" do
      assert ~s|workflow: missing "output"| in errors(Map.delete(spec(), "output"))
    end

    test "a step must be an object" do
      assert ~s|step #2: must be an object| in errors(spec(%{"steps" => [step("a"), "b"]}))
    end

    test "a step without a name is named by its position" do
      steps = [step("a"), Map.delete(step("b"), "name")]
      assert ~s|step #2: missing "name"| in errors(spec(%{"steps" => steps}))
    end

    test "a step name must be a non-empty string" do
      steps = [step("")]
      assert ~s|step #1: "name" must be a non-empty string| in errors(spec(%{"steps" => steps}))
    end

    test "unknown step key" do
      steps = [Map.put(step("a"), "order", 0)]

      assert ~s|step "a": unknown key "order" (allowed: input, name, tool)| in errors(
               spec(%{"steps" => steps, "output" => ["ref", "a", "match"]})
             )
    end

    test "a step needs a string tool" do
      assert ~s|step "a": missing "tool"| in errors(
               spec(%{"steps" => [Map.delete(step("a"), "tool")]})
             )

      assert ~s|step "a": "tool" must be a string| in errors(
               spec(%{"steps" => [Map.put(step("a"), "tool", 1)]})
             )
    end

    test "a step needs an input object" do
      assert ~s|step "a": missing "input"| in errors(
               spec(%{"steps" => [Map.delete(step("a"), "input")]})
             )

      assert ~s|step "a": "input" must be an object| in errors(
               spec(%{"steps" => [Map.put(step("a"), "input", ["args", "text"])]})
             )
    end

    test "step names must be unique" do
      assert ~s|workflow: duplicate step name "a"| in errors(
               spec(%{"steps" => [step("a"), step("a")]})
             )
    end

    test "collects every error of the phase" do
      errors = errors(%{"x" => 1, "name" => "", "steps" => []})

      assert ~s|workflow: unknown key "x" (allowed: input, name, output, steps)| in errors
      assert ~s|workflow: "name" must be a non-empty string| in errors
      assert ~s|workflow: missing "input"| in errors
      assert ~s|workflow: "steps" must be a non-empty list| in errors
      assert ~s|workflow: missing "output"| in errors
    end

    test "a shape error stops before tool resolution" do
      steps = [Map.put(step("a"), "tool", "regexp@1")]

      assert errors(spec(%{"x" => 1, "steps" => steps})) == [
               ~s|workflow: unknown key "x" (allowed: input, name, output, steps)|
             ]
    end
  end

  describe "tool resolution" do
    test "unknown tool" do
      steps = [step("a"), Map.put(step("b"), "tool", "regexp@1")]

      available = Enum.join(Toolbox.tool_keys(), ", ")

      assert errors(spec(%{"steps" => steps})) == [
               ~s|step "b": unknown tool "regexp@1" (available: #{available})|
             ]
    end
  end

  describe "params" do
    test "unknown param" do
      assert ~s|step "a": unknown param "foo" (allowed: pattern, text)| in errors(
               spec(%{"steps" => [step("a", %{"foo" => "x"}), step("b")]})
             )
    end

    test "missing required param" do
      steps = [update_in(step("a")["input"], &Map.delete(&1, "pattern")), step("b")]

      assert ~s|step "a": missing required param "pattern"| in errors(spec(%{"steps" => steps}))
    end

    test "a literal of the wrong type" do
      assert ~s|step "a": param "pattern" must be a string| in errors(
               spec(%{"steps" => [step("a", %{"pattern" => 42}), step("b")]})
             )
    end

    test "a list literal that isn't a ref fails the type check" do
      assert ~s|step "a": param "text" must be a string| in errors(
               spec(%{"steps" => [step("a", %{"text" => ["text"]}), step("b")]})
             )
    end

    test "a template string is just a literal" do
      steps = [step("a"), step("b", %{"text" => "Total: {a.match}"})]
      assert {:ok, workflow} = Compiler.compile(spec(%{"steps" => steps}))
      assert List.last(workflow.steps).input.text == "Total: {a.match}"
    end
  end

  describe "param types" do
    # One optional param per type, so each test sets only the param it checks.
    @typed_entry %{
      key: "typed@1",
      module: RegexTool,
      input:
        for(
          type <- [:string, :integer, :number, :boolean, :map, :list, :any],
          do: {type, [type: type, required: false]}
        ),
      output: %{match: [type: :string]}
    }

    defp typed(input) do
      spec = %{
        "name" => "typed",
        "input" => "text",
        "steps" => [%{"name" => "a", "tool" => "typed@1", "input" => input}],
        "output" => ["ref", "a", "match"]
      }

      Compiler.compile(spec, catalog: [@typed_entry])
    end

    for {param, good, bad, expected} <- [
          {"string", "x", 1, "a string"},
          {"integer", 60_000, 1.5, "an integer"},
          {"number", 1.5, "1.5", "a number"},
          {"boolean", false, "false", "a boolean"},
          {"map", %{"a" => 1}, [1], "an object"},
          {"list", [1, 2], %{"a" => 1}, "an array"}
        ] do
      test "#{param}: a correct literal passes, a wrong one is named" do
        assert {:ok, _workflow} = typed(%{unquote(param) => unquote(Macro.escape(good))})

        assert {:error, [~s|step "a": param "#{unquote(param)}" must be #{unquote(expected)}|]} ==
                 typed(%{unquote(param) => unquote(Macro.escape(bad))})
      end
    end

    test "number takes integers too" do
      assert {:ok, _workflow} = typed(%{"number" => 3})
    end

    test "any takes every literal" do
      for value <- ["x", 1, 1.5, true, nil, %{"a" => 1}, [1]] do
        assert {:ok, _workflow} = typed(%{"any" => value})
      end
    end

    test "a literal list starting with \"ref\" is read as a ref, also for list and any" do
      for param <- ["list", "any"] do
        assert {:error,
                [
                  ~s|step "a": param "#{param}": malformed ref ["ref", "x"] (expected ["ref", "<step>", "<field>"])|
                ]} == typed(%{param => ["ref", "x"]})
      end
    end

    test "a type the compiler doesn't know is an error, not a crash" do
      entry = %{@typed_entry | input: [when: [type: :date, required: true]]}

      spec = %{
        "name" => "typed",
        "input" => "text",
        "steps" => [%{"name" => "a", "tool" => "typed@1", "input" => %{"when" => "today"}}],
        "output" => ["ref", "a", "match"]
      }

      assert {:error, [~s|step "a": param "when" has an unsupported type in the catalog|]} ==
               Compiler.compile(spec, catalog: [entry])
    end
  end

  describe "refs" do
    test "unknown arg" do
      assert ~s|step "a": unknown arg "foo" (available: text)| in errors(
               spec(%{"steps" => [step("a", %{"text" => ["args", "foo"]}), step("b")]})
             )
    end

    test "ref to an unknown step" do
      assert ~s|step "b": ref to unknown step "zz"| in errors(
               spec(%{"steps" => [step("a"), step("b", %{"text" => ["ref", "zz", "match"]})]})
             )
    end

    test "ref to a later step" do
      steps = [step("a"), step("b", %{"text" => ["ref", "c", "match"]}), step("c")]

      assert ~s|step "b": ref to step "c", which does not run before it| in errors(
               spec(%{"steps" => steps})
             )
    end

    test "ref to the step itself" do
      steps = [step("a"), step("b", %{"text" => ["ref", "b", "match"]})]

      assert ~s|step "b": ref to step "b", which does not run before it| in errors(
               spec(%{"steps" => steps})
             )
    end

    test "ref to an unknown output field" do
      steps = [step("a"), step("b", %{"text" => ["ref", "a", "foo"]})]

      assert ~s|step "b": step "a" has no output field "foo" (available: match)| in errors(
               spec(%{"steps" => steps})
             )
    end

    test "malformed ref" do
      steps = [step("a"), step("b", %{"text" => ["ref", "a"]})]

      assert ~s|step "b": param "text": malformed ref ["ref", "a"] (expected ["ref", "<step>", "<field>"])| in errors(
               spec(%{"steps" => steps})
             )
    end

    test "malformed args ref" do
      steps = [step("a", %{"text" => ["args", 1]}), step("b")]

      assert ~s|step "a": param "text": malformed ref ["args", 1] (expected ["args", "<name>"])| in errors(
               spec(%{"steps" => steps})
             )
    end

    test "collects every ref error" do
      steps = [
        step("a", %{"text" => ["args", "foo"]}),
        step("b", %{"text" => ["ref", "zz", "match"]})
      ]

      errors = errors(spec(%{"steps" => steps}))

      assert ~s|step "a": unknown arg "foo" (available: text)| in errors
      assert ~s|step "b": ref to unknown step "zz"| in errors
    end
  end

  describe "output" do
    test "a literal output" do
      assert errors(spec(%{"output" => "42"})) == [
               ~s|workflow: output must be ["args", "<name>"], ["ref", "<step>", "<field>"] or an object of named refs|
             ]
    end

    test "output ref to an unknown step" do
      assert ~s|workflow: ref to unknown step "zz"| in errors(
               spec(%{"output" => ["ref", "zz", "match"]})
             )
    end

    test "output ref to an unknown field" do
      assert ~s|workflow: step "b" has no output field "foo" (available: match)| in errors(
               spec(%{"output" => ["ref", "b", "foo"]})
             )
    end

    test "output ref to an unknown arg" do
      assert ~s|workflow: unknown arg "foo" (available: text)| in errors(
               spec(%{"output" => ["args", "foo"]})
             )
    end

    test "malformed output ref" do
      assert ~s|workflow: output: malformed ref ["ref", "b"] (expected ["ref", "<step>", "<field>"])| in errors(
               spec(%{"output" => ["ref", "b"]})
             )
    end
  end

  describe "named output" do
    test "compiles to name and ref pairs in the spec's order" do
      output =
        Jason.OrderedObject.new([
          {"rx_level", ["ref", "b", "match"]},
          {"answer", ["ref", "a", "match"]},
          {"text", ["args", "text"]}
        ])

      json = Jason.encode!(spec(%{"output" => output}))

      assert {:ok, %Workflow{output: compiled}} = Compiler.compile(json)

      assert compiled == [
               {"rx_level", {:ref, "b", :match}},
               {"answer", {:ref, "a", :match}},
               {"text", {:args, "text"}}
             ]
    end

    test "a decoded map gives the names sorted" do
      output = %{"z" => ["ref", "b", "match"], "a" => ["ref", "a", "match"]}

      assert {:ok, %Workflow{output: [{"a", _}, {"z", _}]}} =
               Compiler.compile(spec(%{"output" => output}))
    end

    test "an empty object is invalid" do
      assert errors(spec(%{"output" => %{}})) == ["workflow: output must not be an empty object"]
    end

    test "a literal value is invalid" do
      assert errors(spec(%{"output" => %{"answer" => "42", "rx" => ["ref", "b", "match"]}})) == [
               ~s|workflow: output "answer": must be a ref, ["args", "<name>"] or ["ref", "<step>", "<field>"]|
             ]
    end

    test "a bad ref names its output, every error is collected" do
      errors =
        errors(
          spec(%{
            "output" => %{
              "rx_level" => ["ref", "measure", "rx"],
              "count" => ["ref", "b", "foo"],
              "short" => ["ref", "b"]
            }
          })
        )

      assert ~s|workflow: output "rx_level": ref to unknown step "measure"| in errors

      assert ~s|workflow: output "count": step "b" has no output field "foo" (available: match)| in errors

      assert ~s|workflow: output "short": malformed ref ["ref", "b"] (expected ["ref", "<step>", "<field>"])| in errors
    end

    test "names are snake_case" do
      assert [~s|workflow: output "Rx Level": name must be snake_case, e.g. "rx_level"|] =
               errors(spec(%{"output" => %{"Rx Level" => ["ref", "b", "match"]}}))
    end
  end

  describe "ref types" do
    # a source step with one output field per type, and a consumer with one param per type
    @types [:string, :integer, :number, :boolean, :map, :list, :any]

    @source_entry %{
      key: "source@1",
      module: RegexTool,
      input: [],
      output: Map.new(@types, &{&1, [type: &1]})
    }

    @sink_entry %{
      key: "sink@1",
      module: RegexTool,
      input: for(type <- @types, do: {type, [type: type, required: false]}),
      output: %{match: [type: :string]}
    }

    defp wire(param, value) do
      spec = %{
        "name" => "wired",
        "input" => "text",
        "steps" => [
          %{"name" => "src", "tool" => "source@1", "input" => %{}},
          %{"name" => "sink", "tool" => "sink@1", "input" => %{param => value}}
        ],
        "output" => ["ref", "sink", "match"]
      }

      Compiler.compile(spec, catalog: [@source_entry, @sink_entry])
    end

    test "equal types fit" do
      for type <- @types, name = Atom.to_string(type) do
        assert {:ok, _workflow} = wire(name, ["ref", "src", name])
      end
    end

    test "an any param takes every field" do
      for type <- @types, do: assert({:ok, _} = wire("any", ["ref", "src", Atom.to_string(type)]))
    end

    test "an any field fits every param" do
      for type <- @types, do: assert({:ok, _} = wire(Atom.to_string(type), ["ref", "src", "any"]))
    end

    test "an integer field fits a number param, not the other way round" do
      assert {:ok, _workflow} = wire("number", ["ref", "src", "integer"])

      assert {:error,
              [
                ~s|step "sink": param "integer" expects an integer, but step "src" field "number" is a number|
              ]} ==
               wire("integer", ["ref", "src", "number"])
    end

    test "a mismatch names the param, the field and both types" do
      assert {:error,
              [
                ~s|step "sink": param "string" expects a string, but step "src" field "list" is an array|
              ]} ==
               wire("string", ["ref", "src", "list"])
    end

    test "the workflow's input is a string" do
      assert {:ok, _workflow} = wire("string", ["args", "text"])

      assert {:error,
              [~s|step "sink": param "map" expects an object, but the input "text" is a string|]} ==
               wire("map", ["args", "text"])
    end
  end

  describe "urls to configured APIs" do
    defp http_spec(input) do
      %{
        "name" => "fetch",
        "input" => "text",
        "steps" => [%{"name" => "fetch", "tool" => "http@1", "input" => input}],
        "output" => ["ref", "fetch", "body"]
      }
    end

    test "a literal url to a configured API's host is an error" do
      %{base_url: base_url} = Application.fetch_env!(:karakuri, :apis)["oma"]

      assert {:error,
              [
                ~s|step "fetch": use api: "iplan" or "oma" or "wla" and path instead of a url to a configured API|
              ]} ==
               Compiler.compile(http_spec(%{"url" => "#{base_url}/optical_level_measurements"}))
    end

    test "other hosts, other ports and api with path compile" do
      assert {:ok, _} = Compiler.compile(http_spec(%{"url" => "https://example.com/things"}))
      assert {:ok, _} = Compiler.compile(http_spec(%{"url" => "http://localhost:4999/api"}))
      assert {:ok, _} = Compiler.compile(http_spec(%{"api" => "oma", "path" => "/things"}))
      assert {:ok, _} = Compiler.compile(http_spec(%{"url" => ["args", "text"]}))
    end
  end
end
