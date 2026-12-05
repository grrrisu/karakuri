defmodule KarakuriWeb.WorkflowLive.Components do
  @moduledoc """
  The run of a workflow as a timeline: the input, one card per step and the
  result panel. Shared by the run page (`WorkflowLive.Show`) and the
  designer's dry run (`DesignerLive.Show`), so both look the same. Text comes
  from `KarakuriWeb.RunFormat`.
  """
  use Phoenix.Component

  alias Karakuri.Executor.Execution
  alias Karakuri.Executor.Workflow
  alias Karakuri.Toolbox
  alias KarakuriWeb.RunFormat

  import KarakuriWeb.CoreComponents

  def reset_button(assigns) do
    ~H"""
    <div class="flex justify-end">
      <.button id="reset-workflows" phx-click="reset">
        <.icon
          name="hero-arrow-uturn-left"
          class="size-4"
        /> Reset
      </.button>
    </div>
    """
  end

  def bg_class_for_status(status) do
    Map.get(
      %{
        in_progress: "bg-info",
        completed: "bg-success",
        failed: "bg-error"
      },
      status
    )
  end

  attr :workflow, Workflow, required: true
  attr :execution, Execution, default: nil
  attr :result_id, :string, default: "workflow-result", doc: "DOM id of the result panel"
  slot :workflow_input, required: true

  @doc "The timeline of a workflow and its execution, ending in the result panel."
  def workflow_steps(assigns) do
    execution_steps = (assigns.execution && assigns.execution.steps) || []

    steps =
      Enum.map(assigns.workflow.steps, fn step ->
        {step, Enum.find(execution_steps, &(&1.name == step.name))}
      end)

    assigns =
      assign(assigns,
        steps: steps,
        started: !is_nil(assigns.execution),
        finished: assigns.execution && assigns.execution.status == :completed,
        started_at: get_in(List.first(steps), [Access.elem(1), Access.key(:started_at)]),
        finished_at: get_in(List.last(steps), [Access.elem(1), Access.key(:finished_at)])
      )

    ~H"""
    <%!-- daisyUI gives the time column as much width as the cards. Each row is its own
    grid, so the column gets a fixed width (and times tabular digits) to keep the line straight. --%>
    <ul class="timeline timeline-vertical [--timeline-col-start:7rem]">
      <li>
        <div class="timeline-start">
          <.time time={@started_at} />
        </div>
        <div class="timeline-middle">
          <.icon name="hero-inbox-arrow-down" class="size-4" />
        </div>
        <div class="timeline-end w-full">
          {render_slot(@workflow_input)}
        </div>
        <hr class={@started && "bg-success"} />
      </li>
      <.workflow_step
        :for={{workflow_step, execution_step} <- @steps}
        step={workflow_step}
        execution_step={execution_step}
        :key={workflow_step.name}
      />
      <li>
        <hr class={@finished && "bg-success"} />
        <div class="timeline-start">
          <.time time={@finished_at} />
        </div>
        <div class="timeline-middle">
          <.icon name="hero-inbox-arrow-down" class="size-4" />
        </div>
        <div class="timeline-end timeline-box min-w-full min-h-10">
          <.run_result id={@result_id} workflow={@workflow} execution={@execution} />
        </div>
      </li>
    </ul>
    """
  end

  attr :id, :string, required: true
  attr :workflow, Workflow, required: true
  attr :execution, Execution, default: nil

  @doc """
  What came out of a run: its status and duration, then one row per named
  output, or the single value. A failed run says where it stopped.
  """
  def run_result(assigns) do
    execution = assigns.execution
    output = execution && execution.output

    assigns =
      assign(assigns,
        status: execution && execution.status,
        duration: RunFormat.run_duration(execution),
        named: named_outputs(assigns.workflow.output, output),
        single: if(is_list(assigns.workflow.output), do: nil, else: output),
        stopped_at: execution && Enum.find(execution.steps, &(&1.status == :failed))
      )

    ~H"""
    <section id={@id} data-status={@status || "not_run"} class="space-y-3">
      <div class="flex flex-wrap items-center gap-3">
        <h3 class="font-semibold">Result</h3>
        <.run_status_badge :if={@status} id={"#{@id}-status"} status={@status} />
        <span
          :if={@duration && @status != :in_progress}
          id={"#{@id}-duration"}
          class="text-sm tabular-nums text-base-content/60"
        >
          <.icon name="hero-clock" class="size-4" /> {@duration}
        </span>
      </div>

      <p :if={is_nil(@status)} id={"#{@id}-not-run"} class="text-base-content/60">
        Not run yet
      </p>

      <dl :if={@named != []} class="grid grid-cols-[max-content_1fr] gap-x-4 gap-y-2">
        <%= for {name, value} <- @named do %>
          <dt class="text-base-content/60">{RunFormat.label(name)}</dt>
          <dd id={"#{@id}-#{name}"} class="min-w-0 text-base"><.value value={value} /></dd>
        <% end %>
      </dl>

      <div :if={not is_nil(@single)} id={"#{@id}-value"} class="text-lg">
        <.value value={@single} />
      </div>

      <p :if={@stopped_at} id={"#{@id}-stopped"} class="flex items-center gap-2 text-error">
        <.icon name="hero-exclamation-triangle" class="size-4" /> The run stopped at step
        <a href={"#workflow-step-#{@stopped_at.name}"} class="link font-semibold">
          {RunFormat.label(@stopped_at.name)}
        </a>
      </p>
    </section>
    """
  end

  # the named outputs that have a value, in definition order
  defp named_outputs(named, output) when is_list(named) and is_map(output) do
    for {name, _ref} <- named, Map.has_key?(output, name), do: {name, output[name]}
  end

  defp named_outputs(_output, _value), do: []

  attr :id, :string, required: true
  attr :status, :atom, required: true

  def run_status_badge(assigns) do
    ~H"""
    <span
      id={@id}
      data-status={@status}
      class={[
        "badge badge-sm gap-1",
        @status == :in_progress && "badge-info",
        @status == :completed && "badge-success",
        @status == :failed && "badge-error"
      ]}
    >
      <span :if={@status == :in_progress} class="loading loading-spinner loading-xs"></span>
      {status_label(@status)}
    </span>
    """
  end

  defp status_label(:in_progress), do: "running"
  defp status_label(status), do: to_string(status)

  attr :step, Workflow.Step, required: true
  attr :execution_step, Execution.Step, default: nil

  @doc "One step: its tool, its inputs with where they come from, its output or error."
  def workflow_step(assigns) do
    execution_step = assigns.execution_step
    status = execution_step && execution_step.status

    entry =
      case Toolbox.entry_for_module(assigns.step.tool) do
        {:ok, entry} -> entry
        :error -> nil
      end

    assigns =
      assign(assigns,
        name: RunFormat.label(assigns.step.name),
        tool: (entry && entry.key) || inspect(assigns.step.tool),
        inputs: inputs(assigns.step.input, entry, execution_step),
        status: status,
        started_at: execution_step && execution_step.started_at,
        duration:
          execution_step &&
            RunFormat.duration(execution_step.started_at, execution_step.finished_at),
        bg_class: bg_class_for_status(status),
        output: (execution_step && execution_step.output) || %{},
        error: execution_step && execution_step.error,
        error_details: execution_step && RunFormat.error_details(execution_step.error)
      )

    ~H"""
    <li id={"workflow-step-#{@step.name}"} class="scroll-mt-24">
      <hr class={@bg_class} />
      <div class="timeline-start">
        <.time time={@started_at} />
      </div>
      <div class="timeline-middle">
        <.icon
          :if={@status == :in_progress}
          name="hero-cog-6-tooth animate-spin"
          class="size-4 bg-info"
        />
        <.icon :if={@status == :completed} name="hero-check-circle" class="size-4 bg-success" />
        <.icon :if={@status == :failed} name="hero-x-circle" class="size-4 bg-error" />
        <.icon :if={is_nil(@status)} name="hero-ellipsis-horizontal-circle" class="size-4" />
      </div>
      <div class="timeline-end timeline-box w-full min-w-0 space-y-3 transition-shadow duration-200 hover:shadow-md target:ring-2 target:ring-primary">
        <div class="flex flex-wrap items-center justify-between gap-2">
          <p class="font-semibold">{@name}</p>
          <div class="flex items-center gap-2 text-sm">
            <span id={"workflow-step-#{@step.name}-tool"} class="badge badge-ghost font-mono">
              {@tool}
            </span>
            <span
              :if={@duration}
              id={"workflow-step-#{@step.name}-duration"}
              class="tabular-nums text-base-content/60"
            >
              {@duration}
            </span>
          </div>
        </div>

        <div :if={@inputs != []} class="text-sm">
          <p class="mb-1 text-xs font-semibold uppercase tracking-wide text-base-content/50">
            Inputs
          </p>
          <dl class="grid grid-cols-[max-content_max-content_1fr] gap-x-3 gap-y-1">
            <%= for input <- @inputs do %>
              <dt class="text-base-content/60">{RunFormat.label(input.key)}</dt>
              <dd id={"workflow-step-#{@step.name}-source-#{input.key}"} class="text-base-content/60">
                <%= case input.source do %>
                  <% {text, nil} -> %>
                    <span>{text}</span>
                  <% {text, step} -> %>
                    <a href={"#workflow-step-#{step}"} class="link link-hover">{text}</a>
                  <% nil -> %>
                <% end %>
              </dd>
              <dd id={"workflow-step-#{@step.name}-input-#{input.key}"} class="min-w-0">
                <.value :if={input.value != :none} value={input.value} />
                <span :if={input.value == :none} class="text-base-content/40">—</span>
              </dd>
            <% end %>
          </dl>
        </div>

        <div :if={@output != %{}} id={"workflow-step-#{@step.name}-output"} class="text-sm">
          <p class="mb-1 text-xs font-semibold uppercase tracking-wide text-base-content/50">
            Output
          </p>
          <.output_fields output={@output} />
        </div>

        <div
          :if={@error}
          id={"workflow-step-#{@step.name}-error"}
          class="rounded-box bg-error/10 p-2 text-sm text-error"
        >
          <p class="font-mono break-words">{RunFormat.error_text(@error)}</p>
          <details :if={@error_details} class="mt-1">
            <summary class="cursor-pointer text-xs">Details</summary>
            <pre class="mt-1 max-h-64 overflow-auto whitespace-pre-wrap text-xs">{@error_details}</pre>
          </details>
        </div>
      </div>
      <hr class={@bg_class} />
    </li>
    """
  end

  # The step's inputs in the tool's param order: the source of each, and its
  # value once the step has run (the literal before; `:none` for a ref).
  defp inputs(input, entry, execution_step) do
    keys =
      if entry,
        do: for({key, _opts} <- entry.input, Map.has_key?(input, key), do: key),
        else: input |> Map.keys() |> Enum.sort()

    resolved = (execution_step && execution_step.input) || %{}

    for key <- keys do
      definition = Map.fetch!(input, key)
      source = RunFormat.source(definition)

      value =
        case Map.fetch(resolved, key) do
          {:ok, value} -> value
          :error -> if source, do: :none, else: definition
        end

      %{key: key, source: source, value: value}
    end
  end

  attr :output, :map, required: true

  @doc "A step's output, one line per field."
  def output_fields(assigns) do
    ~H"""
    <dl :if={@output != %{}} class="grid grid-cols-[max-content_1fr] gap-x-3 gap-y-1 text-sm">
      <%= for {field, value} <- Enum.sort(@output) do %>
        <dt class="text-base-content/60">{RunFormat.label(field)}</dt>
        <dd class="min-w-0"><.value value={value} /></dd>
      <% end %>
    </dl>
    """
  end

  attr :value, :any, required: true

  @doc "A value on one line, or collapsed with a summary when it is large."
  def value(assigns) do
    ~H"""
    <%= if RunFormat.collapse?(@value) do %>
      <details class="group">
        <summary class="cursor-pointer font-mono text-sm text-base-content/80 hover:text-base-content">
          {RunFormat.summary(@value)}
        </summary>
        <pre class="mt-1 max-h-96 overflow-auto rounded-box bg-base-200 p-2 text-xs">{RunFormat.pretty(@value)}</pre>
      </details>
    <% else %>
      <span class="font-mono break-all">{RunFormat.inline(@value)}</span>
    <% end %>
    """
  end

  @doc "A value from a step's output or a run's result, as text."
  def format_value(value), do: RunFormat.inline(value)

  def time(%{time: nil} = assigns) do
    ~H"""
    <span class="tabular-nums">--:--:--.---</span>
    """
  end

  def time(assigns) do
    assigns =
      assign(
        assigns,
        :time,
        assigns.time |> DateTime.truncate(:millisecond) |> Calendar.strftime("%H:%M:%S.%f")
      )

    ~H"""
    <span class="tabular-nums">{@time}</span>
    """
  end
end
