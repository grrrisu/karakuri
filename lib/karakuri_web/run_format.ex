defmodule KarakuriWeb.RunFormat do
  @moduledoc """
  Text for the run page and the designer's dry run: durations, value
  summaries, where a step input comes from, and step errors. Plain functions,
  so the components stay markup.
  """

  alias Karakuri.Executor.Execution
  alias Karakuri.Executor.Tool
  alias Karakuri.Executor.Workflow

  # a value longer than this, as one line, is collapsed
  @inline_length 120
  @summary_length 80

  @doc "The time from `started_at` to `finished_at`, e.g. `120 ms`, `2.4 s`, `1 min 5 s`."
  def duration(%DateTime{} = started_at, %DateTime{} = finished_at),
    do: format_ms(DateTime.diff(finished_at, started_at, :millisecond))

  def duration(_started_at, _finished_at), do: nil

  defp format_ms(ms) when ms < 1_000, do: "#{max(ms, 0)} ms"

  defp format_ms(ms) when ms < 60_000,
    do: :erlang.float_to_binary(ms / 1_000, decimals: 1) <> " s"

  defp format_ms(ms), do: "#{div(ms, 60_000)} min #{rem(div(ms, 1_000), 60)} s"

  @doc "A run's duration: its first step's start to its last step's end."
  def run_duration(%Execution{steps: [first | _] = steps}),
    do: duration(first.started_at, List.last(steps).finished_at)

  def run_duration(_execution), do: nil

  @doc """
  Whether `value` is shown collapsed: a map, list or text that doesn't fit on
  one line of #{@inline_length} characters.
  """
  def collapse?(value), do: String.length(inline(value)) > @inline_length

  @doc "A value on one line: text as is, maps and lists as compact JSON."
  def inline(nil), do: ""
  def inline(value) when is_binary(value), do: value
  def inline(value) when is_number(value) or is_atom(value), do: to_string(value)
  def inline(value), do: json(value, false)

  @doc "The one-line summary of a collapsed value, e.g. `map, 14 keys` or the first #{@summary_length} characters."
  def summary(value) when is_map(value), do: count(map_size(value), "map", "key")
  def summary(value) when is_list(value), do: count(length(value), "list", "item")

  def summary(value) do
    text = inline(value)

    if String.length(text) > @summary_length,
      do: String.slice(text, 0, @summary_length) <> "…",
      else: text
  end

  defp count(1, kind, unit), do: "#{kind}, 1 #{unit}"
  defp count(n, kind, unit), do: "#{kind}, #{n} #{unit}s"

  @doc "A value in full: maps, lists and JSON text pretty-printed, other text as is."
  def pretty(value) when is_binary(value) do
    case Jason.decode(value) do
      {:ok, decoded} when is_map(decoded) or is_list(decoded) -> json(decoded, true)
      _ -> value
    end
  end

  def pretty(value) when is_map(value) or is_list(value), do: json(value, true)
  def pretty(value), do: inline(value)

  defp json(value, pretty) do
    case Jason.encode(value, pretty: pretty) do
      {:ok, json} -> json
      {:error, _} -> inspect(value, pretty: pretty)
    end
  end

  @doc """
  Where a step input comes from: `{"← input", nil}` for the workflow's input,
  `{"← Find total · match", "find_total"}` for an earlier step's field (the
  step to link to), `nil` for a literal.
  """
  def source({:args, _name}), do: {"← input", nil}
  def source({:ref, step, field}), do: {"← #{label(step)} · #{field}", step}
  def source(_literal), do: nil

  @doc """
  Whether the run form takes the workflow's input in a textarea rather than a
  one-line field: when a step reads the input as JSON (`json@1`), or when
  `value` has a newline or is longer than #{@inline_length} characters.
  """
  def textarea?(%Workflow{} = workflow, value) do
    json_input?(workflow) or String.contains?(value, "\n") or
      String.length(value) > @inline_length
  end

  defp json_input?(workflow) do
    Enum.any?(workflow.steps, fn step ->
      step.tool == Tool.Json and Map.get(step.input, :json) == {:args, workflow.input}
    end)
  end

  @doc """
  A name as a label: `measurement_id` → `Measurement id`. Unlike
  `Phoenix.Naming.humanize/1`, it keeps a trailing `_id`.
  """
  def label(name), do: name |> to_string() |> String.replace("_", " ") |> String.capitalize()

  @doc "A step error as text; for a tool that raised, only the first line."
  def error_text({:input_error, %{} = reason}), do: Execution.describe_input_error(reason)
  def error_text({:tool_result, reason}), do: inline(reason)
  def error_text({:tool_error, text}) when is_binary(text), do: first_line(text)
  def error_text({:exit, reason}), do: "exited: #{inspect(reason)}"
  def error_text({tag, reason}) when is_atom(tag), do: "#{tag}: #{inline(reason)}"
  def error_text(error), do: inline(error)

  @doc "The full text behind `error_text/1`, when it shows only part of it."
  def error_details({:tool_error, text}) when is_binary(text) do
    if first_line(text) == String.trim(text), do: nil, else: text
  end

  def error_details(_error), do: nil

  defp first_line(text), do: text |> String.trim() |> String.split("\n", parts: 2) |> hd()
end
