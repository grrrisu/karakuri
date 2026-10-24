defmodule Karakuri.Designer.Agent.DropPreviousResponseId do
  @moduledoc """
  Works around an incompatibility between jido_ai 2.4.0 and req_llm 1.28.0.

  req_llm's Anthropic provider puts the message id into the response metadata
  as `:response_id`. jido_ai's ReAct runner sends that back on every later turn
  as `provider_options: [previous_response_id: …]` (an OpenAI Responses API
  feature), and the Anthropic provider rejects the unknown option, so every
  request fails on its second LLM call. This removes the option before the
  request is built. Delete it once jido_ai only sets it for providers that
  support it.
  """
  @behaviour Jido.AI.Reasoning.ReAct.RequestTransformer

  @impl true
  def transform_request(request, _state, _config, _runtime_context) do
    provider_options = Keyword.get(request.llm_opts, :provider_options, [])

    if Keyword.has_key?(provider_options, :previous_response_id) do
      # llm_opts overrides are merged shallowly, so this replaces the whole list.
      {:ok,
       %{llm_opts: [provider_options: Keyword.delete(provider_options, :previous_response_id)]}}
    else
      {:ok, %{}}
    end
  end
end
