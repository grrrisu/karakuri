defmodule KarakuriWeb.DesignerLive.Show do
  use KarakuriWeb, :live_view

  alias Karakuri.Designer
  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Session
  alias KarakuriWeb.DesignerLive.Timeline

  import KarakuriWeb.DesignerLive.Components
  import KarakuriWeb.WorkflowLive.Components, only: [workflow_steps: 1]

  @sample_preview_length 120

  # Subscribe first, then read the session: anything that happens in between
  # arrives as a message too, and the timeline drops what it has already shown.
  @impl true
  def mount(%{"session_id" => session_id}, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Karakuri.PubSub, Designer.topic(session_id))
    end

    case Registry.get_session(session_id) do
      {:ok, session} ->
        {timeline, entries} = Timeline.from_session(session)

        {:ok,
         socket
         |> assign(page_title: "Designing", session: session, timeline: timeline)
         |> assign_save_form(session)
         |> stream_configure(:timeline, dom_id: &"timeline-#{&1.id}")
         |> stream(:timeline, entries)}

      {:error, :not_found} ->
        {:ok, assign(socket, page_title: "Design not found", session: nil)}
    end
  end

  @impl true
  def handle_info({:design_event, _id, event}, socket) do
    {timeline, entries} = Timeline.event(socket.assigns.timeline, event)
    {:noreply, socket |> assign(timeline: timeline) |> stream(:timeline, entries)}
  end

  # Attempts, the outcome and the saved name are read from the session.
  def handle_info({message, _id, _payload}, socket)
      when message in [:design_checked, :design_ended, :design_saved] do
    {:noreply, reload(socket)}
  end

  @impl true
  def handle_event("save", %{"save" => %{"name" => name} = params}, socket) do
    session = socket.assigns.session

    case Designer.save_workflow(session.id, String.trim(name)) do
      {:ok, _name} ->
        {:noreply, reload(socket)}

      {:error, :already_exists} ->
        {:noreply,
         save_error(socket, params, "A workflow with this name exists — choose another name.")}

      {:error, :invalid_name} ->
        {:noreply, save_error(socket, params, name_rule())}

      {:error, :already_saved} ->
        {:noreply, reload(socket)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Couldn't save: #{inspect(reason)}")}
    end
  end

  defp reload(socket) do
    case Registry.get_session(socket.assigns.session.id) do
      {:ok, session} ->
        {timeline, entries} = Timeline.attempts(socket.assigns.timeline, session.attempts)

        socket
        |> assign(session: session, timeline: timeline)
        |> stream(:timeline, entries)
        |> then(&if(&1.assigns.save_form, do: &1, else: assign_save_form(&1, session)))

      {:error, :not_found} ->
        socket
    end
  end

  # The name field starts with the model's name, or empty if it isn't a valid one.
  defp assign_save_form(socket, %Session{status: :completed, workflow: workflow}) do
    valid? = Designer.valid_name?(workflow.name)
    name = if valid?, do: workflow.name, else: ""
    assign(socket, save_form: to_form(%{"name" => name}, as: :save), name_hint?: not valid?)
  end

  defp assign_save_form(socket, _session), do: assign(socket, save_form: nil, name_hint?: false)

  defp save_error(socket, params, message) do
    assign(socket, save_form: to_form(params, as: :save, errors: [name: {message, []}]))
  end

  defp name_rule,
    do: "Use lowercase letters, digits and underscores, starting with a letter (at most 64)."

  # The run page with the sample prefilled, unless it is too long for a URL.
  @max_prefill_bytes 2_000

  defp run_path(%Session{saved_as: name, sample: sample}) do
    if byte_size(sample) <= @max_prefill_bytes,
      do: ~p"/workflows/#{name}?#{[input: sample]}",
      else: ~p"/workflows/#{name}"
  end

  defp try_again_path(session),
    do: ~p"/designer?#{[requirement: session.requirement, sample: session.sample]}"

  defp shorten(text) do
    if String.length(text) > @sample_preview_length,
      do: String.slice(text, 0, @sample_preview_length) <> "…",
      else: text
  end

  @impl true
  def render(%{session: nil} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div id="design-not-found" class="flex flex-col items-start gap-3">
        <.main_title>Design not found</.main_title>
        <p>This design session doesn't exist (any more). Sessions live until the server restarts.</p>
        <.link navigate={~p"/designer"} class="link">
          <.icon name="hero-arrow-left" class="size-4" /> Design a workflow
        </.link>
      </div>
    </Layouts.app>
    """
  end

  def render(assigns) do
    assigns =
      assign(assigns,
        budget: Session.check_budget(),
        failed_check: last_failed_check(assigns.session)
      )

    ~H"""
    <Layouts.app flash={@flash}>
      <div class="max-w-4xl space-y-6">
        <header class="space-y-3">
          <.main_title>{@session.requirement}</.main_title>
          <div class="flex flex-wrap items-center gap-3 text-sm">
            <.status_badge status={@session.status} />
            <span id="design-checks" class="text-base-content/70">
              Checks used {@budget - @session.checks_left} of {@budget}
            </span>
          </div>
          <details id="design-sample" class="collapse collapse-arrow bg-base-200">
            <summary class="collapse-title text-sm font-semibold">Sample input</summary>
            <pre class="collapse-content text-sm whitespace-pre-wrap font-mono">{@session.sample}</pre>
          </details>
        </header>

        <section class="space-y-3">
          <ul id="design-timeline" phx-update="stream" class="space-y-3">
            <li
              :for={{dom_id, entry} <- @streams.timeline}
              id={dom_id}
              class="transition-opacity duration-300 starting:opacity-0"
            >
              <.timeline_entry entry={entry} />
            </li>
          </ul>
          <p
            :if={@session.status == :running}
            id="design-running"
            class="flex items-center gap-2 text-base-content/70"
          >
            <span class="loading loading-dots loading-sm"></span> Designing…
          </p>
        </section>

        <%= case @session.status do %>
          <% :completed -> %>
            <.review
              session={@session}
              save_form={@save_form}
              name_hint?={@name_hint?}
              preview={shorten(@session.sample)}
            />
          <% :impossible -> %>
            <section id="design-impossible" class="alert alert-warning flex-col items-start">
              <p class="font-semibold">The available tools can't do this.</p>
              <p>{@session.reason}</p>
              <div :if={@session.suggested_tools not in [nil, []]} class="flex flex-wrap gap-2">
                <span class="text-sm">Would need:</span>
                <span
                  :for={tool <- @session.suggested_tools}
                  id={"suggested-tool-#{tool}"}
                  class="badge badge-outline"
                >
                  {tool}
                </span>
              </div>
            </section>
          <% :failed -> %>
            <section id="design-failed" class="alert alert-error flex-col items-start">
              <p class="font-semibold">The agent didn't finish a workflow.</p>
              <p>{@session.reason}</p>
            </section>
            <.failed_check :if={@failed_check} result={@failed_check} />
          <% :running -> %>
        <% end %>

        <.link
          :if={@session.status != :running}
          id="try-again-link"
          navigate={try_again_path(@session)}
          class="btn btn-ghost btn-sm"
        >
          <.icon name="hero-arrow-path" class="size-4" />
          {if @session.status == :completed, do: "Discard and try again", else: "Try again"}
        </.link>
      </div>
    </Layouts.app>
    """
  end

  # The last attempt, if it is a dry run that stopped at a step: on a failed
  # session, that step is usually why.
  defp last_failed_check(%Session{
         status: :failed,
         attempts: [%{result: %{status: "failed"} = result} | _]
       }),
       do: result

  defp last_failed_check(_session), do: nil

  attr :result, :map, required: true, doc: "a failed check's Report map"

  defp failed_check(assigns) do
    ~H"""
    <section
      id="failed-check"
      class="rounded-box border border-error/40 bg-base-100 p-4 space-y-2 shadow-sm"
    >
      <p class="flex items-center gap-2 font-semibold">
        <.icon name="hero-no-symbol" class="size-5 text-error" /> The last check stopped at step
        <span id="failed-check-step" class="font-mono">{@result.failed_step}</span>
      </p>
      <p id="failed-check-error" class="font-mono text-sm text-error break-words">
        {@result.error}
      </p>
      <p class="text-sm text-base-content/70">
        A workflow is only saved after a test run that reached its last step, because the
        steps after a failed one were never tried. If this step is a check, such as a date
        window, try again with a sample that passes it.
      </p>
    </section>
    """
  end

  attr :session, Session, required: true
  attr :save_form, :any, required: true
  attr :name_hint?, :boolean, required: true
  attr :preview, :string, required: true

  defp review(assigns) do
    ~H"""
    <section id="design-review" class="space-y-4">
      <h2 class="text-xl font-semibold">Dry run on your sample</h2>
      <p class="text-base-content/70">
        Check what each step did and that the result is what you asked for. A workflow can pass
        every automatic check and still do the wrong thing.
      </p>
      <.dry_run_notes tools={workflow_tools(@session.workflow)} />

      <.workflow_steps
        workflow={@session.workflow}
        execution={@session.execution}
        result_id="design-output"
      >
        <:workflow_input>
          <p class="text-sm">
            Sample input: <span class="font-mono text-base-content/70">{@preview}</span>
          </p>
        </:workflow_input>
      </.workflow_steps>

      <div :if={@session.saved_as} id="design-saved" class="alert alert-success">
        <.icon name="hero-check-circle" class="size-5" />
        <span>Saved as <strong>{@session.saved_as}</strong>.</span>
        <.link
          id="saved-workflow-link"
          navigate={run_path(@session)}
          class="btn btn-sm"
        >
          Open and run it
        </.link>
      </div>

      <.form
        :if={is_nil(@session.saved_as)}
        for={@save_form}
        id="save-form"
        phx-submit="save"
        class="flex flex-wrap items-start gap-3"
      >
        <div class="grow max-w-md">
          <.input field={@save_form[:name]} type="text" label="Workflow name" />
          <p :if={@name_hint?} id="name-hint" class="-mt-1 text-sm text-base-content/60">
            Give it a name: lowercase letters, digits, underscores.
          </p>
        </div>
        <.button id="save-workflow" variant="primary" class="btn btn-primary mt-7">
          <.icon name="hero-bookmark-square" class="size-4" /> Save
        </.button>
      </.form>
    </section>
    """
  end
end
