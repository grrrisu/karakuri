defmodule Karakuri.Designer.AgentTask do
  alias Karakuri.Designer.Agent, as: DesignerAgent
  alias Karakuri.Designer.Jido
  alias Karakuri.Designer.Registry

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
      agent_id = "designer-#{System.unique_integer([:positive])}"

      with {:ok, pid} <- Jido.start_agent(DesignerAgent, id: agent_id) do
        {:ok, %{session | agent_pid: pid}}
      end
    end
  end

  def ask_stream(session, registry) do
    agent_module().ask_stream(session.agent_pid, generate_prompt(session),
      tool_context: %{session_id: session.id, registry: registry}
    )
  end

  defp append_events(registry, session_id, events) do
    Enum.each(events, fn event ->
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
