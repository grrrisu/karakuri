defmodule KarakuriWeb.DesignerLive.Components do
  use Phoenix.Component

  import KarakuriWeb.CoreComponents
  import KarakuriWeb.WorkflowLive.Components, only: [output_fields: 1, value: 1]

  alias Karakuri.Toolbox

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
        ran_tools: ran_tools(assigns.attempt),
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
          <div class="flex items-baseline gap-2">Output: <.value value={@result.output} /></div>
          <.dry_run_notes id_prefix={"attempt-#{@index}-"} tools={@ran_tools} />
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
          <.dry_run_notes id_prefix={"attempt-#{@index}-"} tools={@ran_tools} />
          <.attempt_steps steps={@result.steps} />
        <% _other -> %>
      <% end %>
    </div>
    """
  end

  # The catalog entries of the steps a check ran, in step order.
  defp ran_tools(%{spec: spec, result: %{steps: steps}}) do
    ran = MapSet.new(steps, & &1.name)

    with {:ok, %{"steps" => [_ | _] = spec_steps}} <- decode_spec(spec) do
      for %{"name" => name, "tool" => key} <- spec_steps,
          MapSet.member?(ran, name),
          {:ok, entry} <- [Toolbox.fetch_tool(key)],
          uniq: true,
          do: entry
    else
      _ -> []
    end
  end

  defp ran_tools(_attempt), do: []

  defp decode_spec(spec) when is_map(spec), do: {:ok, spec}
  defp decode_spec(spec) when is_binary(spec), do: Jason.decode(spec)
  defp decode_spec(_spec), do: :error

  @doc "The catalog entries of a compiled workflow's tools, in step order."
  def workflow_tools(workflow) do
    for step <- workflow.steps,
        {:ok, entry} <- [Toolbox.entry_for_module(step.tool)],
        uniq: true,
        do: entry
  end

  attr :tools, :list, required: true, doc: "catalog entries of the tools the dry run used"
  attr :id_prefix, :string, default: ""

  @doc "What a dry run did beyond computing: called external systems, gave varying results."
  def dry_run_notes(assigns) do
    assigns =
      assign(assigns,
        side_effects: for(%{side_effects?: true, key: key} <- assigns.tools, do: key),
        varies?: Enum.any?(assigns.tools, &(not &1.deterministic?))
      )

    ~H"""
    <p
      :if={@side_effects != []}
      id={@id_prefix <> "side-effects-note"}
      class="flex items-center gap-2 text-sm text-warning"
    >
      <.icon name="hero-bolt" class="size-4 shrink-0" />
      This dry run called external systems: {Enum.join(@side_effects, ", ")}.
    </p>
    <p
      :if={@varies?}
      id={@id_prefix <> "nondeterministic-note"}
      class="flex items-center gap-2 text-sm text-base-content/70"
    >
      <.icon name="hero-arrows-right-left" class="size-4 shrink-0" />
      Results will differ between runs.
    </p>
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
