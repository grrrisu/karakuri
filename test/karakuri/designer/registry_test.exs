defmodule Karakuri.Designer.RegistryTest do
  use ExUnit.Case, async: true

  alias Karakuri.Designer
  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Session

  @requirement "Find the answer to life"
  @sample "The answer is 42"

  setup do
    registry = start_supervised!({Registry, name: nil})
    %{registry: registry}
  end

  @dropped_kinds [:llm_delta, :checkpoint, :keepalive]

  # Starts a session whose mock agent waits, subscribes to its topic, then lets the
  # agent go, so no event is missed.
  defp start_design(registry, requirement) do
    {:ok, session} = Registry.create_session(registry, "wait: " <> requirement, @sample)
    Phoenix.PubSub.subscribe(Karakuri.PubSub, Designer.topic(session.id))

    {_ref, {_id, task}} =
      Enum.find(:sys.get_state(registry).tasks, fn {_ref, {id, _task}} -> id == session.id end)

    send(task.pid, :go)
    session
  end

  # The :design_checked and :design_ended messages, in the order they were sent,
  # up to and including :design_ended.
  defp outcome_messages(id) do
    receive do
      {:design_checked, ^id, attempt} ->
        [{:checked, attempt.result.status} | outcome_messages(id)]

      {:design_ended, ^id, status} ->
        [{:ended, status}]
    after
      5_000 -> flunk("no :design_ended for #{id}")
    end
  end

  # Waits for the end of the agent's stream, then returns the stored session.
  defp await_stream(registry, id) do
    assert_receive {:design_event, ^id, %{kind: :request_completed}}, 5_000
    {:ok, session} = Registry.get_session(registry, id)
    session
  end

  describe "create_session/3 with the mock agent" do
    test "starts a running session and its agent", %{registry: registry} do
      session = start_design(registry, @requirement)

      assert is_binary(session.id)
      assert session.requirement == "wait: " <> @requirement
      assert session.sample == @sample
      assert session.status == :running
      assert session.checks_left == Session.check_budget()
      assert session.attempts == []
      assert is_pid(session.agent_pid)

      assert {:ended, :completed} in outcome_messages(session.id)
    end

    test "the happy path is broadcast in order and ends completed", %{registry: registry} do
      %{id: id} = start_design(registry, @requirement)

      assert_receive {:design_event, ^id, %{kind: :request_started}}

      assert outcome_messages(id) == [
               {:checked, "invalid"},
               {:checked, "passed"},
               {:ended, :completed}
             ]

      stored = await_stream(registry, id)
      assert stored.status == :completed
      assert stored.workflow.name == "find_number"
      assert stored.execution.output == "42"
      assert [%{result: %{status: "passed"}}, %{result: %{status: "invalid"}}] = stored.attempts
      assert stored.checks_left == Session.check_budget() - 2

      assert Enum.map(stored.messages, & &1.kind) ==
               ([:request_started, :llm_started] ++
                  List.duplicate([:tool_started, :tool_completed], 3) ++ [:request_completed])
               |> List.flatten()
    end

    test "dropped events are neither broadcast nor stored", %{registry: registry} do
      %{id: id} = start_design(registry, @requirement)
      stored = await_stream(registry, id)

      refute Enum.any?(stored.messages, &(&1.kind in @dropped_kinds))

      for kind <- @dropped_kinds do
        refute_received {:design_event, ^id, %{kind: ^kind}}
      end
    end

    test "an impossible requirement ends impossible, once", %{registry: registry} do
      %{id: id} = start_design(registry, "This is impossible")

      assert outcome_messages(id) == [{:ended, :impossible}]

      stored = await_stream(registry, id)
      assert stored.status == :impossible
      assert stored.reason == "The text is in a PDF."
      assert stored.suggested_tools == ["pdf2text"]

      refute_receive {:design_ended, ^id, _status}, 200
    end

    test "an agent that ends without submitting leaves the session failed, once", %{
      registry: registry
    } do
      %{id: id} = start_design(registry, "Try, then give up")

      assert outcome_messages(id) == [{:checked, "invalid"}, {:ended, :failed}]

      {:ok, stored} = Registry.get_session(registry, id)
      assert stored.status == :failed
      assert stored.reason == "agent ended without submitting"
      assert [%{result: %{status: "invalid"}}] = stored.attempts

      refute_receive {:design_ended, ^id, _status}, 200
    end

    test "generates unique ids", %{registry: registry} do
      a = start_design(registry, @requirement)
      b = start_design(registry, @requirement)

      refute a.id == b.id

      assert {:ended, :completed} in outcome_messages(a.id)
      assert {:ended, :completed} in outcome_messages(b.id)
    end
  end

  describe "agent_event/3" do
    setup do
      session = %Session{id: "session-1", requirement: @requirement, sample: @sample}

      registry =
        start_supervised!({Registry, name: nil, sessions: %{session.id => session}}, id: :seeded)

      Phoenix.PubSub.subscribe(Karakuri.PubSub, Designer.topic(session.id))
      %{registry: registry, session: session}
    end

    test "stores the event without reasoning_details and broadcasts it unchanged", %{
      registry: registry,
      session: session
    } do
      event = %{
        kind: :llm_completed,
        data: %{
          text: "",
          thinking_content: "Let me think.",
          reasoning_details: [%{signature: "x"}]
        }
      }

      Registry.agent_event(registry, session.id, event)

      assert_receive {:design_event, "session-1", ^event}
      {:ok, stored} = Registry.get_session(registry, session.id)

      assert [%{kind: :llm_completed, data: %{thinking_content: "Let me think."} = data}] =
               stored.messages

      refute Map.has_key?(data, :reasoning_details)
    end

    test "ignores events for an unknown session", %{registry: registry, session: session} do
      Registry.agent_event(registry, "unknown", %{kind: :llm_started, data: %{}})
      assert {:ok, ^session} = Registry.get_session(registry, session.id)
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
