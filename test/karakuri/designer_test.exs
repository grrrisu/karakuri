defmodule Karakuri.DesignerTest do
  use ExUnit.Case, async: true

  alias Karakuri.Designer
  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Session
  alias Karakuri.Executor.Server
  alias Karakuri.Executor.Workflow

  @session_id "session-1"
  @sample "The answer is 42"

  @valid_spec Jason.encode!(%{
                name: "find_number",
                input: "text",
                steps: [
                  %{
                    name: "number",
                    tool: "regex@1",
                    input: %{text: ["args", "text"], pattern: "\\d+"}
                  }
                ],
                output: ["ref", "number", "match"]
              })

  @invalid_spec String.replace(@valid_spec, "regex@1", "regexp@1")
  @failing_spec String.replace(@valid_spec, "\\\\d+", "Total: (\\\\d+)")

  # Sessions are seeded into the Registry directly, so no agent runs.
  setup do
    session = %Session{id: @session_id, requirement: "Find the answer", sample: @sample}
    registry = start_supervised!({Registry, name: nil, sessions: %{@session_id => session}})
    %{registry: registry}
  end

  defp session(registry) do
    {:ok, session} = Registry.get_session(registry, @session_id)
    session
  end

  describe "check_workflow/3" do
    test "a retry runs the new spec", %{registry: registry} do
      assert {:ok, %{status: "invalid", errors: [_ | _]}} =
               Designer.check_workflow(@session_id, @invalid_spec, registry)

      assert {:ok, %{status: "passed", output: "42"}} =
               Designer.check_workflow(@session_id, @valid_spec, registry)
    end

    test "uses the session's sample", %{registry: registry} do
      assert {:ok,
              %{
                status: "passed",
                output: "42",
                steps: [%{name: "number", output: %{match: "42"}}]
              }} =
               Designer.check_workflow(@session_id, @valid_spec, registry)
    end

    test "a failing dry run names the failed step", %{registry: registry} do
      assert {:ok, %{status: "failed", failed_step: "number", error: "tool_result: no match"}} =
               Designer.check_workflow(@session_id, @failing_spec, registry)

      assert session(registry).status == :running
    end

    test "spends the budget and records each attempt, newest first", %{registry: registry} do
      assert {:ok, %{checks_left: 2}} =
               Designer.check_workflow(@session_id, @invalid_spec, registry)

      assert {:ok, %{checks_left: 1}} =
               Designer.check_workflow(@session_id, @failing_spec, registry)

      assert {:ok, %{checks_left: 0}} =
               Designer.check_workflow(@session_id, @valid_spec, registry)

      assert {:ok, %{status: "refused", reason: "check budget exhausted (3 of 3 used)"}} =
               Designer.check_workflow(@session_id, @valid_spec, registry)

      session = session(registry)
      assert session.checks_left == 0
      assert session.status == :running

      assert [
               %{spec: @valid_spec, result: %{status: "passed"}},
               %{spec: @failing_spec, result: %{status: "failed"}},
               %{spec: @invalid_spec, result: %{status: "invalid"}}
             ] = session.attempts
    end

    test "an unknown session is an error", %{registry: registry} do
      assert {:error, :not_found} = Designer.check_workflow("unknown", @valid_spec, registry)
    end
  end

  describe "submit_workflow/3" do
    test "a submit without a passed check is refused at no cost", %{registry: registry} do
      assert {:ok,
              %{
                status: "refused",
                reason: "submit a spec only after check_workflow passed for it",
                accepted: false
              }} = Designer.submit_workflow(@session_id, @valid_spec, registry)

      # A failed check doesn't count either.
      Designer.check_workflow(@session_id, @failing_spec, registry)

      assert {:ok, %{status: "refused", accepted: false}} =
               Designer.submit_workflow(@session_id, @failing_spec, registry)

      session = session(registry)
      assert session.status == :running
      assert session.checks_left == 2
      assert length(session.attempts) == 1
    end

    test "the same spec, reformatted, is accepted after it passed", %{registry: registry} do
      assert {:ok, %{status: "passed"}} =
               Designer.check_workflow(@session_id, @valid_spec, registry)

      reformatted = reformat(@valid_spec)
      refute reformatted == @valid_spec

      assert {:ok, %{accepted: true}} =
               Designer.submit_workflow(@session_id, reformatted, registry)

      session = session(registry)
      assert session.status == :completed
      assert session.workflow.name == "find_number"
      assert session.execution.output == "42"
    end

    test "a different spec than the one that passed is refused", %{registry: registry} do
      other_spec = String.replace(@valid_spec, "find_number", "other_name")
      Designer.check_workflow(@session_id, @valid_spec, registry)

      assert {:ok, %{status: "refused", accepted: false}} =
               Designer.submit_workflow(@session_id, other_spec, registry)

      assert session(registry).status == :running
    end

    test "a failing submit spends a check and records the attempt", %{registry: registry} do
      # A spec that doesn't decode can't be matched to a check, so it is run and fails.
      assert {:ok, %{accepted: false, status: "invalid", checks_left: 2}} =
               Designer.submit_workflow(@session_id, "{not json", registry)

      session = session(registry)
      assert session.status == :running
      assert session.workflow == nil
      assert session.checks_left == 2

      assert [%{spec: "{not json", submitted?: true, result: %{status: "invalid"}}] =
               session.attempts
    end

    test "a failing submit with no checks left fails the session", %{registry: registry} do
      for _ <- 1..3, do: Designer.check_workflow(@session_id, @failing_spec, registry)

      assert {:ok,
              %{
                status: "refused",
                reason: "check budget exhausted (3 of 3 used)",
                accepted: false
              }} = Designer.submit_workflow(@session_id, "{not json", registry)

      session = session(registry)
      assert session.status == :failed
      assert session.reason == "check budget exhausted"
      assert [%{submitted?: true} | _] = session.attempts
    end

    test "a passing submit is free, even with no checks left", %{registry: registry} do
      Designer.check_workflow(@session_id, @invalid_spec, registry)
      Designer.check_workflow(@session_id, @failing_spec, registry)

      assert {:ok, %{status: "passed", checks_left: 0}} =
               Designer.check_workflow(@session_id, @valid_spec, registry)

      assert {:ok, %{accepted: true}} =
               Designer.submit_workflow(@session_id, @valid_spec, registry)

      session = session(registry)
      assert session.status == :completed
      assert session.checks_left == 0
      assert length(session.attempts) == 3
    end

    test "check and submit are refused after completion", %{registry: registry} do
      complete(registry)

      assert {:ok, %{status: "refused", reason: "session is completed"}} =
               Designer.check_workflow(@session_id, @valid_spec, registry)

      assert {:ok, %{status: "refused", accepted: false}} =
               Designer.submit_workflow(@session_id, @valid_spec, registry)

      assert session(registry).checks_left == 2
    end
  end

  describe "report_impossible/4" do
    test "ends the session as impossible", %{registry: registry} do
      assert {:ok, %{accepted: true}} =
               Designer.report_impossible(@session_id, "It's a PDF.", ["pdf2text"], registry)

      session = session(registry)
      assert session.status == :impossible
      assert session.reason == "It's a PDF."
      assert session.suggested_tools == ["pdf2text"]

      assert {:ok, %{status: "refused", reason: "session is impossible"}} =
               Designer.report_impossible(@session_id, "again", [], registry)
    end
  end

  describe "save_workflow/4" do
    setup do
      %{server: start_supervised!({Server, name: nil})}
    end

    test "stores the workflow under the model's name", %{registry: registry, server: server} do
      complete(registry)
      Phoenix.PubSub.subscribe(Karakuri.PubSub, Designer.topic(@session_id))

      assert {:ok, "find_number"} = Designer.save_workflow(@session_id, nil, registry, server)

      assert %Workflow{name: "find_number"} = Server.get_workflow(server, "find_number")
      assert session(registry).saved_as == "find_number"
      assert_receive {:design_saved, @session_id, "find_number"}
    end

    test "refuses an existing name and changes nothing", %{registry: registry, server: server} do
      complete(registry)
      existing = %Workflow{name: "find_number", input: "text"}
      :ok = Server.add_workflow(server, existing)

      assert {:error, :already_exists} =
               Designer.save_workflow(@session_id, nil, registry, server)

      assert Server.get_workflow(server, "find_number") == existing
      assert session(registry).saved_as == nil
    end

    test "a new name changes only the workflow's name", %{registry: registry, server: server} do
      complete(registry)

      assert {:ok, "answer_finder"} =
               Designer.save_workflow(@session_id, "answer_finder", registry, server)

      saved = Server.get_workflow(server, "answer_finder")
      original = session(registry).workflow
      assert saved == %{original | name: "answer_finder"}
      assert Server.get_workflow(server, "find_number") == nil
    end

    test "an invalid name is refused", %{registry: registry, server: server} do
      complete(registry)

      for name <- ["Answer", "1st", "with space", "a-b", "", String.duplicate("a", 65), :atom] do
        assert {:error, :invalid_name} =
                 Designer.save_workflow(@session_id, name, registry, server)
      end

      assert session(registry).saved_as == nil
    end

    test "an invalid model name is refused", %{registry: registry, server: server} do
      complete(registry)

      {:ok, _session} =
        Registry.get_and_update(registry, @session_id, &put_in(&1.workflow.name, "Find Number"))

      assert {:error, :invalid_name} = Designer.save_workflow(@session_id, nil, registry, server)

      assert {:ok, "find_number"} =
               Designer.save_workflow(@session_id, "find_number", registry, server)
    end

    test "only a completed session can be saved", %{registry: registry, server: server} do
      assert {:error, :not_completed} = Designer.save_workflow(@session_id, nil, registry, server)
    end

    test "a session is saved once", %{registry: registry, server: server} do
      complete(registry)
      assert {:ok, _name} = Designer.save_workflow(@session_id, nil, registry, server)

      assert {:error, :already_saved} =
               Designer.save_workflow(@session_id, "another_name", registry, server)
    end

    test "the saved workflow runs on the executor without the designer", %{
      registry: registry,
      server: server
    } do
      complete(registry)
      {:ok, name} = Designer.save_workflow(@session_id, nil, registry, server)

      ref = Process.monitor(registry)
      :ok = stop_supervised(Registry)
      assert_receive {:DOWN, ^ref, :process, _pid, _reason}

      workflow = Server.get_workflow(server, name)
      execution = Karakuri.Executor.execute(workflow, %{workflow.input => "Invoice total: 1234"})

      assert execution.status == :completed
      assert execution.output == "1234"
    end
  end

  test "valid_name?/1" do
    for name <- ["find_number", "a", "total2", "a_b_c", String.duplicate("a", 64)] do
      assert Designer.valid_name?(name), name
    end

    for name <- [
          "Find Number",
          "find-number",
          "1st",
          "_x",
          "",
          String.duplicate("a", 65),
          nil,
          :x
        ] do
      refute Designer.valid_name?(name), inspect(name)
    end
  end

  # A passing check, then an accepted submit.
  defp complete(registry) do
    {:ok, %{status: "passed"}} = Designer.check_workflow(@session_id, @valid_spec, registry)
    {:ok, %{accepted: true}} = Designer.submit_workflow(@session_id, @valid_spec, registry)
  end

  # Same JSON, different whitespace and key order.
  defp reformat(spec) do
    spec
    |> Jason.decode!()
    |> Enum.sort_by(fn {key, _value} -> key end, :desc)
    |> Jason.OrderedObject.new()
    |> Jason.encode!(pretty: true)
  end
end
