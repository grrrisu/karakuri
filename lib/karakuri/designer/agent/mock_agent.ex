defmodule Karakuri.Designer.Agent.MockAgent do
  @moduledoc """
  Scripted stand-in for the designer agent. It calls the real Actions with the
  real `tool_context`, so budget, dry runs and session updates all happen;
  only the model is fake.

  The scenario is picked from the requirement:
  - contains "impossible": calls `report_impossible`
  - contains "give up": one failing check, then ends without submitting
  - otherwise: an invalid check, a passing check, then `submit_workflow`
  """
  @behaviour Karakuri.Designer.Agent.Behaviour

  alias Karakuri.Designer.Actions.CheckWorkflow
  alias Karakuri.Designer.Actions.ReportImpossible
  alias Karakuri.Designer.Actions.SubmitWorkflow

  @result %{mocked: true} |> Jason.encode!()

  @valid_spec Jason.encode!(%{
                name: "find_number",
                input: "text",
                steps: [
                  %{
                    name: "number",
                    tool: "regex@1",
                    input: %{text: ["args", "text"], pattern: "\\d+"}
                  }
                ],
                output: ["ref", "number", "match"]
              })

  @invalid_spec String.replace(@valid_spec, "regex@1", "regexp@1")

  # :llm_completed: the agent’s text between tool calls.
  # :tool_started: “checking draft 2…”.
  # :tool_completed: the check result in the timeline.
  # :request_failed

  @impl true
  def ask_stream(_pid, message, opts \\ []) do
    context = Keyword.get(opts, :tool_context, %{})
    request = %{id: "mock-request-#{System.unique_integer([:positive])}", status: :pending}

    message |> requirement() |> script() |> Enum.each(&call(&1, context))

    events = [
      %{
        kind: :request_started,
        data: %{query: message, config_fingerprint: "mock-fingerprint"}
      },
      %{
        kind: :llm_started,
        llm_call_id: "mock-call-1",
        data: %{model: "mock:model", message_count: 2, call_id: "mock-call-1"}
      },
      # Per-token events, as a streaming model sends them. AgentTask drops them.
      %{kind: :llm_delta, data: %{chunk_type: :content, delta: "Done", model: "mock:model"}},
      %{kind: :llm_delta, data: %{chunk_type: :content, delta: ".", model: "mock:model"}},
      %{
        kind: :request_completed,
        data: %{
          result: @result,
          termination_reason: :final_answer
        }
      }
    ]

    {:ok, %{request: request, events: events}}
  end

  @impl true
  def await(_request, _opts) do
    # A delay so the dev UI shows the session running; 0 in test.
    delay = Application.get_env(:karakuri, :mock_agent_delay, 0)

    receive do
    after
      delay -> {:ok, @result}
    end
  end

  # The mock has no agent process; AgentTask doesn't call these for a mocked agent.
  @impl true
  def start_agent(_id), do: {:ok, self()}

  @impl true
  def stop_agent(_pid), do: :ok

  @impl true
  def mocked?(), do: true

  defp script(requirement) do
    cond do
      requirement =~ "impossible" ->
        [
          {ReportImpossible, %{reason: "The text is in a PDF.", suggested_tools: ["pdf2text"]}}
        ]

      requirement =~ "give up" ->
        [{CheckWorkflow, %{spec: @invalid_spec}}]

      true ->
        [
          {CheckWorkflow, %{spec: @invalid_spec}},
          {CheckWorkflow, %{spec: @valid_spec}},
          {SubmitWorkflow, %{spec: @valid_spec}}
        ]
    end
  end

  defp call({action, params}, context) do
    {:ok, _result} = action.run(params, context)
  end

  defp requirement(message) do
    case Regex.run(~r{<requirement>(.*)</requirement>}s, message) do
      [_all, requirement] -> requirement
      nil -> message
    end
  end
end
