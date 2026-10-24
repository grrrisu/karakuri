defmodule KarakuriWeb.DesignerLive.New do
  use KarakuriWeb, :live_view

  alias Karakuri.Designer

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Design a workflow")}
  end

  # ?requirement=…&sample=… prefill the form; "Try again" links here with both.
  @impl true
  def handle_params(params, _uri, socket) do
    values = %{
      "requirement" => Map.get(params, "requirement", ""),
      "sample" => Map.get(params, "sample", "")
    }

    {:noreply, assign(socket, form: to_form(values, as: :design))}
  end

  @impl true
  def handle_event("start", %{"design" => params}, socket) do
    requirement = params |> Map.get("requirement", "") |> String.trim()
    # Kept as typed: whitespace in the sample can matter to a pattern.
    sample = Map.get(params, "sample", "")

    case blank_errors(requirement, sample) do
      [] ->
        case Designer.start_session(requirement, sample) do
          {:ok, session} ->
            {:noreply, push_navigate(socket, to: ~p"/designer/#{session.id}")}

          {:error, reason} ->
            {:noreply,
             socket
             |> put_flash(:error, "The designer couldn't start: #{inspect(reason)}")
             |> assign(form: to_form(params, as: :design))}
        end

      errors ->
        {:noreply, assign(socket, form: to_form(params, as: :design, errors: errors))}
    end
  end

  defp blank_errors(requirement, sample) do
    for {field, value} <- [requirement: requirement, sample: sample],
        String.trim(value) == "",
        do: {field, {"can't be blank", []}}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.main_title>Design a workflow</.main_title>
      <p class="mb-6 max-w-3xl text-base-content/70">
        Describe what to extract and paste an example. An agent designs the workflow and
        tests it on your example; you check the extracted values before saving it.
      </p>

      <.form for={@form} id="design-form" phx-submit="start" class="max-w-3xl">
        <.input
          field={@form[:requirement]}
          type="textarea"
          label="What should the workflow extract?"
          rows="3"
          placeholder="Extract the invoice total."
        />
        <.input
          field={@form[:sample]}
          type="textarea"
          label="Sample input"
          rows="10"
          class="w-full textarea font-mono text-sm"
        />
        <p class="-mt-1 mb-4 text-sm text-base-content/60">
          The agent sees this text to design the workflow and tests it on it.
        </p>
        <.button id="start-design" variant="primary" phx-disable-with="Starting…">
          <.icon name="hero-sparkles" class="size-4" /> Design it
        </.button>
      </.form>
    </Layouts.app>
    """
  end
end
