defmodule Karakuri.Executor.Tool.Composite do
  @moduledoc """
  Runs a workflow definition as the body of a tool: the tool's input becomes
  the inner run's args, and the definition's `output` is a map of refs that
  becomes the tool's output fields.

  The inner run is one step in the outer execution. It runs in its own task,
  so its notifications go nowhere and a killed outer run takes it down too.

  Failures keep their kind: an inner `{:tool_result, _}` is returned as
  `{:error, _}`; an inner tool that raised, or a ref that didn't resolve,
  raises here so the outer step records a `:tool_error` too.
  """
  alias Karakuri.Executor
  alias Karakuri.Executor.Workflow

  def run(%Workflow{output: output} = workflow, args) when is_map(output) do
    execution =
      Task.async(fn -> Executor.execute(%Workflow{workflow | output: nil}, args) end)
      |> Task.await(:infinity)

    case execution.status do
      :completed ->
        case Executor.extract_input(output, execution.steps, args) do
          {:ok, outputs} -> {:ok, outputs}
          {:error, error} -> raise "#{workflow.name} output: #{inspect(error)}"
        end

      :failed ->
        failed = List.last(execution.steps)

        case failed.error do
          {:tool_result, reason} -> {:error, "#{failed.name}: #{describe(reason)}"}
          {:exit, reason} -> exit(reason)
          error -> raise "#{workflow.name} step #{failed.name} failed: #{inspect(error)}"
        end
    end
  end

  defp describe(reason) when is_binary(reason), do: reason
  defp describe(reason), do: inspect(reason)
end
