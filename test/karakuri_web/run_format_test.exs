defmodule KarakuriWeb.RunFormatTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Execution
  alias KarakuriWeb.RunFormat

  @t0 ~U[2026-12-05 10:00:00.000Z]

  describe "duration/2" do
    test "milliseconds, seconds and minutes" do
      assert RunFormat.duration(@t0, DateTime.add(@t0, 120, :millisecond)) == "120 ms"
      assert RunFormat.duration(@t0, DateTime.add(@t0, 2_400, :millisecond)) == "2.4 s"
      assert RunFormat.duration(@t0, DateTime.add(@t0, 65, :second)) == "1 min 5 s"
    end

    test "nil while a time is missing" do
      assert RunFormat.duration(@t0, nil) == nil
      assert RunFormat.duration(nil, @t0) == nil
    end
  end

  test "run_duration/1 spans from the first step's start to the last step's end" do
    execution = %Execution{
      steps: [
        %Execution.Step{started_at: @t0, finished_at: DateTime.add(@t0, 1, :second)},
        %Execution.Step{
          started_at: DateTime.add(@t0, 1, :second),
          finished_at: DateTime.add(@t0, 3_200, :millisecond)
        }
      ]
    }

    assert RunFormat.run_duration(execution) == "3.2 s"
    assert RunFormat.run_duration(%Execution{steps: []}) == nil
    assert RunFormat.run_duration(nil) == nil
  end

  describe "values" do
    test "short values stay inline, long ones collapse" do
      refute RunFormat.collapse?("42")
      refute RunFormat.collapse?(["-23.54", "-9.85"])
      assert RunFormat.inline(["-23.54", "-9.85"]) == ~s(["-23.54","-9.85"])
      assert RunFormat.collapse?(String.duplicate("a", 121))
      assert RunFormat.collapse?(Karakuri.Api.WorkOrder.work_order("ipd-01"))
    end

    test "summaries" do
      assert RunFormat.summary(%{"a" => 1, "b" => 2}) == "map, 2 keys"
      assert RunFormat.summary(%{"a" => 1}) == "map, 1 key"
      assert RunFormat.summary([1, 2, 3]) == "list, 3 items"
      assert RunFormat.summary(String.duplicate("a", 100)) == String.duplicate("a", 80) <> "…"
      assert RunFormat.summary("short") == "short"
    end

    test "pretty prints maps, lists and JSON text" do
      assert RunFormat.pretty(%{"a" => 1}) == "{\n  \"a\": 1\n}"
      assert RunFormat.pretty(~s({"a":1})) == "{\n  \"a\": 1\n}"
      assert RunFormat.pretty("plain text") == "plain text"
      assert RunFormat.pretty(42) == "42"
    end
  end

  test "source/1 names the input or the step and field" do
    assert RunFormat.source({:args, "text"}) == {"← input", nil}

    assert RunFormat.source({:ref, "find_total", :match}) ==
             {"← Find total · match", "find_total"}

    assert RunFormat.source("literal") == nil
  end

  test "textarea?/2: JSON input, or a long or multi-line value" do
    assert RunFormat.textarea?(Karakuri.Executor.Workflow.example_oma_attenuation_composite(), "")

    extract = Karakuri.Executor.Workflow.example_extract_number()
    refute RunFormat.textarea?(extract, "Total: 7")
    assert RunFormat.textarea?(extract, "line one\nline two")
    assert RunFormat.textarea?(extract, String.duplicate("a", 121))
  end

  test "label/1 keeps a trailing id" do
    assert RunFormat.label("measurement_id") == "Measurement id"
    assert RunFormat.label(:rx_levels) == "Rx levels"
  end

  describe "errors" do
    test "input errors read like the designer report" do
      error = {:input_error, %{ref: {:ref, "quote", :match}, problem: :unknown_step}}

      assert RunFormat.error_text(error) ==
               ~s(["ref", "quote", "match"]: no earlier step "quote" ran)
    end

    test "a tool result is its reason" do
      assert RunFormat.error_text({:tool_result, "no match"}) == "no match"
      assert RunFormat.error_details({:tool_result, "no match"}) == nil
    end

    test "a tool error shows its first line, the rest as details" do
      error = {:tool_error, "** (KeyError) key :x not found\n    (elixir) map.ex:1"}

      assert RunFormat.error_text(error) == "** (KeyError) key :x not found"
      assert RunFormat.error_details(error) =~ "map.ex:1"
    end
  end
end
