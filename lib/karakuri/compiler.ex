defmodule Karakuri.Compiler do
  @moduledoc """
  Compiles a JSON workflow spec into a `%Karakuri.Executor.Workflow{}`.

  Validates in phases (shape, tool resolution, params, refs, output). Every
  error of a phase is collected; a phase with errors stops the compilation.
  The messages are read by the designer model, so they say where the error is
  and list the valid alternatives when the set is closed.
  """

  alias Karakuri.Executor.Apis
  alias Karakuri.Executor.Workflow
  alias Karakuri.Toolbox

  @workflow_keys ~w(input name output steps)

  # The param and output types a catalog entry may use, with how a message names them.
  @types %{
    string: "a string",
    integer: "an integer",
    number: "a number",
    boolean: "a boolean",
    map: "an object",
    list: "an array",
    any: "any value"
  }
  @step_keys ~w(input name tool)
  @output_name ~r/^[a-z][a-z0-9_]*$/

  @doc "The types a catalog entry may declare for params and output fields."
  def types, do: Map.keys(@types)

  @doc """
  Options:

    * `:catalog` - the tool entries to resolve against, default `Toolbox.catalog/0`
  """
  @spec compile(String.t() | map(), keyword()) :: {:ok, Workflow.t()} | {:error, [String.t()]}
  def compile(spec, opts \\ [])

  def compile(json, opts) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, spec} -> compile(with_ordered_output(spec, json), opts)
      {:error, error} -> {:error, ["workflow: invalid JSON: #{Exception.message(error)}"]}
    end
  end

  def compile(spec, opts) when is_map(spec) do
    catalog = Keyword.get_lazy(opts, :catalog, &Toolbox.catalog/0)

    with :ok <- check_shape(spec),
         {:ok, tools} <- resolve_tools(spec["steps"], catalog),
         {:ok, params} <- check_params(spec["steps"], tools),
         {:ok, steps} <- compile_refs(spec, tools, params),
         {:ok, output} <- compile_output(spec, tools) do
      {:ok, %Workflow{name: spec["name"], input: spec["input"], output: output, steps: steps}}
    end
  end

  def compile(_spec, _opts), do: {:error, ["workflow: must be a JSON object"]}

  # A named output keeps the spec's order, which a decoded map loses.
  defp with_ordered_output(%{"output" => output} = spec, json) when is_map(output) do
    {:ok, ordered} = Jason.decode(json, objects: :ordered_objects)
    Map.put(spec, "output", ordered["output"])
  end

  defp with_ordered_output(spec, _json), do: spec

  # Phase 1: shape

  defp check_shape(spec) do
    errors =
      unknown_keys("workflow", spec, @workflow_keys) ++
        non_empty_string("workflow", spec, "name") ++
        non_empty_string("workflow", spec, "input") ++
        steps_shape(spec["steps"]) ++
        if(Map.has_key?(spec, "output"), do: [], else: [~s|workflow: missing "output"|])

    if errors == [], do: :ok, else: {:error, errors}
  end

  defp steps_shape([_ | _] = steps) do
    step_errors =
      steps
      |> Enum.with_index(1)
      |> Enum.flat_map(fn {step, position} -> step_shape(step, position) end)

    duplicates =
      for {name, count} <- Enum.frequencies_by(steps, &step_name/1),
          is_binary(name) and count > 1,
          do: ~s|workflow: duplicate step name "#{name}"|

    step_errors ++ duplicates
  end

  defp steps_shape(_steps), do: [~s|workflow: "steps" must be a non-empty list|]

  defp step_shape(step, position) when is_map(step) do
    prefix =
      if valid_name?(step["name"]), do: step_prefix(step["name"]), else: "step ##{position}"

    unknown_keys(prefix, step, @step_keys) ++
      non_empty_string(prefix, step, "name") ++
      required(prefix, step, "tool", &is_binary/1, "a string") ++
      required(prefix, step, "input", &is_map/1, "an object")
  end

  defp step_shape(_step, position), do: ["step ##{position}: must be an object"]

  defp step_name(%{"name" => name}), do: name
  defp step_name(_step), do: nil

  defp unknown_keys(prefix, map, allowed) do
    for key <- map |> Map.keys() |> Enum.sort(), key not in allowed do
      ~s|#{prefix}: unknown key "#{key}" (allowed: #{Enum.join(allowed, ", ")})|
    end
  end

  defp non_empty_string(prefix, map, key),
    do: required(prefix, map, key, &valid_name?/1, "a non-empty string")

  defp required(prefix, map, key, valid?, expected) do
    case Map.fetch(map, key) do
      :error ->
        [~s|#{prefix}: missing "#{key}"|]

      {:ok, value} ->
        if valid?.(value), do: [], else: [~s|#{prefix}: "#{key}" must be #{expected}|]
    end
  end

  defp valid_name?(name), do: is_binary(name) and name != ""

  # Phase 2: tool resolution

  defp resolve_tools(steps, catalog) do
    steps
    |> Enum.map(fn step ->
      case Enum.find(catalog, &(&1.key == step["tool"])) do
        %{} = entry ->
          {:ok, entry}

        nil ->
          available = Enum.map_join(catalog, ", ", & &1.key)

          {:error,
           [~s|#{step_prefix(step)}: unknown tool "#{step["tool"]}" (available: #{available})|]}
      end
    end)
    |> collect()
  end

  # Phase 3: params. Returns, per step, the params keyed by the catalog's atoms.

  defp check_params(steps, tools) do
    steps
    |> Enum.zip(tools)
    |> Enum.map(fn {step, entry} -> step_params(step, entry) end)
    |> collect()
  end

  defp step_params(step, entry) do
    prefix = step_prefix(step)
    catalog_keys = Map.new(entry.input, fn {key, _opts} -> {Atom.to_string(key), key} end)
    allowed = catalog_keys |> Map.keys() |> Enum.sort() |> Enum.join(", ")

    {params, unknown} =
      step["input"]
      |> Enum.sort()
      |> Enum.split_with(fn {name, _value} -> Map.has_key?(catalog_keys, name) end)

    unknown_errors =
      for {name, _value} <- unknown,
          do: ~s|#{prefix}: unknown param "#{name}" (allowed: #{allowed})|

    missing_errors =
      for {key, opts} <- entry.input,
          opts[:required],
          not Map.has_key?(step["input"], Atom.to_string(key)),
          do: ~s|#{prefix}: missing required param "#{key}"|

    type_errors =
      for {name, value} <- params,
          not ref?(value),
          error = type_error(entry.input[catalog_keys[name]][:type], value),
          do: ~s|#{prefix}: param "#{name}" #{error}|

    case unknown_errors ++ missing_errors ++ type_errors ++ url_errors(prefix, entry, params) do
      [] -> {:ok, Enum.map(params, fn {name, value} -> {catalog_keys[name], value} end)}
      errors -> {:error, errors}
    end
  end

  # A literal url to a configured API or to our callbacks would put a host into
  # the definition. The hosts are read from config when the spec is compiled.
  defp url_errors(prefix, %{key: "http@1"}, params) do
    with {"url", url} when is_binary(url) <- List.keyfind(params, "url", 0),
         owner when not is_nil(owner) <- Apis.owner(url) do
      case owner do
        :callbacks ->
          [~s|#{prefix}: use callback_url@1 instead of a url to this server's callbacks|]

        {:apis, names} ->
          apis = Enum.map_join(names, " or ", &~s|"#{&1}"|)
          [~s|#{prefix}: use api: #{apis} and path instead of a url to a configured API|]
      end
    else
      _ -> []
    end
  end

  defp url_errors(_prefix, _entry, _params), do: []

  # `nil` when `value` fits `type`. A type the compiler doesn't know is a catalog
  # bug, reported instead of crashing.
  defp type_error(type, value) do
    cond do
      not Map.has_key?(@types, type) -> "has an unsupported type in the catalog"
      type_ok?(type, value) -> nil
      true -> "must be #{@types[type]}"
    end
  end

  defp type_ok?(:string, value), do: is_binary(value)
  defp type_ok?(:integer, value), do: is_integer(value)
  defp type_ok?(:number, value), do: is_number(value)
  defp type_ok?(:boolean, value), do: is_boolean(value)
  defp type_ok?(:map, value), do: is_map(value)
  defp type_ok?(:list, value), do: is_list(value)
  defp type_ok?(:any, _value), do: true

  # Phase 4: refs in step inputs. A step only sees the steps before it.

  defp compile_refs(spec, tools, params) do
    spec["steps"]
    |> Enum.zip(Enum.zip(tools, params))
    |> Enum.map_reduce(%{}, fn {step, {entry, step_params}}, earlier ->
      result = compile_step(step, entry, step_params, scope(spec, earlier))
      {result, Map.put(earlier, step["name"], entry)}
    end)
    |> elem(0)
    |> collect()
  end

  defp compile_step(step, entry, step_params, scope) do
    prefix = step_prefix(step)

    step_params
    |> Enum.map(fn {key, value} ->
      if ref?(value) do
        with {:ok, ref} <- compile_ref(value, scope, ~s|param "#{key}"|),
             nil <- ref_type_error(key, entry.input[key][:type], ref, scope) do
          {:ok, {key, ref}}
        else
          {:error, message} -> {:error, ["#{prefix}: #{message}"]}
          message -> {:error, ["#{prefix}: #{message}"]}
        end
      else
        {:ok, {key, value}}
      end
    end)
    |> collect()
    |> case do
      {:ok, input} ->
        {:ok, %Workflow.Step{name: step["name"], tool: entry.module, input: Map.new(input)}}

      error ->
        error
    end
  end

  # Phase 5: output. A ref, or an object of named refs; every step is in scope.
  # The object compiles to `[{name, ref}]` in the spec's order (from a JSON
  # string; a decoded map gives sorted names unless it is a Jason.OrderedObject).

  defp compile_output(spec, tools) do
    all_steps = spec["steps"] |> Enum.map(& &1["name"]) |> Enum.zip(tools) |> Map.new()
    scope = scope(spec, all_steps)

    case spec["output"] do
      %Jason.OrderedObject{values: pairs} ->
        compile_named_output(pairs, scope)

      output when is_map(output) ->
        output |> Enum.sort() |> compile_named_output(scope)

      output ->
        if ref?(output) do
          with {:error, message} <- compile_ref(output, scope, "output"),
               do: {:error, ["workflow: #{message}"]}
        else
          {:error,
           [
             ~s|workflow: output must be ["args", "<name>"], ["ref", "<step>", "<field>"] or an object of named refs|
           ]}
        end
    end
  end

  defp compile_named_output([], _scope),
    do: {:error, ["workflow: output must not be an empty object"]}

  defp compile_named_output(pairs, scope) do
    pairs
    |> Enum.map(fn {name, value} -> compile_output_ref(name, value, scope) end)
    |> collect()
  end

  defp compile_output_ref(name, value, scope) do
    where = ~s|output "#{name}"|

    cond do
      not (name =~ @output_name) ->
        {:error, [~s|workflow: #{where}: name must be snake_case, e.g. "rx_level"|]}

      not ref?(value) ->
        {:error,
         [
           ~s|workflow: #{where}: must be a ref, ["args", "<name>"] or ["ref", "<step>", "<field>"]|
         ]}

      true ->
        case compile_ref(value, scope, where) do
          {:ok, ref} ->
            {:ok, {name, ref}}

          {:error, message} ->
            if String.starts_with?(message, where),
              do: {:error, ["workflow: #{message}"]},
              else: {:error, ["workflow: #{where}: #{message}"]}
        end
    end
  end

  # Refs. `earlier` maps the names of the steps in scope to their catalog entries.

  defp scope(spec, earlier) do
    %{input: spec["input"], earlier: earlier, all: MapSet.new(spec["steps"], & &1["name"])}
  end

  # `nil` when the referenced value fits the param. The workflow's input is a
  # string; a step's output field has the type its catalog entry declares.
  defp ref_type_error(key, param_type, ref, scope) do
    {source, source_type} =
      case ref do
        {:args, name} -> {~s|the input "#{name}"|, :string}
        {:ref, step, field} -> {~s|step "#{step}" field "#{field}"|, ref_type(scope, step, field)}
      end

    if compatible?(param_type, source_type),
      do: nil,
      else:
        ~s|param "#{key}" expects #{@types[param_type]}, but #{source} is #{@types[source_type]}|
  end

  defp ref_type(scope, step, field), do: scope.earlier[step].output[field][:type]

  defp compatible?(same, same), do: true
  defp compatible?(:any, _source), do: true
  defp compatible?(_param, :any), do: true
  defp compatible?(:number, :integer), do: true
  # an unknown type is a catalog bug, reported by the literal check and toolbox_test
  defp compatible?(param, source),
    do: not (Map.has_key?(@types, param) and Map.has_key?(@types, source))

  defp ref?([kind | _]) when kind in ["args", "ref"], do: true
  defp ref?(_value), do: false

  defp compile_ref(["args", name], scope, _where) when is_binary(name) do
    if name == scope.input,
      do: {:ok, {:args, name}},
      else: {:error, ~s|unknown arg "#{name}" (available: #{scope.input})|}
  end

  defp compile_ref(["ref", step, field], scope, _where)
       when is_binary(step) and is_binary(field) do
    case Map.fetch(scope.earlier, step) do
      {:ok, entry} ->
        compile_field(step, field, entry)

      :error ->
        if MapSet.member?(scope.all, step),
          do: {:error, ~s|ref to step "#{step}", which does not run before it|},
          else: {:error, ~s|ref to unknown step "#{step}"|}
    end
  end

  defp compile_ref(["args" | _] = ref, _scope, where),
    do: {:error, ~s|#{where}: malformed ref #{render(ref)} (expected ["args", "<name>"])|}

  defp compile_ref(["ref" | _] = ref, _scope, where),
    do:
      {:error, ~s|#{where}: malformed ref #{render(ref)} (expected ["ref", "<step>", "<field>"])|}

  defp compile_field(step, field, entry) do
    case Enum.find(Map.keys(entry.output), &(Atom.to_string(&1) == field)) do
      nil ->
        available = entry.output |> Map.keys() |> Enum.sort() |> Enum.join(", ")
        {:error, ~s|step "#{step}" has no output field "#{field}" (available: #{available})|}

      key ->
        {:ok, {:ref, step, key}}
    end
  end

  # Helpers

  defp step_prefix(%{"name" => name}), do: step_prefix(name)
  defp step_prefix(name), do: ~s|step "#{name}"|

  defp render(list), do: "[" <> Enum.map_join(list, ", ", &render_value/1) <> "]"

  defp render_value(value) do
    case Jason.encode(value) do
      {:ok, json} -> json
      {:error, _} -> inspect(value)
    end
  end

  defp collect(results) do
    case Enum.flat_map(results, fn
           {:error, errors} -> errors
           {:ok, _} -> []
         end) do
      [] -> {:ok, Enum.map(results, fn {:ok, value} -> value end)}
      errors -> {:error, errors}
    end
  end
end
