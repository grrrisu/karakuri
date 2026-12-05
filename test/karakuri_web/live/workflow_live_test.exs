defmodule KarakuriWeb.WorkflowLiveTest do
  use KarakuriWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Karakuri.Executor.Runner
  alias Karakuri.Executor.Workflow
  alias Karakuri.Executor.WorkflowStore

  setup do
    WorkflowStore.reset()
    :ok
  end

  test "lists the example workflow", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/workflows")

    assert has_element?(view, "a[href='/workflows/extract_number']")
  end

  test "redirects an unknown workflow to the list", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/workflows", flash: %{"error" => _}}}} =
             live(conn, ~p"/workflows/gone_after_restart")
  end

  test "renders all three steps and runs the workflow from the form", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/workflows/extract_number")

    assert has_element?(view, "#start-workflow-form")
    assert has_element?(view, "#workflow-step-sentence")
    assert has_element?(view, "#workflow-step-quote")
    assert has_element?(view, "#workflow-step-number")

    text = "I sat at my desk, stared into the garden and thought \"42 will do\" I typed it out."

    Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")

    view
    |> form("#start-workflow-form")
    |> render_submit(%{"text" => text, "workflow_name" => "extract_number"})

    # The run happens in another process; wait for its end, and for the Runner
    # to have broadcast it to the view too.
    assert_receive {:notify, :workflow_finished, "extract_number", %{output: "42"}}
    _ = :sys.get_state(Runner)

    assert has_element?(view, "#workflow-step-sentence .bg-success")
    assert has_element?(view, "#workflow-step-quote .bg-success")
    assert has_element?(view, "#workflow-step-number .bg-success")
    assert has_element?(view, "#workflow-step-number", "42")
  end

  test "receive execution notifications", %{conn: conn} do
    Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")

    {:ok, view, _html} = live(conn, ~p"/workflows/extract_number")
    text = "I sat at my desk, stared into the garden and thought \"42 will do\" I typed it out."

    view
    |> form("#start-workflow-form")
    |> render_submit(%{"text" => text, "workflow_name" => "extract_number"})

    assert_receive {:notify, :step_started, "extract_number",
                    %{name: "sentence", status: :in_progress}}

    assert_receive {:notify, :step_finished, "extract_number",
                    %{name: "sentence", status: :completed}}

    assert_receive {:notify, :step_started, "extract_number",
                    %{name: "quote", status: :in_progress}}

    assert_receive {:notify, :step_finished, "extract_number",
                    %{name: "quote", status: :completed}}

    assert_receive {:notify, :step_started, "extract_number",
                    %{name: "number", status: :in_progress}}

    assert_receive {:notify, :step_finished, "extract_number",
                    %{name: "number", status: :completed}}
  end

  test "resets the workflows from the workflow view", %{conn: conn} do
    :ok = WorkflowStore.add(%Workflow{name: "added", input: "text"})
    {:ok, view, _html} = live(conn, ~p"/workflows/extract_number")

    view
    |> element("#reset-workflows")
    |> render_click()

    assert_redirect(view, "/workflows")
    assert WorkflowStore.get("added") == nil
    assert WorkflowStore.get("extract_number")
  end

  test "shows runs it didn't start itself", %{conn: conn} do
    Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")
    {:ok, view, _html} = live(conn, ~p"/workflows/extract_number")

    text = "I sat at my desk, stared into the garden and thought \"42 will do\" I typed it out."
    assert :ok = Runner.start("extract_number", %{"text" => text})

    assert_receive {:notify, :workflow_finished, "extract_number", %{output: "42"}}
    _ = :sys.get_state(Runner)

    assert has_element?(view, "#workflow-result", "42")
  end

  test "a failed run flashes failed, not finished", %{conn: conn} do
    Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")
    {:ok, view, _html} = live(conn, ~p"/workflows/extract_number")

    view
    |> form("#start-workflow-form")
    |> render_submit(%{"text" => "no desk here", "workflow_name" => "extract_number"})

    assert_receive {:notify, :workflow_finished, "extract_number", %{status: :failed}}
    _ = :sys.get_state(Runner)

    assert has_element?(view, "#flash-error", "failed")
  end

  test "a busy server shows an error instead of started", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/workflows/extract_number")

    :sys.replace_state(Runner, &%{&1 | run: {make_ref(), "x"}})
    on_exit(fn -> :sys.replace_state(Runner, &%{&1 | run: nil}) end)

    view
    |> form("#start-workflow-form")
    |> render_submit(%{"text" => "42", "workflow_name" => "extract_number"})

    assert has_element?(view, "#flash-error")
    refute has_element?(view, "#flash-info")
  end

  describe "result panel and step cards" do
    @text "I sat at my desk, stared into the garden and thought \"42 will do\" I typed it out."

    defp run(conn, text) do
      Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")
      {:ok, view, _html} = live(conn, ~p"/workflows/extract_number")

      view
      |> form("#start-workflow-form")
      |> render_submit(%{"text" => text, "workflow_name" => "extract_number"})

      assert_receive {:notify, :workflow_finished, "extract_number", _payload}
      _ = :sys.get_state(Runner)
      view
    end

    test "before a run, the result says so and inputs show their source", %{conn: conn} do
      # a fresh runner has no execution of the workflow
      :sys.replace_state(Runner, &%{&1 | executions: Map.delete(&1.executions, "extract_number")})
      {:ok, view, _html} = live(conn, ~p"/workflows/extract_number")

      assert has_element?(view, "#workflow-result-not-run")
      assert has_element?(view, "#workflow-step-number-tool", "regex@1")
      assert has_element?(view, "#workflow-step-sentence-source-text", "← input")

      assert has_element?(
               view,
               "#workflow-step-quote-source-text a[href='#workflow-step-sentence']",
               "Sentence · match"
             )

      assert has_element?(view, "#workflow-step-quote-input-pattern", "\"(.+?)\"")
      assert has_element?(view, "#workflow-step-quote-input-text", "—")
    end

    test "a completed run shows the result, durations and resolved inputs", %{conn: conn} do
      view = run(conn, @text)

      assert has_element?(view, "#workflow-result[data-status='completed']")
      assert has_element?(view, "#workflow-result-status", "completed")
      assert has_element?(view, "#workflow-result-value", "42")
      assert has_element?(view, "#workflow-result-duration")
      assert has_element?(view, "#workflow-step-number-duration")
      assert has_element?(view, "#workflow-step-number-input-text", "42 will do")
      assert has_element?(view, "#workflow-step-number-output", "42")
      refute has_element?(view, "#workflow-result-stopped")
    end

    test "a failed run says where it stopped", %{conn: conn} do
      view = run(conn, "no desk here")

      assert has_element?(view, "#workflow-result[data-status='failed']")
      assert has_element?(view, "#workflow-result-stopped a[href='#workflow-step-sentence']")
      assert has_element?(view, "#workflow-step-sentence-error", "no match")
      refute has_element?(view, "#workflow-result-value")
    end
  end

  describe "input form" do
    test "a one-line field for text, a textarea for JSON input", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/workflows/extract_number")
      assert has_element?(view, "#start-workflow-form input#workflow-input[type='text']")

      {:ok, view, _html} = live(conn, ~p"/workflows/oma_attenuation_composite")
      assert has_element?(view, "#start-workflow-form textarea#workflow-input")
    end

    test "?input= prefills the field", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/workflows/extract_number?#{[input: "Total: 9"]}")
      assert has_element?(view, "#workflow-input[value='Total: 9']")
    end

    test "keeps the value after Start", %{conn: conn} do
      Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")
      {:ok, view, _html} = live(conn, ~p"/workflows/extract_number")

      view
      |> form("#start-workflow-form")
      |> render_submit(%{"text" => "no desk here", "workflow_name" => "extract_number"})

      assert_receive {:notify, :workflow_finished, "extract_number", _payload}
      _ = :sys.get_state(Runner)

      assert has_element?(view, "#workflow-input[value='no desk here']")
    end

    test "Start is disabled while this workflow runs", %{conn: conn} do
      running = %Karakuri.Executor.Execution{workflow: "extract_number", status: :in_progress}

      :sys.replace_state(Runner, fn state ->
        %{state | executions: Map.put(state.executions, "extract_number", running)}
      end)

      on_exit(fn ->
        :sys.replace_state(
          Runner,
          &%{&1 | executions: Map.delete(&1.executions, "extract_number")}
        )
      end)

      {:ok, view, _html} = live(conn, ~p"/workflows/extract_number")

      assert has_element?(view, "#start-workflow[disabled]")
      assert has_element?(view, "#workflow-result-status", "running")

      {:ok, view, _html} = live(conn, ~p"/workflows/oma_attenuation_composite")
      refute has_element?(view, "#start-workflow[disabled]")
    end
  end

  test "links to the designer", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/workflows")
    assert has_element?(view, "#new-design-link[href='/designer']")
  end
end
