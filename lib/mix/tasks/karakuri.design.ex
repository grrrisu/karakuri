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
    * `--generic-only` - hide `attenuation_composite@1` from the agent too, so it
      wires the measurement from generic tools. The IPlan and WLA tools stay:
      `iplan_work_order@1` is the only documented way to find a work order, and
      the other two are one call each.

  The task serves the endpoint itself (without asset watchers): dry runs that
  call the mock OMA API need its callbacks to reach this VM. Stop
  `mix phx.server` first, it uses the same port.
  """

  use Mix.Task

  alias Karakuri.Designer
  alias Karakuri.Designer.Agent.MockAgent
  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Session

  @switches [
    sample: :string,
    sample_file: :string,
    mock: :boolean,
    dump: :string,
    generic_only: :boolean
  ]
  @generic_only_hidden ["attenuation_composite@1"]
  # a check that waits for a callback takes seconds
  @timeout 300_000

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

    if opts[:generic_only],
      do: Application.put_env(:karakuri, :designer_hidden_tools, @generic_only_hidden)

    serve_endpoint()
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

  # Like `mix phx.server`, but without the esbuild/tailwind watchers.
  defp serve_endpoint do
    config = Application.get_env(:karakuri, KarakuriWeb.Endpoint, [])

    Application.put_env(
      :karakuri,
      KarakuriWeb.Endpoint,
      Keyword.merge(config, server: true, watchers: [])
    )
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

  @terminal_events [:request_completed, :request_failed, :request_cancelled]

  # Waits for the session to end and for the agent's stream to finish, so the
  # report has the final events and the token usage.
  defp design(requirement, sample) do
    {:ok, session} = Designer.start_session(requirement, sample)
    Phoenix.PubSub.subscribe(Karakuri.PubSub, Designer.topic(session.id))

    # Anything that happened before the subscription is already in the session.
    {:ok, current} = Registry.get_session(session.id)
    stream_done? = Enum.any?(current.messages, &(&1.kind in @terminal_events))
    await(session.id, current.status != :running, stream_done?)

    {:ok, session} = Registry.get_session(session.id)
    session
  end

  defp await(_id, true = _ended?, true = _stream_done?), do: :ok

  defp await(id, ended?, stream_done?) do
    # Once the session has ended, a crashed agent sends no terminal event.
    timeout = if ended?, do: 15_000, else: @timeout

    receive do
      {:design_ended, ^id, _status} -> await(id, true, stream_done?)
      {:design_event, ^id, %{kind: kind}} when kind in @terminal_events -> await(id, ended?, true)
      {:design_event, ^id, _event} -> await(id, ended?, stream_done?)
      {:design_checked, ^id, _attempt} -> await(id, ended?, stream_done?)
    after
      timeout ->
        if ended?,
          do: :ok,
          else: Mix.raise("the agent didn't finish within #{div(@timeout, 1000)} s")
    end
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
      "tools:   #{Enum.map_join(Karakuri.Designer.Prompt.catalog(), ", ", & &1.key)}",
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
      submitted = if attempt.submitted?, do: " (submitted)", else: ""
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
        "#{usage[:input_tokens]} input / #{usage[:output_tokens]} output tokens" <>
          cache(usage)

      _ ->
        "no usage reported"
    end
  end

  # Prompt cache counts, under the names req_llm or the raw Anthropic usage use.
  defp cache(usage) do
    read = usage[:cache_read_tokens] || usage[:cache_read_input_tokens]
    write = usage[:cache_creation_tokens] || usage[:cache_creation_input_tokens]

    if read || write,
      do: ", cache: #{read || 0} read / #{write || 0} written",
      else: ", no cache counts reported"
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
