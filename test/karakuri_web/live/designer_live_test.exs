defmodule KarakuriWeb.DesignerLiveTest do
  # Uses the application's Designer.Registry, WorkflowStore and Runner.
  use KarakuriWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Karakuri.Designer
  alias Karakuri.Designer.Registry
  alias Karakuri.DesignerHelpers
  alias Karakuri.Executor.Runner
  alias Karakuri.Executor.WorkflowStore
  alias Karakuri.Executor.Workflow

  @sample "The answer is 42"

  setup do
    Registry.clear()
    WorkflowStore.reset()
    :ok
  end

  # Submits the new-design form with a mock scenario that waits, and opens the
  # session page. The agent starts only after release/1.
  defp start_design(conn, requirement, sample \\ @sample) do
    {:ok, view, _html} = live(conn, ~p"/designer")

    assert {:error, {:live_redirect, %{to: "/designer/" <> id = path}}} =
             view
             |> form("#design-form",
               design: %{requirement: "wait: " <> requirement, sample: sample}
             )
             |> render_submit()

    Phoenix.PubSub.subscribe(Karakuri.PubSub, Designer.topic(id))
    {:ok, view, _html} = live(conn, path)
    {view, id}
  end

  # Lets the agent run and waits until the session has ended and the view has
  # the broadcast.
  defp release(id) do
    DesignerHelpers.release_agent(id)
    assert_receive {:design_ended, ^id, status}, 5_000
    _ = :sys.get_state(Registry)
    status
  end

  defp finished_session(requirement) do
    {:ok, session} = Designer.start_session("wait: " <> requirement, @sample)
    Phoenix.PubSub.subscribe(Karakuri.PubSub, Designer.topic(session.id))
    release(session.id)
    assert_receive {:design_event, _id, %{kind: :request_completed}}, 5_000
    session.id
  end

  describe "new design form" do
    test "empty fields show errors and start nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/designer")

      html =
        view
        |> form("#design-form", design: %{requirement: " ", sample: ""})
        |> render_submit()

      assert is_binary(html)
      assert has_element?(view, "#design_requirement.textarea-error")
      assert has_element?(view, "#design_sample.textarea-error")
      assert :sys.get_state(Registry).sessions == %{}
    end

    test "a valid submit opens the session page", %{conn: conn} do
      {view, id} = start_design(conn, "Find the number")

      assert has_element?(view, "#design-status[data-status='running']")
      assert has_element?(view, "#design-running")
      assert release(id) == :completed
    end

    test "the sample hint is shown", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/designer")
      assert has_element?(view, "#sample-hint")
    end

    test "query params prefill the form", %{conn: conn} do
      {:ok, view, _html} =
        live(conn, ~p"/designer?#{[requirement: "Find the total", sample: "Total: 9"]}")

      assert has_element?(view, "#design_requirement", "Find the total")
      assert has_element?(view, "#design_sample", "Total: 9")
    end
  end

  describe "a running design" do
    test "shows the attempts live and the dry run result at the end", %{conn: conn} do
      {view, id} = start_design(conn, "Find the number")
      assert has_element?(view, "#design-running")
      refute has_element?(view, "#attempt-1")

      assert release(id) == :completed

      assert has_element?(view, "#attempt-1[data-status='invalid']")
      assert has_element?(view, "#attempt-2[data-status='passed']")
      refute has_element?(view, "#attempt-3")
      assert has_element?(view, "#design-status[data-status='completed']")
      refute has_element?(view, "#design-running")
      assert has_element?(view, "#design-review #design-output", "42")
      assert has_element?(view, "#design-checks", "2 of 3")
    end

    test "impossible shows the reason and the suggested tools", %{conn: conn} do
      {view, id} = start_design(conn, "This is impossible")
      assert release(id) == :impossible

      assert has_element?(view, "#design-impossible")
      assert has_element?(view, "#suggested-tool-pdf2text")
      refute has_element?(view, "#design-review")
    end

    test "a failed design links to a prefilled new design", %{conn: conn} do
      {view, id} = start_design(conn, "Try, then give up")
      assert release(id) == :failed

      assert has_element?(view, "#design-failed")
      # its only check didn't compile, so no step failed
      refute has_element?(view, "#failed-check")
      path = ~p"/designer?#{[requirement: "wait: Try, then give up", sample: @sample]}"
      assert has_element?(view, ~s|#try-again-link[href="#{path}"]|)
    end

    test "a page opened after the design ended shows it from the session", %{conn: conn} do
      id = finished_session("Find the number")

      {:ok, view, _html} = live(conn, ~p"/designer/#{id}")

      assert has_element?(view, "#attempt-1[data-status='invalid']")
      assert has_element?(view, "#attempt-2[data-status='passed']")
      refute has_element?(view, "#attempt-3")
      assert has_element?(view, "#design-review #design-output", "42")
    end

    test "the model's thinking is a closed reasoning block", %{conn: conn} do
      session =
        spec("find_number")
        |> DesignerHelpers.completed_session(@sample,
          messages: [
            %{
              kind: :llm_completed,
              data: %{call_id: "call-1", text: "Done.", thinking_content: "The number is last."}
            }
          ]
        )
        |> DesignerHelpers.seed_session()

      {:ok, view, _html} = live(conn, ~p"/designer/#{session.id}")

      assert has_element?(view, "details#reasoning-call-1")
      refute has_element?(view, "details#reasoning-call-1[open]")
    end

    test "an unknown session shows not found", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/designer/no-such-session")
      assert has_element?(view, "#design-not-found")
    end
  end

  describe "demo 2: a design that calls an external system" do
    setup do
      Req.Test.set_req_test_to_shared()
      Req.Test.stub(Karakuri.Executor.Tool.Http, KarakuriWeb.Endpoint)
      Req.Test.stub(Karakuri.Api.OpticalLevelMeasurements, KarakuriWeb.Endpoint)
      :ok
    end

    test "the review and the check say what ran for real", %{conn: conn} do
      sample = ~s({"device": "ipd-#{System.unique_integer([:positive])}", "port": "2"})
      {view, id} = start_design(conn, "Measure the optical levels of the given port", sample)
      assert release(id) == :completed

      assert has_element?(view, "#design-review #side-effects-note", "attenuation_composite@1")
      assert has_element?(view, "#design-review #nondeterministic-note")
      assert has_element?(view, "#attempt-1 #attempt-1-side-effects-note")
    end

    test "a regex-only design has no such notes", %{conn: conn} do
      {view, id} = start_design(conn, "Find the number")
      assert release(id) == :completed

      refute has_element?(view, "#side-effects-note")
      refute has_element?(view, "#nondeterministic-note")
      refute has_element?(view, "#attempt-2-side-effects-note")
    end
  end

  describe "demo 3: ZTD predeployment" do
    @ztd_requirement "Get the IPlan work order, check its dates, start the ZTD predeployment with WLA, measure the port and complete the work order."

    setup do
      Req.Test.set_req_test_to_shared()
      Req.Test.stub(Karakuri.Executor.Tool.Http, KarakuriWeb.Endpoint)
      Req.Test.stub(Karakuri.Api.OpticalLevelMeasurements, KarakuriWeb.Endpoint)
      :ok
    end

    defp hostname(kind \\ ""), do: "ipd-#{kind}#{System.unique_integer([:positive])}-olt-fh-01"

    test "designs, saves and runs the workflow", %{conn: conn} do
      {view, id} = start_design(conn, @ztd_requirement, hostname())
      assert release(id) == :completed

      for tool <- ["wla_ztd_start@1", "attenuation_composite@1", "iplan_complete_work_order@1"] do
        assert has_element?(view, "#design-review #side-effects-note", tool)
      end

      # the dry run's named outputs, and the large work order collapsed
      assert has_element?(view, "#design-output-rx_levels")
      assert has_element?(view, "#design-output-work_order_id", "WO-")
      assert has_element?(view, "#workflow-step-work_order-output details summary", "map,")

      view |> form("#save-form", save: %{name: "ztd_predeployment"}) |> render_submit()

      assert has_element?(
               view,
               "#saved-workflow-link[href^='/workflows/ztd_predeployment?input=']"
             )

      Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")
      {:ok, workflow_view, _html} = live(conn, ~p"/workflows/ztd_predeployment")

      workflow_view
      |> form("#start-workflow-form")
      |> render_submit(%{"hostname" => hostname(), "workflow_name" => "ztd_predeployment"})

      assert_receive {:notify, :workflow_finished, "ztd_predeployment",
                      %{
                        status: :completed,
                        output: %{"rx_levels" => [_, _], "work_order_id" => "WO-" <> _}
                      }},
                     5_000

      _ = :sys.get_state(Runner)
      assert has_element?(workflow_view, "#workflow-result")
    end

    test "a sample whose work order is overdue fails the design and says where", %{conn: conn} do
      {view, id} = start_design(conn, @ztd_requirement, hostname("late-"))
      assert release(id) == :failed

      assert has_element?(view, "#design-failed")
      assert has_element?(view, "#failed-check #failed-check-step", "within_dates")
      assert has_element?(view, "#failed-check #failed-check-error", "is after to")
      refute has_element?(view, "#save-form")
    end
  end

  describe "saving" do
    test "saves under the model's name, and the workflow runs without the designer", %{
      conn: conn
    } do
      {view, id} = start_design(conn, "Find the number")
      assert release(id) == :completed
      assert has_element?(view, "#save_name[value='find_number']")

      view |> form("#save-form", save: %{name: "find_number"}) |> render_submit()

      # the run page, with the sample prefilled
      path = ~p"/workflows/find_number?#{[input: @sample]}"
      assert has_element?(view, ~s|#saved-workflow-link[href="#{path}"]|)
      refute has_element?(view, "#save-form")

      Registry.clear()
      Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")
      {:ok, workflow_view, _html} = live(conn, ~p"/workflows/find_number")

      workflow_view
      |> form("#start-workflow-form")
      |> render_submit(%{"text" => "Total: 7", "workflow_name" => "find_number"})

      assert_receive {:notify, :workflow_finished, "find_number", %{output: "7"}}
      _ = :sys.get_state(Runner)
      assert has_element?(workflow_view, "#workflow-result", "7")
    end

    test "an existing name is a field error; another name saves", %{conn: conn} do
      :ok = WorkflowStore.add(%Workflow{name: "find_number", input: "text"})
      {view, id} = start_design(conn, "Find the number")
      assert release(id) == :completed

      view |> form("#save-form", save: %{name: "find_number"}) |> render_submit()
      assert has_element?(view, "#save_name.input-error")
      refute has_element?(view, "#saved-workflow-link")

      view |> form("#save-form", save: %{name: "find_number_2"}) |> render_submit()
      assert has_element?(view, "#saved-workflow-link[href^='/workflows/find_number_2?input=']")
    end

    test "an invalid model name starts the field empty and needs a name", %{conn: conn} do
      session =
        spec("Find Number")
        |> DesignerHelpers.completed_session(@sample)
        |> DesignerHelpers.seed_session()

      {:ok, view, _html} = live(conn, ~p"/designer/#{session.id}")

      assert has_element?(view, "#save_name[value='']")
      assert has_element?(view, "#name-hint")

      view |> form("#save-form", save: %{name: ""}) |> render_submit()
      assert has_element?(view, "#save_name.input-error")

      view |> form("#save-form", save: %{name: "find_number"}) |> render_submit()
      assert has_element?(view, "#saved-workflow-link")
    end

    test "a save from another tab shows the saved state", %{conn: conn} do
      {view, id} = start_design(conn, "Find the number")
      assert release(id) == :completed

      assert {:ok, "find_number"} = Designer.save_workflow(id)
      assert_receive {:design_saved, ^id, "find_number"}
      _ = :sys.get_state(Registry)

      assert has_element?(view, "#saved-workflow-link")
    end
  end

  defp spec(name) do
    Jason.encode!(%{
      name: name,
      input: "text",
      steps: [
        %{name: "number", tool: "regex@1", input: %{text: ["args", "text"], pattern: "\\d+"}}
      ],
      output: ["ref", "number", "match"]
    })
  end
end
