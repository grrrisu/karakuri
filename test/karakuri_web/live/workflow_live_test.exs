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

  test "links to the designer", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/workflows")
    assert has_element?(view, "#new-design-link[href='/designer']")
  end
end
