defmodule Karakuri.Designer do
  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Report
  alias Karakuri.Designer.Session

  alias Karakuri.Compiler
  alias Karakuri.Executor
  alias Karakuri.Executor.Execution
  alias Karakuri.Executor.Workflow

  def start_session(requirement, sample, registry \\ Registry) do
    Registry.create_session(registry, requirement, sample)
  end

  @doc """
  Compiles `spec` and dry-runs it on `sample`. Knows nothing about sessions,
  budgets or the model.
  """
  @spec run(String.t() | map(), String.t()) ::
          {:ok, Workflow.t(), Execution.t()}
          | {:error, {:invalid, [String.t()]}}
          | {:error, {:dry_run_failed, Execution.t()}}
  def run(spec, sample) do
    case Compiler.compile(spec) do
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
          %{current | attempts: [%{spec: spec, result: report} | current.attempts]}
        end)

        {:ok, report}

      error ->
        refused_as_report(error)
    end
  end

  @doc """
  The gate: re-runs `spec` and completes the session if it passes. A passing submit
  is free, even with no checks left. A failing one spends a check like
  `check_workflow`; with none left, it ends the session as failed.
  """
  def submit_workflow(session_id, spec, registry \\ Registry) do
    with {:ok, session} <- Registry.get_session(registry, session_id),
         :ok <- running(session) do
      case run(spec, session.sample) do
        {:ok, workflow, execution} ->
          registry
          |> update_running(session_id, fn current ->
            %{current | status: :completed, workflow: workflow, execution: execution}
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
    attempt = %{spec: spec, result: Report.check(result, checks_left), submitted: true}
    updated = %{session | checks_left: checks_left, attempts: [attempt | session.attempts]}

    if session.checks_left == 0,
      do: %{updated | status: :failed, reason: "check budget exhausted"},
      else: updated
  end

  @doc "Ends the session as impossible."
  def report_impossible(session_id, reason, suggested_tools, registry \\ Registry) do
    registry
    |> update_running(session_id, fn current ->
      %{current | status: :impossible, reason: reason, suggested_tools: suggested_tools}
    end)
    |> accepted()
  end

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
