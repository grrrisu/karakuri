defmodule Karakuri.Designer do
  alias Karakuri.Designer.Prompt
  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Report
  alias Karakuri.Designer.Session

  alias Karakuri.Compiler
  alias Karakuri.Executor
  alias Karakuri.Executor.Execution
  alias Karakuri.Executor.WorkflowStore
  alias Karakuri.Executor.Workflow

  # The rule for a saved workflow's name, whether the model or the user picked it.
  @name_format ~r/^[a-z][a-z0-9_]*$/
  @name_max_length 64

  def start_session(requirement, sample, registry \\ Registry) do
    Registry.create_session(registry, requirement, sample)
  end

  @doc "The PubSub topic of a session's design events; see `Karakuri.Designer.Registry`."
  def topic(session_id), do: "design:" <> session_id

  @doc """
  Compiles `spec` and dry-runs it on `sample`. Knows nothing about sessions,
  budgets or the model.

  Compiles against the tools the agent sees (`Prompt.catalog/0`), so a hidden
  tool is unknown here and missing from the "unknown tool" message.
  Hand-built workflows don't come through here.
  """
  @spec run(String.t() | map(), String.t()) ::
          {:ok, Workflow.t(), Execution.t()}
          | {:error, {:invalid, [String.t()]}}
          | {:error, {:dry_run_failed, Execution.t()}}
  def run(spec, sample) do
    case Compiler.compile(spec, catalog: Prompt.catalog()) do
      {:ok, workflow} ->
        execution = Executor.execute(workflow, %{workflow.input => sample}, self())
        flush_notifications(workflow.name)

        if execution.status == :completed,
          do: {:ok, workflow, execution},
          else: {:error, {:dry_run_failed, execution}}

      {:error, errors} ->
        {:error, {:invalid, errors}}
    end
  end

  # The executor notifies the given pid of every step; nobody listens to a dry
  # run, and the messages would pile up in the caller's mailbox.
  defp flush_notifications(workflow_name) do
    receive do
      {:notify, _event, ^workflow_name, _payload} -> flush_notifications(workflow_name)
    after
      0 -> :ok
    end
  end

  # Agent-facing functions. They return `{:ok, map}` with a JSON-shaped map for
  # every expected outcome, refusals included; `{:error, _}` means a bug.

  @doc "Spends one check, dry-runs `spec` on the session's sample and records the attempt."
  def check_workflow(session_id, spec, registry \\ Registry) do
    case update_running(registry, session_id, &spend_check/1) do
      {:ok, session} ->
        report = Report.check(run(spec, session.sample), session.checks_left)

        Registry.get_and_update(registry, session_id, fn current ->
          %{
            current
            | attempts: [%{spec: spec, result: report, submitted?: false} | current.attempts]
          }
        end)

        {:ok, report}

      error ->
        refused_as_report(error)
    end
  end

  @doc """
  The gate. A spec is only accepted after `check_workflow` passed for it; otherwise
  the submit is refused, at no cost. Then `spec` is run again, and the session
  completes if it passes. A passing submit is free, even with no checks left. A
  failing one spends a check like `check_workflow`; with none left, it ends the
  session as failed.
  """
  def submit_workflow(session_id, spec, registry \\ Registry) do
    with {:ok, session} <- Registry.get_session(registry, session_id),
         :ok <- running(session),
         :ok <- checked(session, spec) do
      case run(spec, session.sample) do
        {:ok, workflow, execution} ->
          registry
          |> update_running(session_id, fn current ->
            with :ok <- checked(current, spec),
                 do: %{current | status: :completed, workflow: workflow, execution: execution}
          end)
          |> accepted()

        result ->
          registry
          |> update_running(session_id, &failed_submit(&1, spec, result))
          |> case do
            {:ok, %Session{status: :failed}} ->
              refused_as_report(budget_exhausted(), accepted: false)

            {:ok, updated} ->
              {:ok, Map.put(hd(updated.attempts).result, :accepted, false)}

            error ->
              refused_as_report(error, accepted: false)
          end
      end
    else
      error -> refused_as_report(error, accepted: false)
    end
  end

  defp failed_submit(session, spec, result) do
    checks_left = max(session.checks_left - 1, 0)
    attempt = %{spec: spec, result: Report.check(result, checks_left), submitted?: true}
    updated = %{session | checks_left: checks_left, attempts: [attempt | session.attempts]}

    if session.checks_left == 0,
      do: %{updated | status: :failed, reason: "check budget exhausted"},
      else: updated
  end

  # A submit must follow a passing check of the same spec, compared after decoding
  # so whitespace and key order don't matter. A spec that doesn't decode isn't
  # refused here: it fails the run like any invalid spec, and costs a check.
  defp checked(session, spec) do
    with {:ok, decoded} <- decode(spec) do
      if Enum.any?(
           session.attempts,
           &(&1.result.status == "passed" and decode(&1.spec) == {:ok, decoded})
         ),
         do: :ok,
         else: {:error, {:refused, "submit a spec only after check_workflow passed for it"}}
    else
      :error -> :ok
    end
  end

  defp decode(spec) when is_map(spec), do: spec |> Jason.encode!() |> decode()

  defp decode(spec) do
    case Jason.decode(spec) do
      {:ok, decoded} -> {:ok, decoded}
      {:error, _} -> :error
    end
  end

  @doc "Ends the session as impossible."
  def report_impossible(session_id, reason, suggested_tools, registry \\ Registry) do
    registry
    |> update_running(session_id, fn current ->
      %{current | status: :impossible, reason: reason, suggested_tools: suggested_tools}
    end)
    |> accepted()
  end

  @doc """
  Stores the workflow of a completed session on the executor side, under the
  model's name or under `name`. Both must pass `valid_name?/1`. Renaming only changes the workflow's name, never
  its steps. An existing name is refused, never overwritten.
  """
  def save_workflow(session_id, name \\ nil, registry \\ Registry, store \\ WorkflowStore) do
    with {:ok, session} <- Registry.get_session(registry, session_id),
         :ok <- savable(session),
         {:ok, name} <- workflow_name(session, name),
         :ok <- WorkflowStore.add(store, %{session.workflow | name: name}),
         {:ok, _session} <- Registry.get_and_update(registry, session_id, &mark_saved(&1, name)) do
      {:ok, name}
    end
  end

  defp savable(%Session{saved_as: saved_as}) when is_binary(saved_as),
    do: {:error, :already_saved}

  defp savable(%Session{status: :completed}), do: :ok
  defp savable(_session), do: {:error, :not_completed}

  defp workflow_name(session, nil), do: workflow_name(session, session.workflow.name)

  defp workflow_name(_session, name) do
    if valid_name?(name), do: {:ok, name}, else: {:error, :invalid_name}
  end

  @doc """
  Whether `name` can name a saved workflow: lowercase letters, digits and
  underscores, starting with a letter, at most #{@name_max_length} characters.
  """
  def valid_name?(name) when is_binary(name),
    do: String.length(name) <= @name_max_length and name =~ @name_format

  def valid_name?(_name), do: false

  defp mark_saved(%Session{saved_as: nil} = session, name), do: %{session | saved_as: name}
  defp mark_saved(_session, _name), do: {:error, :already_saved}

  # Applies `fun` atomically, but only while the session is running.
  defp update_running(registry, session_id, fun) do
    Registry.get_and_update(registry, session_id, fn session ->
      with :ok <- running(session), do: fun.(session)
    end)
  end

  defp running(%Session{status: :running}), do: :ok
  defp running(%Session{status: status}), do: {:error, {:refused, "session is #{status}"}}

  defp accepted({:ok, _session}), do: {:ok, %{accepted: true}}
  defp accepted(error), do: refused_as_report(error, accepted: false)

  defp spend_check(%Session{checks_left: 0}), do: budget_exhausted()

  defp spend_check(session), do: %{session | checks_left: session.checks_left - 1}

  defp budget_exhausted do
    budget = Session.check_budget()
    {:error, {:refused, "check budget exhausted (#{budget} of #{budget} used)"}}
  end

  defp refused_as_report(error, extra \\ [])

  defp refused_as_report({:error, {:refused, reason}}, extra),
    do: {:ok, reason |> Report.refused() |> Map.merge(Map.new(extra))}

  defp refused_as_report(error, _extra), do: error
end
