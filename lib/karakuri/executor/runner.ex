defmodule Karakuri.Executor.Runner do
  @moduledoc """
  Runs stored workflows, one at a time, and keeps the last execution of each
  workflow by name.

  A run is `Karakuri.Executor.execute/3` in a task under
  `Karakuri.Executor.TaskSupervisor`. The interpreter notifies this process of
  every step; the runner updates its record of the run, then broadcasts the
  notification on the `"execution_event"` topic:

  | Message | When |
  | --- | --- |
  | `{:notify, :step_started, name, %Execution.Step{}}` | a step was announced |
  | `{:notify, :step_finished, name, %Execution.Step{}}` | it completed or failed |
  | `{:notify, :workflow_finished, name, %{status: :completed \\| :failed, output: output}}` | the run ended; `output` is `nil` when its ref didn't resolve, e.g. a failed run that stopped before the output's step |
  | `{:notify, :workflow_failed, name, reason}` | the run's task crashed |

  The only module of the executor that uses PubSub.
  """
  use GenServer

  alias Karakuri.Executor
  alias Karakuri.Executor.Execution
  alias Karakuri.Executor.WorkflowStore

  @topic "execution_event"

  @doc """
  Options: `name` (default `#{inspect(__MODULE__)}`, `nil` for none) and
  `store` (default `Karakuri.Executor.WorkflowStore`).
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, Keyword.get(opts, :store, WorkflowStore),
      name: Keyword.get(opts, :name, __MODULE__)
    )
  end

  @doc "Starts a run of the stored workflow `name` with `input`; one run at a time."
  def start(server \\ __MODULE__, name, input), do: GenServer.call(server, {:start, name, input})

  @doc "The last execution of the workflow `name`, or `nil`."
  def last_execution(server \\ __MODULE__, name),
    do: GenServer.call(server, {:last_execution, name})

  @doc "The executions of the workflow `name`; at most one, the last."
  def executions(server \\ __MODULE__, name), do: GenServer.call(server, {:executions, name})

  @impl true
  def init(store), do: {:ok, %{store: store, run: nil, executions: %{}}}

  @impl true
  def handle_call({:start, _name, _input}, _from, %{run: {_ref, _name_running}} = state),
    do: {:reply, {:error, :busy}, state}

  def handle_call({:start, name, input}, _from, state) do
    case WorkflowStore.get(state.store, name) do
      nil ->
        {:reply, {:error, :not_found}, state}

      workflow ->
        runner = self()

        task =
          Task.Supervisor.async_nolink(Karakuri.Executor.TaskSupervisor, fn ->
            Executor.execute(workflow, input, runner)
          end)

        execution = %Execution{workflow: workflow.name, status: :in_progress, steps: []}

        {:reply, :ok,
         %{
           state
           | run: {task.ref, workflow.name},
             executions: Map.put(state.executions, workflow.name, execution)
         }}
    end
  end

  def handle_call({:last_execution, name}, _from, state),
    do: {:reply, Map.get(state.executions, name), state}

  def handle_call({:executions, name}, _from, state) do
    {:reply, state.executions |> Map.get(name) |> List.wrap(), state}
  end

  # Notifications from the run: update, then broadcast.
  @impl true
  def handle_info({:notify, :step_started, name, step} = message, state) do
    state = update_execution(state, name, &%{&1 | steps: &1.steps ++ [step]})
    broadcast(message)
    {:noreply, state}
  end

  def handle_info({:notify, :step_finished, name, step} = message, state) do
    state = update_execution(state, name, &%{&1 | steps: List.replace_at(&1.steps, -1, step)})
    broadcast(message)
    {:noreply, state}
  end

  def handle_info(
        {:notify, :workflow_finished, name, %{status: status, output: output}} = message,
        state
      ) do
    state = update_execution(state, name, &%{&1 | status: status, output: output})
    broadcast(message)
    {:noreply, state}
  end

  # The task's result is the authoritative record of the run.
  def handle_info({ref, %Execution{} = execution}, %{run: {ref, _name}} = state) do
    Process.demonitor(ref, [:flush])

    {:noreply,
     %{state | run: nil, executions: Map.put(state.executions, execution.workflow, execution)}}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, %{run: {ref, name}} = state) do
    state = update_execution(%{state | run: nil}, name, &%{&1 | status: :failed})
    broadcast({:notify, :workflow_failed, name, reason})
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp update_execution(state, name, fun) do
    case Map.fetch(state.executions, name) do
      {:ok, execution} -> %{state | executions: Map.put(state.executions, name, fun.(execution))}
      :error -> state
    end
  end

  defp broadcast(message), do: Phoenix.PubSub.broadcast(Karakuri.PubSub, @topic, message)
end
