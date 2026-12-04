defmodule Mix.Tasks.Karakuri.Design do
  @shortdoc "Runs one design session and prints what the agent did"

  @moduledoc """
  Runs the designer once, waits for the agent to finish and prints a report.

      mix karakuri.design "<requirement>" --sample "<text>"
      mix karakuri.design "<requirement>" --sample-file path/to/sample.txt

  Options:

    * `--mock` - use the scripted `MockAgent` instead of the real agent.
      Without it, the real agent is used, whatever `MOCK_AGENT` says.
    * `--dump path` - write the whole session to `path` (`inspect/2`, no limits)
  """

  use Mix.Task

  alias Karakuri.Designer
  alias Karakuri.Designer.Agent.MockAgent
  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Session

  @switches [sample: :string, sample_file: :string, mock: :boolean, dump: :string]
  @timeout 120_000

  @impl true
  def run(argv) do
    {opts, args} = OptionParser.parse!(argv, strict: @switches)
    requirement = requirement!(args)
    sample = sample!(opts)

    # runtime.exs picks the agent module from MOCK_AGENT, so override it after
    # the config is loaded and before the app starts.
    Mix.Task.run("app.config")

    agent_module = if opts[:mock], do: MockAgent, else: Designer.Agent

    if agent_module == Designer.Agent and not api_key?() do
      Mix.raise("ANTHROPIC_API_KEY is missing: set it in .env.dev, or pass --mock")
    end

    Application.put_env(:karakuri, :designer_agent_module, agent_module)
    Mix.Task.run("app.start")

    started_at = System.monotonic_time(:millisecond)
    session = design(requirement, sample)
    elapsed = System.monotonic_time(:millisecond) - started_at

    if path = opts[:dump], do: dump(path, session)

    model =
      if agent_module == MockAgent,
        do: "mock",
        else: "#{Designer.Agent.model()} → #{Jido.AI.resolve_model(Designer.Agent.model())}"

    session |> report(model, elapsed) |> Enum.join("\n") |> Mix.shell().info()
  end

  defp requirement!([requirement]), do: requirement

  defp requirement!(_args),
    do: Mix.raise(~s|usage: mix karakuri.design "<requirement>" --sample "<text>"|)

  defp sample!(opts) do
    cond do
      opts[:sample] -> opts[:sample]
      opts[:sample_file] -> File.read!(opts[:sample_file])
      true -> Mix.raise("pass the sample with --sample or --sample-file")
    end
  end

  defp api_key? do
    case Application.get_env(:req_llm, :anthropic_api_key) || System.get_env("ANTHROPIC_API_KEY") do
      key when is_binary(key) and key != "" -> true
      _ -> false
    end
  end

  defp design(requirement, sample) do
    {:ok, session} = Designer.start_session(requirement, sample)
    ref = Process.monitor(session.agent_task.pid)

    receive do
      {:DOWN, ^ref, :process, _pid, _reason} -> :ok
    after
      @timeout -> Mix.raise("the agent didn't finish within #{div(@timeout, 1000)} s")
    end

    # The task's result reaches the Registry before its :DOWN reaches us.
    _ = :sys.get_state(Registry)
    {:ok, session} = Registry.get_session(session.id)
    session
  end

  defp dump(path, session) do
    File.mkdir_p!(Path.dirname(path))

    File.write!(
      path,
      inspect(session, limit: :infinity, printable_limit: :infinity, pretty: true)
    )
  end

  defp report(session, model, elapsed) do
    budget = Session.check_budget()

    [
      "model:   #{model}",
      "status:  #{session.status}#{if session.reason, do: " (#{session.reason})"}",
      "checks:  #{budget - session.checks_left} of #{budget} used",
      "attempts:"
    ] ++
      attempts(session.attempts) ++
      workflow(session) ++
      [
        "events:  #{events(session.messages)}",
        "llm:     #{Enum.count(session.messages, &(&1.kind == :llm_started))} call(s), #{usage(session.messages)}",
        "time:    #{elapsed} ms"
      ]
  end

  defp attempts([]), do: ["  (none)"]

  defp attempts(attempts) do
    attempts
    |> Enum.reverse()
    |> Enum.with_index(1)
    |> Enum.map(fn {attempt, n} ->
      submitted = if attempt[:submitted], do: " (submitted)", else: ""
      "  #{n}. #{attempt_result(attempt.result)}#{submitted}"
    end)
  end

  defp attempt_result(%{status: "invalid", errors: errors}),
    do: "invalid, #{length(errors)} error(s)"

  defp attempt_result(%{status: "failed", failed_step: step, error: error}),
    do: "failed at #{step}: #{error}"

  defp attempt_result(%{status: status}), do: status

  defp workflow(%Session{workflow: nil}), do: []

  defp workflow(%Session{workflow: workflow, execution: execution}) do
    [
      "workflow: #{workflow.name}, steps: #{Enum.map_join(workflow.steps, ", ", & &1.name)}",
      "output:  #{inspect(execution.output)}"
    ]
  end

  # :request_completed carries the usage summed over the whole request.
  defp usage(messages) do
    case Enum.find(messages, &(&1.kind == :request_completed)) do
      %{data: %{usage: %{} = usage}} ->
        "#{usage[:input_tokens]} input / #{usage[:output_tokens]} output tokens"

      _ ->
        "no usage reported"
    end
  end

  # Event kinds in order; consecutive repeats are counted.
  defp events([]), do: "(none)"

  defp events(messages) do
    messages
    |> Enum.map(& &1.kind)
    |> Enum.chunk_by(& &1)
    |> Enum.map_join(", ", fn
      [kind] -> "#{kind}"
      [kind | _] = run -> "#{kind} ×#{length(run)}"
    end)
  end
end
