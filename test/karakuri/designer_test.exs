defmodule Karakuri.DesignerTest do
  use ExUnit.Case, async: true

  alias Karakuri.Designer
  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Session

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
    test "a failing submit spends a check and records the attempt", %{registry: registry} do
      assert {:ok, %{accepted: false, status: "failed", checks_left: 2}} =
               Designer.submit_workflow(@session_id, @failing_spec, registry)

      assert {:ok, %{accepted: false, status: "invalid", checks_left: 1}} =
               Designer.submit_workflow(@session_id, @invalid_spec, registry)

      session = session(registry)
      assert session.status == :running
      assert session.workflow == nil
      assert session.checks_left == 1

      assert [
               %{spec: @invalid_spec, submitted: true, result: %{status: "invalid"}},
               %{spec: @failing_spec, submitted: true, result: %{status: "failed"}}
             ] = session.attempts
    end

    test "a failing submit with no checks left fails the session", %{registry: registry} do
      for _ <- 1..3, do: Designer.check_workflow(@session_id, @failing_spec, registry)

      assert {:ok,
              %{
                status: "refused",
                reason: "check budget exhausted (3 of 3 used)",
                accepted: false
              }} = Designer.submit_workflow(@session_id, @failing_spec, registry)

      session = session(registry)
      assert session.status == :failed
      assert session.reason == "check budget exhausted"
      assert [%{submitted: true} | _] = session.attempts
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

    test "a passing spec completes the session", %{registry: registry} do
      assert {:ok, %{accepted: true}} =
               Designer.submit_workflow(@session_id, @valid_spec, registry)

      session = session(registry)
      assert session.status == :completed
      assert session.workflow.name == "find_number"
      assert session.execution.output == "42"
    end

    test "check and submit are refused after completion", %{registry: registry} do
      assert {:ok, %{accepted: true}} =
               Designer.submit_workflow(@session_id, @valid_spec, registry)

      assert {:ok, %{status: "refused", reason: "session is completed"}} =
               Designer.check_workflow(@session_id, @valid_spec, registry)

      assert {:ok, %{status: "refused", accepted: false}} =
               Designer.submit_workflow(@session_id, @valid_spec, registry)

      assert session(registry).checks_left == 3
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
end
