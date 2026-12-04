defmodule Karakuri.Designer.AgentStopTest do
  # Swaps the global agent module, so it can't run alongside other tests.
  use ExUnit.Case, async: false

  alias Karakuri.Designer.Agent.FakeAgent
  alias Karakuri.Designer.AgentTask
  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Session

  setup do
    previous = Application.get_env(:karakuri, :designer_agent_module)
    Application.put_env(:karakuri, :designer_agent_module, FakeAgent)
    on_exit(fn -> Application.put_env(:karakuri, :designer_agent_module, previous) end)

    %{registry: start_supervised!({Registry, name: nil})}
  end

  test "the agent is stopped when its task ends", %{registry: registry} do
    {:ok, session} = Registry.create_session(registry, "Find the number", "42")
    agent_ref = Process.monitor(session.agent_pid)

    # :noproc when it was stopped before the monitor was set up
    assert_receive {:DOWN, ^agent_ref, :process, _pid, reason} when reason in [:killed, :noproc]

    _ = :sys.get_state(registry)
    {:ok, stored} = Registry.get_session(registry, session.id)
    assert stored.agent_pid == nil
    assert stored.agent_task == nil
    assert stored.status == :failed
  end

  test "clear stops running agents", %{registry: registry} do
    {:ok, session} = Registry.create_session(registry, "wait", "42")
    agent_ref = Process.monitor(session.agent_pid)
    refute_received {:DOWN, ^agent_ref, _, _, _}

    :ok = Registry.clear(registry)

    assert_receive {:DOWN, ^agent_ref, :process, _pid, :killed}
  end

  test "stopping an agent that is already gone is fine" do
    pid = spawn(fn -> :ok end)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}

    assert %Session{agent_pid: nil} = AgentTask.stop_agent(%Session{agent_pid: pid})
  end

  test "the real agent's stop returns an error for an agent that is gone" do
    pid = spawn(fn -> :ok end)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}

    assert {:error, :not_found} = Karakuri.Designer.Agent.stop_agent(pid)
  end
end
