defmodule KarakuriWeb.DesignerLive.TimelineTest do
  use ExUnit.Case, async: true

  alias Karakuri.Designer.Session
  alias KarakuriWeb.DesignerLive.Timeline

  defp tool_started(id, tool),
    do: %{kind: :tool_started, data: %{tool_call_id: id, tool_name: tool}}

  defp tool_completed(id, tool, status),
    do: %{
      kind: :tool_completed,
      data: %{tool_call_id: id, tool_name: tool, result: {:ok, %{status: status}, []}}
    }

  defp attempt(status, submitted? \\ false),
    do: %{spec: "{}", result: %{status: status}, submitted?: submitted?}

  test "an event seen twice gives one entry and counts one check" do
    {timeline, [first]} = Timeline.event(%Timeline{}, tool_started("t1", "check_workflow"))
    assert {timeline, []} = Timeline.event(timeline, tool_started("t1", "check_workflow"))
    {_timeline, [second]} = Timeline.event(timeline, tool_started("t2", "check_workflow"))

    assert first.label == "Checking draft 1…"
    assert second.label == "Checking draft 2…"
  end

  test "attempts already shown aren't added again" do
    {timeline, entries} = Timeline.attempts(%Timeline{}, [attempt("invalid")])
    assert [%{id: "attempt-1"}] = entries

    {_timeline, entries} = Timeline.attempts(timeline, [attempt("passed"), attempt("invalid")])
    assert [%{id: "attempt-2", index: 2}] = entries
  end

  test "a session's attempts are placed after the tool call that recorded them" do
    session = %Session{
      attempts: [attempt("passed"), attempt("invalid")],
      messages: [
        tool_started("t1", "check_workflow"),
        tool_completed("t1", "check_workflow", "invalid"),
        %{
          kind: :llm_completed,
          data: %{call_id: "c2", text: "Fixing the tool name.", thinking_content: "Hm."}
        },
        tool_started("t2", "check_workflow"),
        tool_completed("t2", "check_workflow", "passed"),
        tool_started("t3", "submit_workflow"),
        %{kind: :checkpoint, data: %{}}
      ]
    }

    {_timeline, entries} = Timeline.from_session(session)

    assert Enum.map(entries, & &1.id) == [
             "tool-t1",
             "attempt-1",
             "reasoning-c2",
             "text-c2",
             "tool-t2",
             "attempt-2",
             "tool-t3"
           ]
  end

  test "attempts without a matching tool call go at the end" do
    session = %Session{attempts: [attempt("failed", true)], messages: []}
    assert {_timeline, [%{id: "attempt-1"}]} = Timeline.from_session(session)
  end
end
