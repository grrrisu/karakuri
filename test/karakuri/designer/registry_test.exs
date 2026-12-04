defmodule Karakuri.Designer.RegistryTest do
  use ExUnit.Case, async: true

  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Session

  @requirement "Find the answer to life"
  @sample "The answer is 42"

  setup do
    registry = start_supervised!({Registry, name: nil})
    %{registry: registry}
  end

  # Waits for the session's agent task to end, then for the Registry to handle its result.
  defp await_agent(registry, session) do
    ref = Process.monitor(session.agent_task.pid)
    # :noproc when the task ended before the monitor was set up
    assert_receive {:DOWN, ^ref, :process, _pid, reason} when reason in [:normal, :noproc],
                   5_000

    _ = :sys.get_state(registry)
    {:ok, stored} = Registry.get_session(registry, session.id)
    stored
  end

  describe "create_session/3 with the mock agent" do
    test "starts a running session and its agent", %{registry: registry} do
      assert {:ok, %Session{} = session} =
               Registry.create_session(registry, @requirement, @sample)

      assert is_binary(session.id)
      assert session.requirement == @requirement
      assert session.sample == @sample
      assert session.status == :running
      assert session.checks_left == Session.check_budget()
      assert session.attempts == []
      assert %Task{} = session.agent_task
      assert is_pid(session.agent_pid)

      await_agent(registry, session)
    end

    test "the happy path ends completed through submit_workflow", %{registry: registry} do
      {:ok, session} = Registry.create_session(registry, @requirement, @sample)
      stored = await_agent(registry, session)

      assert stored.status == :completed
      assert stored.workflow.name == "find_number"
      assert stored.execution.output == "42"
      assert [%{result: %{status: "passed"}}, %{result: %{status: "invalid"}}] = stored.attempts
      assert stored.checks_left == Session.check_budget() - 2
      assert stored.agent_task == nil

      # The mock also emits two :llm_delta events; they are not stored.
      assert Enum.map(stored.messages, & &1.kind) == [
               :request_started,
               :llm_started,
               :request_completed
             ]
    end

    test "an impossible requirement ends impossible", %{registry: registry} do
      {:ok, session} = Registry.create_session(registry, "This is impossible", @sample)
      stored = await_agent(registry, session)

      assert stored.status == :impossible
      assert stored.reason == "The text is in a PDF."
      assert stored.suggested_tools == ["pdf2text"]
    end

    test "an agent that ends without submitting leaves the session failed", %{
      registry: registry
    } do
      {:ok, session} = Registry.create_session(registry, "Try, then give up", @sample)
      stored = await_agent(registry, session)

      assert stored.status == :failed
      assert stored.reason == "agent ended without submitting"
      assert [%{result: %{status: "invalid"}}] = stored.attempts
    end

    test "generates unique ids", %{registry: registry} do
      {:ok, a} = Registry.create_session(registry, @requirement, @sample)
      {:ok, b} = Registry.create_session(registry, @requirement, @sample)

      refute a.id == b.id

      await_agent(registry, a)
      await_agent(registry, b)
    end
  end

  describe "get_and_update/3" do
    setup do
      session = %Session{id: "session-1", requirement: @requirement, sample: @sample}

      registry =
        start_supervised!({Registry, name: nil, sessions: %{session.id => session}}, id: :seeded)

      %{registry: registry, session: session}
    end

    test "updates with a keyword list and stores the result", %{
      registry: registry,
      session: session
    } do
      assert {:ok, updated} =
               Registry.get_and_update(registry, session.id, reason: "x", status: :failed)

      assert updated.reason == "x"
      assert updated.status == :failed
      assert {:ok, stored} = Registry.get_session(registry, session.id)
      assert stored.reason == "x"
    end

    test "updates with a function", %{registry: registry, session: session} do
      assert {:ok, updated} =
               Registry.get_and_update(
                 registry,
                 session.id,
                 &%{&1 | checks_left: &1.checks_left - 1}
               )

      assert updated.checks_left == Session.check_budget() - 1
      assert {:ok, stored} = Registry.get_session(registry, session.id)
      assert stored.checks_left == Session.check_budget() - 1
    end

    test "a function returning an error writes nothing", %{registry: registry, session: session} do
      assert {:error, :nope} =
               Registry.get_and_update(registry, session.id, fn _ -> {:error, :nope} end)

      assert {:ok, ^session} = Registry.get_session(registry, session.id)
    end

    test "returns not_found for an unknown id", %{registry: registry} do
      assert {:error, :not_found} = Registry.get_and_update(registry, "unknown", reason: "x")
    end

    test "rejects unknown fields and id changes", %{registry: registry, session: session} do
      assert {:error, :invalid_update} = Registry.get_and_update(registry, session.id, foo: 1)
      assert {:error, :invalid_update} = Registry.get_and_update(registry, session.id, id: "x")

      assert {:error, :invalid_update} =
               Registry.get_and_update(registry, session.id, &%{&1 | id: "x"})

      assert {:ok, ^session} = Registry.get_session(registry, session.id)
    end

    test "stray messages don't crash it or change sessions", %{
      registry: registry,
      session: session
    } do
      send(registry, {make_ref(), :late_result})
      send(registry, :stray)
      send(registry, {:unexpected, "message"})

      assert {:ok, ^session} = Registry.get_session(registry, session.id)
    end
  end

  describe "clear/1" do
    test "removes all sessions and ignores late notifications", %{registry: registry} do
      {:ok, session} = Registry.create_session(registry, @requirement, @sample)

      assert :ok = Registry.clear(registry)
      assert {:error, :not_found} = Registry.get_session(registry, session.id)

      send(registry, {make_ref(), session})

      assert {:error, :not_found} = Registry.get_session(registry, session.id)
    end
  end
end
