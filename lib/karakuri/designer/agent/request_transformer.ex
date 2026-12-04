defmodule Karakuri.Designer.Agent.RequestTransformer do
  @moduledoc """
  Prepares every LLM request of the designer agent:

    * puts `Karakuri.Designer.Agent.system_prompt/0` in place of the system
      message, so the prompt is built from the catalog and config at runtime
      (jido_ai has no per-request system prompt option, and `use Jido.AI.Agent`
      only takes a compile-time value)
    * applies `DropPreviousResponseId`
  """
  @behaviour Jido.AI.Reasoning.ReAct.RequestTransformer

  alias Karakuri.Designer.Agent
  alias Karakuri.Designer.Agent.DropPreviousResponseId

  @impl true
  def transform_request(request, state, config, runtime_context) do
    with {:ok, overrides} <-
           DropPreviousResponseId.transform_request(request, state, config, runtime_context) do
      {:ok, Map.put(overrides, :messages, with_system_prompt(request.messages))}
    end
  end

  @doc false
  def with_system_prompt(messages) do
    system = %{role: :system, content: Agent.system_prompt()}

    case messages do
      [%{role: :system} | rest] -> [system | rest]
      messages -> [system | messages]
    end
  end
end
