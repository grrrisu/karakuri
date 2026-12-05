defmodule Karakuri.Executor do
  @moduledoc """
  The interpreter: walks a workflow's steps in order, calls each step's tool
  with its resolved input, and halts at the first failure. Returns the
  `%Execution{}` and notifies `pid` (default: the caller) of every step:

      {:notify, :step_started, workflow_name, %Execution.Step{}}
      {:notify, :step_finished, workflow_name, %Execution.Step{}}
      {:notify, :workflow_finished, workflow_name, %{status: status, output: output}}

  Every step that finishes was announced first, also when its input doesn't
  resolve.
  """
  alias Karakuri.Executor.Execution
  alias Karakuri.Executor.Execution.Step
  alias Karakuri.Executor.Workflow

  def execute(%Workflow{} = workflow, %{} = args, pid \\ nil) do
    pid = pid || self()

    {status, steps} =
      Enum.reduce_while(workflow.steps, {:completed, []}, fn workflow_step, {_status, executed} ->
        step = execute_step(workflow.name, workflow_step, executed, args, pid)
        notify(pid, :step_finished, workflow.name, step)

        if step.status == :completed,
          do: {:cont, {:completed, [step | executed]}},
          else: {:halt, {:failed, [step | executed]}}
      end)

    output = final_output(workflow.output, steps, args)
    notify(pid, :workflow_finished, workflow.name, %{status: status, output: output})

    %Execution{
      workflow: workflow.name,
      status: status,
      steps: Enum.reverse(steps),
      output: output
    }
  end

  @doc """
  Resolves a step's input against the completed steps and the run's args.
  Returns `{:ok, input}` or `{:error, {:input_error, %{ref: ref, problem: problem}}}`,
  where `problem` is `:missing_arg`, `:unknown_step` or `:missing_field`.
  """
  def extract_input(input, executed_steps, args) do
    Enum.reduce_while(input, {:ok, %{}}, fn {key, value}, {:ok, acc} ->
      case resolve(value, executed_steps, args) do
        {:ok, resolved} -> {:cont, {:ok, Map.put(acc, key, resolved)}}
        {:error, problem} -> {:halt, {:error, {:input_error, %{ref: value, problem: problem}}}}
      end
    end)
  end

  defp resolve({:args, name}, _executed_steps, args) do
    case Map.fetch(args, name) do
      {:ok, value} -> {:ok, value}
      :error -> {:error, :missing_arg}
    end
  end

  defp resolve({:ref, step_name, field}, executed_steps, _args) do
    case Enum.find(executed_steps, &(&1.name == step_name)) do
      nil ->
        {:error, :unknown_step}

      step ->
        case Map.fetch(step.output, field) do
          {:ok, value} -> {:ok, value}
          :error -> {:error, :missing_field}
        end
    end
  end

  defp resolve(literal, _executed_steps, _args), do: {:ok, literal}

  # Announced before the input is resolved, so an input error finishes a step
  # that was started.
  defp execute_step(workflow_name, workflow_step, executed_steps, args, pid) do
    step = %Step{name: workflow_step.name, status: :in_progress, started_at: DateTime.utc_now()}
    notify(pid, :step_started, workflow_name, step)

    case extract_input(workflow_step.input, executed_steps, args) do
      {:ok, input} -> call_tool(workflow_step.tool, %{step | input: input})
      {:error, reason} -> failed(step, reason)
    end
  end

  # A tool that raises is a bug ({:tool_error, _}), one that returns an error
  # is a result ({:tool_result, _}).
  defp call_tool(tool, %Step{input: input} = step) do
    case tool.execute(input) do
      {:ok, output} -> %Step{step | output: output, status: :completed, finished_at: now()}
      {:error, reason} -> failed(step, {:tool_result, reason})
    end
  catch
    :error, reason ->
      failed(step, {:tool_error, Exception.format(:error, reason, __STACKTRACE__)})

    :exit, reason ->
      failed(step, {:exit, reason})
  end

  defp failed(%Step{} = step, error),
    do: %Step{step | error: error, status: :failed, finished_at: now()}

  defp now, do: DateTime.utc_now()

  defp notify(pid, event, workflow_name, payload) do
    send(pid, {:notify, event, workflow_name, payload})
  end

  # A single ref gives its value; named refs give a map of the names whose ref
  # resolved (a failed run may have only some), or `nil` for none.
  defp final_output(nil, _executed_steps, _args), do: nil

  defp final_output(named, executed_steps, args) when is_list(named) do
    named
    |> Enum.flat_map(fn {name, ref} ->
      case resolve(ref, executed_steps, args) do
        {:ok, value} -> [{name, value}]
        {:error, _problem} -> []
      end
    end)
    |> case do
      [] -> nil
      values -> Map.new(values)
    end
  end

  defp final_output(ref, executed_steps, args) do
    case resolve(ref, executed_steps, args) do
      {:ok, value} -> value
      {:error, _problem} -> nil
    end
  end
end
