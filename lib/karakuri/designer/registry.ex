defmodule Karakuri.Designer.Registry do
  @moduledoc """
  Holds the designer sessions (`%Karakuri.Designer.Session{}`) in memory, keyed by id.
  """
  use GenServer
  require Logger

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

  @doc "Clears all sessions."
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

  @impl true
  def init(sessions), do: {:ok, sessions}

  @impl true
  def handle_call({:create_session, requirement, sample}, _from, sessions) do
    session = %Session{id: Ecto.UUID.generate(), requirement: requirement, sample: sample}

    case AgentTask.start(session, self()) do
      {:ok, session} -> {:reply, {:ok, session}, Map.put(sessions, session.id, session)}
      {:error, reason} -> {:reply, {:error, reason}, sessions}
    end
  end

  def handle_call({:get_session, id}, _from, sessions) do
    case Map.fetch(sessions, id) do
      {:ok, session} -> {:reply, {:ok, session}, sessions}
      :error -> {:reply, {:error, :not_found}, sessions}
    end
  end

  def handle_call({:get_and_update, session_id, changes}, _from, sessions) do
    case update_session(sessions, session_id, changes) do
      {:error, reason} -> {:reply, {:error, reason}, sessions}
      {:ok, updated, sessions} -> {:reply, {:ok, updated}, sessions}
    end
  end

  def handle_call(:clear, _from, sessions) do
    shutdown_session_tasks(sessions)
    {:reply, :ok, %{}}
  end

  @impl true
  def terminate(_reason, sessions) do
    shutdown_session_tasks(sessions)
    :ok
  end

  # The agent task finished. A session only completes through submit_workflow or
  # report_impossible, so one that is still running has failed.
  @impl true
  def handle_info({task_ref, result}, sessions) when is_reference(task_ref) do
    Process.demonitor(task_ref, [:flush])

    reason =
      case result do
        {:error, reason} -> "agent failed: #{inspect(reason)}"
        _result -> "agent ended without submitting"
      end

    {:noreply, agent_task_ended(sessions, task_ref, reason)}
  end

  def handle_info({:DOWN, task_ref, :process, _pid, reason}, sessions) do
    {:noreply, agent_task_ended(sessions, task_ref, "agent crashed: #{inspect(reason)}")}
  end

  def handle_info(message, sessions) do
    Logger.debug("#{inspect(__MODULE__)} ignored #{inspect(message)}")
    {:noreply, sessions}
  end

  defp update_session(sessions, session_id, changes) do
    with {:ok, session} <- Map.fetch(sessions, session_id),
         {:ok, updated} <- apply_changes(session, changes) do
      {:ok, updated, Map.put(sessions, session_id, updated)}
    else
      :error -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  defp agent_task_ended(sessions, task_ref, reason) do
    session =
      Enum.find_value(sessions, fn
        {session_id, %Session{agent_task: %Task{ref: ^task_ref}}} -> session_id
        _entry -> nil
      end)

    case session do
      nil -> sessions
      session_id -> Map.update!(sessions, session_id, &end_agent_task(&1, reason))
    end
  end

  defp end_agent_task(session, reason) do
    session = %{AgentTask.stop_agent(session) | agent_task: nil}

    if session.status == :running,
      do: %{session | status: :failed, reason: reason},
      else: session
  end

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

  defp shutdown_session_tasks(sessions) do
    Enum.each(sessions, fn {_id, session} ->
      if session.agent_task, do: Task.shutdown(session.agent_task, :brutal_kill)
      AgentTask.stop_agent(session)
    end)
  end
end
