defmodule Karakuri.Executor.Tool.Template do
  @moduledoc """
  Builds a string by filling placeholders `{a}` to `{e}` in a template with
  the values `a` to `e`. Nothing else in the template is special, so JSON
  braces need no escaping.

  `encoding` says how values are inserted:

    * `"text"` (default) — strings as they are, numbers and booleans as text,
      objects and arrays as JSON
    * `"json"` — every value JSON-encoded, so strings arrive quoted and
      escaped: `{"device": {a}}`
    * `"url"` — like text, then percent-encoded for a URL path segment or query value
  """
  @behaviour Karakuri.Executor.Tool

  @placeholders ~r/\{([a-e])\}/
  @values %{"a" => :a, "b" => :b, "c" => :c, "d" => :d, "e" => :e}

  @impl true
  def definition do
    %{
      key: "template@1",
      deterministic?: true,
      side_effects?: false,
      description:
        "Builds a string, e.g. a URL or a JSON request body, by filling the placeholders {a} to {e} in a template with values. Nothing else in the template is special, so JSON braces need no escaping.",
      input:
        [
          template: [
            type: :string,
            required: true,
            doc: "Text with placeholders {a} to {e}. Every placeholder used needs its value."
          ],
          encoding: [
            type: :string,
            required: false,
            doc:
              "How values are inserted: \"text\" (default; objects and arrays as JSON), \"json\" (every value JSON-encoded, strings quoted and escaped: {\"device\": {a}}) or \"url\" (percent-encoded)."
          ]
        ] ++
          for(
            name <- [:a, :b, :c, :d, :e],
            do: {name, [type: :any, required: false, doc: "Value for {#{name}}."]}
          ),
      output: %{text: [type: :string, doc: "The filled-in template."]},
      example: %{
        name: "details_path",
        tool: "template@1",
        input: %{
          template: "/optical_level_measurements/{a}",
          a: ["ref", "measurement_id", "value"]
        }
      }
    }
  end

  @impl true
  def execute(%{template: template} = input) when is_binary(template) do
    with {:ok, encode} <- encoder(Map.get(input, :encoding, "text")),
         :ok <- check_values(template, input) do
      text =
        Regex.replace(@placeholders, template, fn _placeholder, name ->
          encode.(Map.fetch!(input, @values[name]))
        end)

      {:ok, %{text: text}}
    end
  end

  def execute(_input), do: {:error, "template is required"}

  defp check_values(template, input) do
    missing =
      for [_, name] <- Regex.scan(@placeholders, template),
          Map.get(input, @values[name]) == nil,
          uniq: true,
          do: "{#{name}}"

    if missing == [], do: :ok, else: {:error, "no value for #{Enum.join(missing, ", ")}"}
  end

  defp encoder("text"), do: {:ok, &text/1}
  defp encoder("json"), do: {:ok, &Jason.encode!/1}

  defp encoder("url"),
    do: {:ok, &(&1 |> text() |> URI.encode(fn c -> URI.char_unreserved?(c) end))}

  defp encoder(encoding), do: {:error, "unsupported encoding #{inspect(encoding)}"}

  defp text(value) when is_binary(value), do: value
  defp text(value) when is_map(value) or is_list(value), do: Jason.encode!(value)
  defp text(value), do: to_string(value)
end
