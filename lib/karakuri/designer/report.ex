defmodule Karakuri.Designer.Report do
  @moduledoc """
  Turns `Designer.run/2` results into JSON-shaped maps for the agent.

  No structs, tuples or pids: step outputs are truncated and errors are
  rendered to strings.
  """

  @max_length 500

  def check({:ok, _workflow, execution}, checks_left) do
    %{
      status: "passed",
      output: truncate(execution.output),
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

  defp step(%{status: :failed} = step), do: %{name: step.name, error: render_error(step.error)}
  defp step(step), do: %{name: step.name, output: truncate(step.output)}

  defp render_error({tag, reason}) when is_atom(tag), do: "#{tag}: #{render_reason(reason)}"
  defp render_error(reason), do: render_reason(reason)

  defp render_reason(reason) when is_binary(reason), do: truncate(reason)
  defp render_reason(reason), do: truncate(inspect(reason))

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
