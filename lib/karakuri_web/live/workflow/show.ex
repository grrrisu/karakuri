defmodule KarakuriWeb.WorkflowLive.Show do
  use KarakuriWeb, :live_view

  alias Karakuri.Executor.Runner
  alias Karakuri.Executor.WorkflowStore
  alias KarakuriWeb.RunFormat
  import KarakuriWeb.WorkflowLive.Components

  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")
    end

    {:ok, assign(socket, page_title: "Workflows", input_value: "")}
  end

  # ?input=… prefills the form; the designer's "Open and run it" links here with the sample.
  def handle_params(params, _uri, socket) do
    socket =
      socket
      |> assign_workflow_and_its_lastest_execution(params["workflow"])
      |> then(fn socket ->
        case params["input"] do
          input when is_binary(input) -> assign(socket, input_value: input)
          _ -> socket
        end
      end)

    # workflows live in memory, so a saved workflow's URL is gone after a restart
    if socket.assigns.workflow do
      {:noreply, socket}
    else
      {:noreply,
       socket
       |> put_flash(:error, "Workflow #{params["workflow"]} not found")
       |> push_navigate(to: ~p"/workflows")}
    end
  end

  def handle_event("reset", _params, socket) do
    WorkflowStore.reset()

    {:noreply,
     socket |> put_flash(:info, "Data has been reset") |> push_navigate(to: ~p"/workflows")}
  end

  # Keeps what is typed, so a re-render on a notification doesn't reset it.
  def handle_event("change_input", params, socket) do
    {:noreply, assign(socket, input_value: Map.get(params, socket.assigns.workflow.input, ""))}
  end

  def handle_event("start_workflow", %{"workflow_name" => workflow_name} = params, socket) do
    input_key = socket.assigns.workflow.input
    value = Map.get(params, input_key, "")
    socket = assign(socket, input_value: value)

    socket =
      case Runner.start(workflow_name, %{input_key => value}) do
        :ok ->
          flash_notification(socket, :workflow_started, workflow_name, nil)

        {:error, :busy} ->
          put_flash(
            socket,
            :error,
            "Another workflow is running. Start this one when it has finished."
          )

        {:error, :not_found} ->
          put_flash(socket, :error, "Workflow #{workflow_name} doesn't exist.")
      end

    {:noreply, socket}
  end

  # Any run of the shown workflow, whoever started it.
  def handle_info(
        {:notify, notification, workflow_name, payload},
        %{assigns: %{workflow: %{name: workflow_name}}} = socket
      ) do
    socket =
      socket
      |> assign_workflow_and_its_lastest_execution(workflow_name)
      |> flash_notification(notification, workflow_name, payload)

    {:noreply, socket}
  end

  def handle_info({:notify, _notification, _workflow_name, _payload}, socket) do
    {:noreply, socket}
  end

  defp assign_workflow_and_its_lastest_execution(socket, workflow_name) do
    assign(socket,
      workflow: WorkflowStore.get(workflow_name),
      execution: Runner.last_execution(workflow_name)
    )
  end

  defp flash_notification(socket, notification, workflow_name, payload) do
    case {notification, payload} do
      {:workflow_started, _} ->
        put_flash(socket, :info, "Workflow #{workflow_name} started")

      {:workflow_finished, %{status: :completed}} ->
        put_flash(socket, :info, "Workflow #{workflow_name} finished")

      {:workflow_finished, %{status: :failed}} ->
        put_flash(socket, :error, "Workflow #{workflow_name} failed")

      {:workflow_failed, _} ->
        put_flash(socket, :error, "Workflow #{workflow_name} failed")

      _ ->
        socket
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.reset_button />
      <.main_title>Workflow {Phoenix.Naming.humanize(@workflow.name)}</.main_title>

      <.workflow_steps workflow={@workflow} execution={@execution}>
        <:workflow_input>
          <.input_form
            workflow={@workflow}
            value={@input_value}
            running={!!@execution && @execution.status == :in_progress}
          />
        </:workflow_input>
      </.workflow_steps>
    </Layouts.app>
    """
  end

  attr :workflow, :map, required: true
  attr :value, :string, required: true
  attr :running, :boolean, required: true

  def input_form(assigns) do
    key = assigns.workflow.input

    assigns =
      assign(assigns,
        label: Phoenix.Naming.humanize(key),
        key: key,
        type:
          if(RunFormat.textarea?(assigns.workflow, assigns.value), do: "textarea", else: "text"),
        placeholder: "Enter #{key}"
      )

    ~H"""
    <form id="start-workflow-form" phx-submit="start_workflow" phx-change="change_input">
      <div class="flex flex-row items-end gap-4">
        <div class="grow">
          <.input type="hidden" name="workflow_name" value={@workflow.name} />
          <.input
            id="workflow-input"
            type={@type}
            label={@label}
            name={@key}
            placeholder={@placeholder}
            value={@value}
            phx-debounce="300"
            tabindex="1"
          />
        </div>
        <.button
          id="start-workflow"
          variant="primary"
          class="btn btn-primary mb-2"
          disabled={@running}
          phx-disable-with="Starting…"
          tabindex="2"
        >
          <span :if={@running} class="loading loading-spinner loading-sm"></span>
          <.icon :if={!@running} name="hero-play" class="size-4" />
          {if @running, do: "Running…", else: "Start"}
        </.button>
      </div>
    </form>
    """
  end
end
