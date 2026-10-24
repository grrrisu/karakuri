defmodule KarakuriWeb.DesignerLive.Components do
  use Phoenix.Component

  import KarakuriWeb.CoreComponents
  import KarakuriWeb.WorkflowLive.Components, only: [output_fields: 1, format_value: 1]

  attr :status, :atom, required: true

  @doc "The session's status as a badge."
  def status_badge(assigns) do
    assigns =
      assign(assigns,
        class:
          Map.fetch!(
            %{
              running: "badge-info",
              completed: "badge-success",
              impossible: "badge-warning",
              failed: "badge-error"
            },
            assigns.status
          )
      )

    ~H"""
    <span id="design-status" data-status={@status} class={["badge gap-1", @class]}>
      <.icon :if={@status == :running} name="hero-arrow-path" class="size-3 animate-spin" />
      {@status}
    </span>
    """
  end

  attr :entry, :map, required: true

  @doc "One timeline entry; see `KarakuriWeb.DesignerLive.Timeline` for the types."
  def timeline_entry(%{entry: %{type: :tool}} = assigns) do
    ~H"""
    <p class="flex items-center gap-2 text-base-content/70">
      <.icon name="hero-wrench-screwdriver" class="size-4" /> {@entry.label}
    </p>
    """
  end

  def timeline_entry(%{entry: %{type: :attempt}} = assigns) do
    ~H"""
    <.attempt index={@entry.index} attempt={@entry.attempt} />
    """
  end

  def timeline_entry(%{entry: %{type: :reasoning}} = assigns) do
    ~H"""
    <.reasoning id={@entry.id} text={@entry.text} />
    """
  end

  def timeline_entry(%{entry: %{type: :text}} = assigns) do
    ~H"""
    <p class="flex gap-2 whitespace-pre-line">
      <.icon name="hero-chat-bubble-left-ellipsis" class="size-4 shrink-0 mt-1" />
      <span>{@entry.text}</span>
    </p>
    """
  end

  def timeline_entry(%{entry: %{type: :warning}} = assigns) do
    ~H"""
    <p role="alert" class="alert alert-warning">
      <.icon name="hero-exclamation-triangle" class="size-4" /> {@entry.text}
    </p>
    """
  end

  attr :index, :integer, required: true
  attr :attempt, :map, required: true, doc: "%{spec, result, submitted?}; result is a Report map"

  @doc "A recorded check (or failed submit) and its result."
  def attempt(assigns) do
    result = assigns.attempt.result

    assigns =
      assign(assigns,
        status: result.status,
        result: result,
        kind: if(assigns.attempt.submitted?, do: "Submit", else: "Draft")
      )

    ~H"""
    <div
      id={"attempt-#{@index}"}
      data-status={@status}
      class={[
        "rounded-box border p-3 space-y-2",
        @status == "passed" && "border-success",
        @status != "passed" && "border-error"
      ]}
    >
      <p class="flex items-center gap-2 font-semibold">
        <.icon :if={@status == "passed"} name="hero-check-circle" class="size-5 text-success" />
        <.icon :if={@status != "passed"} name="hero-x-circle" class="size-5 text-error" />
        {@kind} {@index} {@status}
      </p>

      <%= case @status do %>
        <% "passed" -> %>
          <p>Output: <span class="font-mono">{format_value(@result.output)}</span></p>
          <.attempt_steps steps={@result.steps} />
        <% "invalid" -> %>
          <ul class="list-disc pl-5 text-sm">
            <li :for={error <- @result.errors} class="font-mono">{error}</li>
          </ul>
        <% "failed" -> %>
          <p class="text-sm">
            Step <strong>{@result.failed_step}</strong>:
            <span class="font-mono">{@result.error}</span>
          </p>
          <.attempt_steps steps={@result.steps} />
        <% _other -> %>
      <% end %>
    </div>
    """
  end

  attr :steps, :list, required: true

  defp attempt_steps(assigns) do
    ~H"""
    <ol class="space-y-1 text-sm">
      <li :for={step <- @steps} class="pl-2 border-l-2 border-base-300">
        <p class="font-semibold">{step.name}</p>
        <.output_fields :if={Map.has_key?(step, :output)} output={step.output} />
        <p :if={Map.has_key?(step, :error)} class="font-mono text-error">{step.error}</p>
      </li>
    </ol>
    """
  end

  attr :id, :string, required: true
  attr :text, :string, required: true

  @doc "The model's thinking, collapsed."
  def reasoning(assigns) do
    ~H"""
    <details id={@id} class="collapse collapse-arrow bg-base-200">
      <summary class="collapse-title text-sm font-semibold">
        <.icon name="hero-light-bulb" class="size-4" /> Reasoning
      </summary>
      <div class="collapse-content text-sm whitespace-pre-line text-base-content/80">
        {@text}
      </div>
    </details>
    """
  end
end
