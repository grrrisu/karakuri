defmodule Karakuri.Designer.PromptTest do
  # not async: one test changes app config
  use ExUnit.Case, async: false

  alias Karakuri.Designer.Agent
  alias Karakuri.Designer.Agent.RequestTransformer
  alias Karakuri.Designer.Prompt
  alias Karakuri.Toolbox

  test "the agent sees the composite attenuation tool, not the Elixir one" do
    keys = Enum.map(Prompt.catalog(), & &1.key)

    assert "attenuation_composite@1" in keys
    refute "attenuation_elixir@1" in keys
    assert "attenuation_elixir@1" in Toolbox.tool_keys()
  end

  describe "tools/0" do
    test "lists every tool the agent may use, and no hidden one" do
      tools = Prompt.tools()

      for entry <- Prompt.catalog(), do: assert(tools =~ "- #{entry.key}:")
      refute tools =~ "attenuation_elixir@1"
    end

    test "says which tools run for real" do
      [http] = Regex.run(~r/- http@1:.*?(?=\n- |\z)/s, Prompt.tools())
      assert http =~ "runs for real when you check"
    end

    test "tools hidden in config are left out" do
      Application.put_env(:karakuri, :designer_hidden_tools, ["attenuation_composite@1"])
      on_exit(fn -> Application.delete_env(:karakuri, :designer_hidden_tools) end)

      refute Prompt.tools() =~ "attenuation_composite@1"
      assert Prompt.tools() =~ "- http@1:"
    end
  end

  describe "apis/0" do
    test "names every configured api and gives paths, no hosts" do
      apis = Prompt.apis()

      for name <- Karakuri.Executor.Apis.names(), do: assert(apis =~ ~s(api: "#{name}"))
      assert apis =~ "POST path /optical_level_measurements"
      assert apis =~ "callback_url@1"
      assert apis =~ "iplan_work_order@1"

      refute apis =~ "localhost"
      refute apis =~ "http://"

      for %{base_url: base_url} <- Map.values(Application.fetch_env!(:karakuri, :apis)),
          do: refute(apis =~ base_url)
    end

    test "contains no credential value" do
      prompt = Agent.system_prompt()

      secrets =
        for %{auth: {_kind, secret}} <- Map.values(Application.fetch_env!(:karakuri, :apis)),
            part <- [secret | String.split(secret, ":")],
            do: part

      secrets = secrets ++ [Application.fetch_env!(:karakuri, :api_basic_auth)[:password]]

      for secret <- Enum.uniq(secrets), do: refute(prompt =~ secret, "leaks #{inspect(secret)}")
    end
  end

  test "the instructions say the input is one string, even for a JSON sample" do
    assert Agent.system_prompt() =~
             "If the sample is JSON, it arrives as one\nstring; read its fields with json@1."
  end

  test "the instructions show named outputs and ask for data, not a status" do
    prompt = Agent.system_prompt()

    assert prompt =~ ~s("<snake_case_name>": ["ref", "<step>", "<field>"])
    assert prompt =~ "not a status like \"completed\""
  end

  describe "RequestTransformer" do
    defp request(messages, provider_options \\ []) do
      %{messages: messages, llm_opts: [provider_options: provider_options], tools: [], model: nil}
    end

    test "replaces the system message with the generated prompt" do
      user = %{role: :user, content: "design"}
      request = request([%{role: :system, content: "placeholder"}, user])

      assert {:ok, %{messages: [system, ^user]}} =
               RequestTransformer.transform_request(request, nil, nil, %{})

      assert system == %{role: :system, content: Agent.system_prompt()}
      assert system.content =~ "attenuation_composite@1"
    end

    test "adds the system message when there is none" do
      assert {:ok, %{messages: [%{role: :system}, %{role: :user}]}} =
               RequestTransformer.transform_request(
                 request([%{role: :user, content: "x"}]),
                 nil,
                 nil,
                 %{}
               )
    end

    test "still drops previous_response_id" do
      request = request([], previous_response_id: "msg_1", thinking: %{})

      assert {:ok, %{llm_opts: [provider_options: [thinking: %{}]]}} =
               RequestTransformer.transform_request(request, nil, nil, %{})
    end

    test "keeps the prompt cache option" do
      [provider_options: provider_options] = Agent.strategy_opts()[:llm_opts]
      assert provider_options[:anthropic_prompt_cache] == true

      request = request([], [{:previous_response_id, "msg_1"} | provider_options])

      assert {:ok, %{llm_opts: [provider_options: [anthropic_prompt_cache: true]]}} =
               RequestTransformer.transform_request(request, nil, nil, %{})

      # without previous_response_id the request's llm_opts are left alone
      assert {:ok, overrides} =
               RequestTransformer.transform_request(request([], provider_options), nil, nil, %{})

      refute Map.has_key?(overrides, :llm_opts)
    end
  end
end
