defmodule Karakuri.Designer.Agent.MockAgent do
  @moduledoc """
  Scripted stand-in for the designer agent. It calls the real Actions with the
  real `tool_context`, so budget, dry runs and session updates all happen;
  only the model is fake.

  The scenario is picked from the requirement:
  - contains "wait": waits for a `:go` message (sent to the agent task) before the
    first event, then goes on with one of the scenarios below
  - contains "impossible": calls `report_impossible`
  - contains "give up": one failing check, then ends without submitting
  - contains "ZTD": checks and submits demo 3 (IPlan work order → date check →
    WLA ZTD start → measurement → work order completed); the dry runs call the
    mock APIs for real. A sample whose work order isn't due fails the check, and
    the submit is refused.
  - contains "optical": checks and submits an optical level measurement
    (`json@1` → `attenuation_composite@1`); the dry runs call the OMA API for real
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

  # Demo 2; the sample is a JSON request like {"device": "ipd-504", "port": "2"}.
  @optical_spec Jason.encode!(%{
                  name: "measure_optical_levels",
                  input: "request",
                  steps: [
                    %{
                      name: "device",
                      tool: "json@1",
                      input: %{json: ["args", "request"], paths: "device"}
                    },
                    %{
                      name: "port",
                      tool: "json@1",
                      input: %{json: ["args", "request"], paths: "port"}
                    },
                    %{
                      name: "measure",
                      tool: "attenuation_composite@1",
                      input: %{device: ["ref", "device", "value"], port: ["ref", "port", "value"]}
                    }
                  ],
                  # ordered, so the names keep this order in the spec's JSON
                  output:
                    Jason.OrderedObject.new(
                      rx_levels: ["ref", "measure", "rx"],
                      statuses: ["ref", "measure", "status_messages"]
                    )
                })

  # Demo 3; the sample is a hostname like ipd-mus999-olt-fh-01.
  @ztd_spec Jason.encode!(%{
              name: "ztd_predeployment",
              input: "hostname",
              steps: [
                %{
                  name: "work_order",
                  tool: "iplan_work_order@1",
                  input: %{hostname: ["args", "hostname"]}
                },
                %{
                  name: "within_dates",
                  tool: "date_window@1",
                  input: %{
                    from: ["ref", "work_order", "requested_start_date"],
                    to: ["ref", "work_order", "requested_completion_date"]
                  }
                },
                %{
                  name: "ztd",
                  tool: "wla_ztd_start@1",
                  input: %{hostname: ["args", "hostname"], esn: "ESN-POC-0001"}
                },
                %{
                  name: "port",
                  tool: "tmf_reader@1",
                  input: %{work_order: ["ref", "work_order", "work_order"], property: "port"}
                },
                %{
                  name: "measure",
                  tool: "attenuation_composite@1",
                  input: %{device: ["args", "hostname"], port: ["ref", "port", "value"]}
                },
                %{
                  name: "complete",
                  tool: "iplan_complete_work_order@1",
                  input: %{id: ["ref", "work_order", "id"]}
                }
              ],
              output:
                Jason.OrderedObject.new(
                  rx_levels: ["ref", "measure", "rx"],
                  statuses: ["ref", "measure", "status_messages"],
                  work_order_id: ["ref", "work_order", "id"]
                )
            })

  # The events are a lazy stream, like the real agent's: each tool call runs
  # while the task consumes the stream, between its :tool_started and
  # :tool_completed events. Event shapes follow Jido.AI.Runtime.Event.
  @impl true
  def ask_stream(_pid, message, opts \\ []) do
    context = Keyword.get(opts, :tool_context, %{})
    request = %{id: "mock-request-#{System.unique_integer([:positive])}", status: :pending}
    requirement = requirement(message)

    start = fn ->
      if requirement =~ "wait", do: wait_for_go()

      [
        %{
          kind: :request_started,
          data: %{query: message, config_fingerprint: "mock-fingerprint"}
        },
        %{
          kind: :llm_started,
          llm_call_id: "mock-call-1",
          data: %{model: "mock:model", message_count: 2, call_id: "mock-call-1"}
        },
        # Per-token and bookkeeping events, as the real stream sends them. AgentTask drops them.
        %{kind: :llm_delta, data: %{chunk_type: :content, delta: "Done", model: "mock:model"}},
        %{kind: :llm_delta, data: %{chunk_type: :content, delta: ".", model: "mock:model"}},
        %{kind: :checkpoint, data: %{token: "mock-token", reason: :after_llm}},
        %{kind: :keepalive, data: %{source: :tool_execution}},
        %{
          kind: :llm_completed,
          llm_call_id: "mock-call-1",
          data: %{
            call_id: "mock-call-1",
            turn_type: :tool_calls,
            text: "Let me try a first draft.",
            thinking_content: nil
          }
        }
      ]
    end

    calls =
      requirement
      |> script()
      |> Enum.with_index(1)
      |> Enum.flat_map(fn {call, n} -> tool_call(call, "mock-tool-#{n}", context) end)

    finish = fn ->
      [%{kind: :request_completed, data: %{result: @result, termination_reason: :final_answer}}]
    end

    events =
      ([start | calls] ++ [finish])
      |> Stream.flat_map(& &1.())
      |> Stream.with_index(1)
      |> Stream.map(fn {event, n} -> Map.put(event, :id, "mock-evt-#{n}") end)

    {:ok, %{request: request, events: events}}
  end

  defp tool_call({action, params}, tool_call_id, context) do
    name = action.name()
    arguments = Map.new(params, fn {key, value} -> {Atom.to_string(key), value} end)

    [
      fn ->
        [
          %{
            kind: :tool_started,
            tool_name: name,
            tool_call_id: tool_call_id,
            data: %{tool_call_id: tool_call_id, tool_name: name, arguments: arguments}
          }
        ]
      end,
      fn ->
        {:ok, result} = action.run(params, context)

        [
          %{
            kind: :tool_completed,
            tool_name: name,
            tool_call_id: tool_call_id,
            data: %{tool_call_id: tool_call_id, tool_name: name, result: {:ok, result, []}}
          }
        ]
      end
    ]
  end

  # The "wait" scenario lets a test subscribe before the first event.
  defp wait_for_go do
    receive do
      :go -> :ok
    after
      5_000 -> :ok
    end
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

      requirement =~ "ZTD" ->
        [
          {CheckWorkflow, %{spec: @ztd_spec}},
          {SubmitWorkflow, %{spec: @ztd_spec}}
        ]

      requirement =~ "optical" ->
        [
          {CheckWorkflow, %{spec: @optical_spec}},
          {SubmitWorkflow, %{spec: @optical_spec}}
        ]

      true ->
        [
          {CheckWorkflow, %{spec: @invalid_spec}},
          {CheckWorkflow, %{spec: @valid_spec}},
          {SubmitWorkflow, %{spec: @valid_spec}}
        ]
    end
  end

  defp requirement(message) do
    case Regex.run(~r{<requirement>(.*)</requirement>}s, message) do
      [_all, requirement] -> requirement
      nil -> message
    end
  end
end
