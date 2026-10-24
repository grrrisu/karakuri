defmodule KarakuriWeb.WorkflowLive.Show do
  use KarakuriWeb, :live_view

  alias Karakuri.Executor.Server
  import KarakuriWeb.WorkflowLive.Components

  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Karakuri.PubSub, "execution_event")
    end

    {:ok, assign(socket, page_title: "Workflows")}
  end

  def handle_params(params, _uri, socket) do
    socket = assign_workflow_and_its_lastest_execution(socket, params["workflow"])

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
    Server.reset()

    {:noreply,
     socket |> put_flash(:info, "Data has been reset") |> push_navigate(to: ~p"/workflows")}
  end

  def handle_event("start_workflow", %{"workflow_name" => workflow_name} = params, socket) do
    input_key = socket.assigns.workflow.input

    socket =
      case Server.start_workflow(workflow_name, %{input_key => Map.get(params, input_key)}) do
        :ok ->
          flash_notification(socket, :workflow_started, workflow_name)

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
        {:notify, notification, workflow_name, _payload},
        %{assigns: %{workflow: %{name: workflow_name}}} = socket
      ) do
    socket =
      socket
      |> assign_workflow_and_its_lastest_execution(workflow_name)
      |> flash_notification(notification, workflow_name)

    {:noreply, socket}
  end

  def handle_info({:notify, _notification, _workflow_name, _payload}, socket) do
    {:noreply, socket}
  end

  defp assign_workflow_and_its_lastest_execution(socket, workflow_name) do
    assign(socket,
      workflow: Server.get_workflow(workflow_name),
      execution: Server.get_last_execution(workflow_name)
    )
  end

  defp flash_notification(socket, notification, workflow_name) do
    case notification do
      :workflow_started -> put_flash(socket, :info, "Workflow #{workflow_name} started")
      :workflow_finished -> put_flash(socket, :info, "Workflow #{workflow_name} finished")
      :workflow_failed -> put_flash(socket, :error, "Workflow #{workflow_name} failed")
      _ -> socket
    end
  end

  def render(%{workflow: nil} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <div id="workflow-not-found" class="flex flex-col items-start gap-3">
        <.main_title>Workflow not found</.main_title>
        <p>There is no workflow with this name.</p>
        <.link navigate={~p"/workflows"} class="link">
          <.icon name="hero-arrow-left" class="size-4" /> All workflows
        </.link>
      </div>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.reset_button />
      <.main_title>Workflow {Phoenix.Naming.humanize(@workflow.name)}</.main_title>

      <.workflow_steps
        workflow_steps={@workflow.steps}
        execution={@execution}
      >
        <:workflow_input>
          <.input_form workflow={@workflow} />
        </:workflow_input>
        <:workflow_output :let={result}>
          <label class="text-gray-500">Result:</label>
          <span id="workflow-result">{format_result(result)}</span>
        </:workflow_output>
      </.workflow_steps>
    </Layouts.app>
    """
  end

  defp format_result(result) when is_binary(result) or is_nil(result), do: result
  defp format_result(result), do: Jason.encode!(result)

  def input_form(assigns) do
    key = assigns.workflow.input

    assigns =
      assign(assigns,
        label: key |> Phoenix.Naming.humanize(),
        key: key,
        placeholder: "Enter #{key}"
      )

    ~H"""
    <form id="start-workflow-form" phx-submit="start_workflow">
      <div class="flex flex-row justify-center items-center gap-4">
        <div class="grow">
          <.input type="hidden" name="workflow_name" value={@workflow.name} />
          <.input
            type="textarea"
            label={@label}
            name={@key}
            placeholder={@placeholder}
            value=""
            tabindex="1"
          />
        </div>
        <.button tabindex="2">
          <.icon name="hero-play" class="size-4" /> Start
        </.button>
      </div>
    </form>
    """
  end
end
