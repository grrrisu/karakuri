defmodule Karakuri.Designer.AgentTask do
  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Session

  # Per-token events (one per streamed chunk): too many to store. See
  # Jido.AI.Runtime.Event; thinking and tool-name chunks are :llm_delta too.
  @dropped_events [:llm_delta]

  @doc """
  Starts the agent and the task that drives it. The task's result goes to
  `registry`, which decides the session's outcome when the task ends.
  """
  def start(session, registry) do
    with {:ok, session} <- start_jido_agent(session) do
      task =
        Task.Supervisor.async_nolink(Karakuri.Designer.TaskSupervisor, fn ->
          run(session, registry)
        end)

      {:ok, %{session | agent_task: task}}
    end
  end

  defp run(session, registry) do
    case ask_stream(session, registry) do
      {:ok, %{request: request, events: events}} ->
        append_events(registry, session.id, events)
        agent_module().await(request, timeout: 60_000)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp start_jido_agent(session) do
    if agent_module().mocked?() do
      {:ok, %{session | agent_pid: self()}}
    else
      with {:ok, pid} <- agent_module().start_agent(session.id) do
        {:ok, %{session | agent_pid: pid}}
      end
    end
  end

  @doc """
  Stops the session's agent, if there is one, and clears `agent_pid`. An agent
  that is already gone is fine.
  """
  def stop_agent(%Session{agent_pid: nil} = session), do: session

  def stop_agent(session) do
    unless agent_module().mocked?(), do: agent_module().stop_agent(session.agent_pid)
    %{session | agent_pid: nil}
  end

  def ask_stream(session, registry) do
    agent_module().ask_stream(session.agent_pid, generate_prompt(session),
      tool_context: %{session_id: session.id, registry: registry}
    )
  end

  defp append_events(registry, session_id, events) do
    events
    |> Stream.reject(&(&1.kind in @dropped_events))
    |> Enum.each(fn event ->
      safe_get_and_update(registry, session_id, fn stored ->
        %{stored | messages: stored.messages ++ [event]}
      end)
    end)
  end

  defp safe_get_and_update(registry, id, changes) do
    Registry.get_and_update(registry, id, changes)
  catch
    :exit, {:noproc, _reason} -> {:error, :not_found}
  end

  defp agent_module do
    Application.get_env(:karakuri, :designer_agent_module, Karakuri.Designer.Agent)
  end

  defp generate_prompt(session) do
    """
    <requirement>
    #{session.requirement}
    </requirement>
    <sample_input>
    #{session.sample}
    </sample_input>
    """
  end
end
