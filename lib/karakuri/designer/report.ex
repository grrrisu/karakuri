defmodule Karakuri.Designer.Report do
  @moduledoc """
  Turns `Designer.run/2` results into JSON-shaped maps for the agent.

  No structs, tuples or pids: step outputs are shortened and errors are
  rendered to strings.

  A step output field, or the workflow's output, that encodes to more than
  1500 bytes of JSON is replaced by a summary string: the agent learns its
  shape, not its content, and reads values with a tool. Strings are cut to
  500 characters instead. Only the report shortens; the execution keeps the
  full values.
  """

  alias Karakuri.Executor.Execution

  @max_length 500
  @max_bytes 1_500

  def check({:ok, workflow, execution}, checks_left) do
    %{
      status: "passed",
      output: output(workflow.output, execution.output),
      steps: Enum.map(execution.steps, &step/1),
      checks_left: checks_left
    }
  end

  def check({:error, {:invalid, errors}}, checks_left) do
    %{status: "invalid", errors: errors, checks_left: checks_left}
  end

  def check({:error, {:dry_run_failed, execution}}, checks_left) do
    failed = Enum.find(execution.steps, &(&1.status == :failed))

    %{
      status: "failed",
      failed_step: failed && failed.name,
      error: failed && render_error(failed.error),
      steps: Enum.map(execution.steps, &step/1),
      checks_left: checks_left
    }
  end

  def refused(reason), do: %{status: "refused", reason: reason}

  # a named output is compacted per name, like a step's output fields
  defp output(named, output) when is_list(named) and is_map(output),
    do: Map.new(output, fn {name, value} -> {name, compact(value)} end)

  defp output(_ref, output), do: compact(output)

  defp step(%{status: :failed} = step), do: %{name: step.name, error: render_error(step.error)}

  defp step(%{output: output} = step) when is_map(output) and not is_struct(output),
    do: %{name: step.name, output: Map.new(output, fn {key, value} -> {key, compact(value)} end)}

  defp step(step), do: %{name: step.name, output: truncate(step.output)}

  defp render_error({:input_error, %{} = reason}),
    do: "input_error: " <> Execution.describe_input_error(reason)

  defp render_error({tag, reason}) when is_atom(tag), do: "#{tag}: #{render_reason(reason)}"
  defp render_error(reason), do: render_reason(reason)

  defp render_reason(reason) when is_binary(reason), do: truncate(reason)
  defp render_reason(reason), do: truncate(inspect(reason))

  defp compact(value) when is_binary(value), do: truncate(value)

  defp compact(value) do
    case Jason.encode(value) do
      {:ok, json} when byte_size(json) > @max_bytes -> summary(value, byte_size(json))
      _ -> truncate(value)
    end
  end

  defp summary(map, bytes) when is_map(map) do
    keys = map |> Map.keys() |> Enum.map(&to_string/1) |> Enum.sort() |> Enum.join(", ")
    "<object, #{bytes} bytes, keys: #{keys}; read values with a tool>"
  end

  defp summary(list, bytes) when is_list(list),
    do: "<array of #{length(list)} items, #{bytes} bytes>"

  defp summary(value, _bytes), do: truncate(value)

  defp truncate(value) when is_binary(value) do
    if String.length(value) > @max_length,
      do: String.slice(value, 0, @max_length) <> "…",
      else: value
  end

  defp truncate(value) when is_map(value) and not is_struct(value),
    do: Map.new(value, fn {key, value} -> {key, truncate(value)} end)

  defp truncate(value) when is_list(value), do: Enum.map(value, &truncate/1)

  defp truncate(value) when is_number(value) or is_atom(value), do: value

  defp truncate(value), do: truncate(inspect(value))
end
