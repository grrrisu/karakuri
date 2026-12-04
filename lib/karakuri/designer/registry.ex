defmodule Karakuri.Designer.Registry do
  @moduledoc """
  Holds the designer sessions (`%Karakuri.Designer.Session{}`) in memory, keyed by
  id, and the tasks that drive their agents.

  It is the only writer of sessions and the only process that broadcasts design
  events. Every write goes through `put_session/3`, which stores the session and
  then broadcasts what changed on `Karakuri.Designer.topic(session_id)`:

  | Message | When |
  | --- | --- |
  | `{:design_event, session_id, event}` | an agent event was forwarded (`:llm_delta`, `:checkpoint` and `:keepalive` are dropped before); the event is unchanged |
  | `{:design_checked, session_id, attempt}` | an attempt was recorded (`check_workflow`, or a failed `submit_workflow`); `attempt` is `%{spec, result, submitted?}` |
  | `{:design_ended, session_id, status}` | the session left `:running`; `status` is `:completed`, `:impossible` or `:failed`. Sent exactly once per session. |
  | `{:design_saved, session_id, workflow_name}` | `save_workflow` stored the workflow under `workflow_name` |

  Events are narrative for the UI. Decisions are made from the session only.
  """
  use GenServer
  require Logger

  alias Karakuri.Designer
  alias Karakuri.Designer.AgentTask
  alias Karakuri.Designer.Session

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    sessions = Keyword.get(opts, :sessions, %{})
    GenServer.start_link(__MODULE__, sessions, name: name)
  end

  @doc "Creates a new `:running` session with a generated id and starts its agent."
  def create_session(server \\ __MODULE__, requirement, sample) do
    GenServer.call(server, {:create_session, requirement, sample})
  end

  @doc "Returns the session with the given id."
  def get_session(server \\ __MODULE__, id) do
    GenServer.call(server, {:get_session, id})
  end

  @doc "Clears all sessions, stopping their tasks and agents."
  def clear(server \\ __MODULE__) do
    GenServer.call(server, :clear)
  end

  @doc """
  Finds the session, updates it and returns the updated session.

  `changes` is either a keyword list / map of fields or a function receiving the session.
  The function returns the updated session, or `{:error, reason}` to write nothing and
  return `{:error, reason}`.
  """
  def get_and_update(server \\ __MODULE__, id, changes) do
    GenServer.call(server, {:get_and_update, id, changes})
  end

  @doc """
  Records an event from the session's agent and broadcasts it. A cast, so a slow
  Registry never blocks the agent's stream.
  """
  def agent_event(server \\ __MODULE__, session_id, event) do
    GenServer.cast(server, {:agent_event, session_id, event})
  end

  @doc """
  The pid of the task driving the session's agent, or `nil` once it has ended.
  For tests and tooling, e.g. to release the mock agent's "wait" scenario.
  """
  def agent_task_pid(server \\ __MODULE__, session_id) do
    GenServer.call(server, {:agent_task_pid, session_id})
  end

  @impl true
  def init(sessions), do: {:ok, %{sessions: sessions, tasks: %{}}}

  @impl true
  def handle_call({:create_session, requirement, sample}, _from, state) do
    session = %Session{id: Ecto.UUID.generate(), requirement: requirement, sample: sample}

    case AgentTask.start(session, self()) do
      {:ok, session, task} ->
        state = %{
          state
          | sessions: Map.put(state.sessions, session.id, session),
            tasks: Map.put(state.tasks, task.ref, {session.id, task})
        }

        {:reply, {:ok, session}, state}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:agent_task_pid, session_id}, _from, state) do
    pid =
      Enum.find_value(state.tasks, fn
        {_ref, {^session_id, task}} -> task.pid
        _entry -> nil
      end)

    {:reply, pid, state}
  end

  def handle_call({:get_session, id}, _from, state) do
    case Map.fetch(state.sessions, id) do
      {:ok, session} -> {:reply, {:ok, session}, state}
      :error -> {:reply, {:error, :not_found}, state}
    end
  end

  def handle_call({:get_and_update, session_id, changes}, _from, state) do
    with {:ok, session} <- fetch(state, session_id),
         {:ok, updated} <- apply_changes(session, changes) do
      {:reply, {:ok, updated}, put_session(state, session, updated)}
    else
      error -> {:reply, error, state}
    end
  end

  def handle_call(:clear, _from, state) do
    shutdown(state)
    {:reply, :ok, %{sessions: %{}, tasks: %{}}}
  end

  @impl true
  def handle_cast({:agent_event, session_id, event}, state) do
    case fetch(state, session_id) do
      {:ok, session} ->
        state = %{state | sessions: Map.put(state.sessions, session_id, append(session, event))}
        broadcast(session_id, {:design_event, session_id, event})
        {:noreply, state}

      {:error, :not_found} ->
        {:noreply, state}
    end
  end

  # The agent task finished. A session only completes through submit_workflow or
  # report_impossible, so one that is still running has failed.
  @impl true
  def handle_info({task_ref, result}, state) when is_reference(task_ref) do
    Process.demonitor(task_ref, [:flush])

    reason =
      case result do
        {:error, reason} -> "agent failed: #{inspect(reason)}"
        _result -> "agent ended without submitting"
      end

    {:noreply, agent_task_ended(state, task_ref, reason)}
  end

  def handle_info({:DOWN, task_ref, :process, _pid, reason}, state) do
    {:noreply, agent_task_ended(state, task_ref, "agent crashed: #{inspect(reason)}")}
  end

  def handle_info(message, state) do
    Logger.debug("#{inspect(__MODULE__)} ignored #{inspect(message)}")
    {:noreply, state}
  end

  @impl true
  def terminate(_reason, state) do
    shutdown(state)
    :ok
  end

  defp fetch(state, session_id) do
    case Map.fetch(state.sessions, session_id) do
      {:ok, session} -> {:ok, session}
      :error -> {:error, :not_found}
    end
  end

  defp agent_task_ended(state, task_ref, reason) do
    {entry, tasks} = Map.pop(state.tasks, task_ref)
    state = %{state | tasks: tasks}

    with {session_id, _task} <- entry,
         {:ok, session} <- fetch(state, session_id) do
      put_session(state, session, end_agent(session, reason))
    else
      _ -> state
    end
  end

  defp end_agent(session, reason) do
    session = AgentTask.stop_agent(session)

    if session.status == :running,
      do: %{session | status: :failed, reason: reason},
      else: session
  end

  # The only place sessions are written after creation: store, then broadcast what changed.
  defp put_session(state, old, new) do
    state = %{state | sessions: Map.put(state.sessions, new.id, new)}
    Enum.each(changes(old, new), &broadcast(new.id, &1))
    state
  end

  defp changes(old, new) do
    checked =
      if length(new.attempts) > length(old.attempts),
        do: [{:design_checked, new.id, hd(new.attempts)}],
        else: []

    ended =
      if old.status == :running and new.status != :running,
        do: [{:design_ended, new.id, new.status}],
        else: []

    saved =
      if is_nil(old.saved_as) and new.saved_as,
        do: [{:design_saved, new.id, new.saved_as}],
        else: []

    checked ++ ended ++ saved
  end

  defp broadcast(session_id, message) do
    Phoenix.PubSub.broadcast(Karakuri.PubSub, Designer.topic(session_id), message)
  end

  # Thinking signatures are encrypted and useless to us; the broadcast keeps them.
  defp append(session, %{data: %{} = data} = event),
    do: %{
      session
      | messages: session.messages ++ [%{event | data: Map.delete(data, :reasoning_details)}]
    }

  defp append(session, event), do: %{session | messages: session.messages ++ [event]}

  defp apply_changes(session, fun) when is_function(fun, 1) do
    case fun.(session) do
      %Session{id: id} = updated when id == session.id -> {:ok, updated}
      {:error, _reason} = error -> error
      _ -> {:error, :invalid_update}
    end
  end

  defp apply_changes(session, changes) when is_list(changes) or is_map(changes) do
    if Enum.any?(changes, fn {key, _} -> key == :id end) do
      {:error, :invalid_update}
    else
      {:ok, struct!(session, changes)}
    end
  rescue
    KeyError -> {:error, :invalid_update}
  end

  defp shutdown(state) do
    Enum.each(state.tasks, fn {_ref, {_session_id, task}} -> Task.shutdown(task, :brutal_kill) end)

    Enum.each(state.sessions, fn {_id, session} -> AgentTask.stop_agent(session) end)
  end
end
