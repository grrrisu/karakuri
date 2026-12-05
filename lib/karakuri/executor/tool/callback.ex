defmodule Karakuri.Executor.Tool.Callback do
  @moduledoc """
  Waits for a request to `/callbacks/<key>` and returns its params (query
  and body merged). A callback that arrived before this step started is
  returned immediately.
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Callbacks

  @default_timeout 60_000
  @max_timeout 600_000

  @impl true
  def definition do
    %{
      key: "callback@1",
      deterministic?: false,
      side_effects?: true,
      description:
        "Waits for the callback on a key from callback_url@1 and returns its params. Give the service callback_url@1's url in an earlier step, then wait here on its key; a callback that arrives before this step starts is kept.",
      input: [
        key: [type: :string, required: true, doc: "Callback key, the last segment of the URL."],
        timeout: [
          type: :integer,
          required: false,
          doc: "Milliseconds to wait, default 60000, at most 600000."
        ]
      ],
      output: %{params: [type: :map, doc: "Query and body params of the callback request."]},
      example: %{
        name: "measurement_done",
        tool: "callback@1",
        input: %{key: ["ref", "callback", "key"], timeout: 60_000}
      }
    }
  end

  @impl true
  def execute(%{key: key} = input) when is_binary(key) and key != "" do
    timeout = Map.get(input, :timeout, @default_timeout)

    if is_integer(timeout) and timeout > 0 and timeout <= @max_timeout do
      case Callbacks.await(key, timeout) do
        {:ok, params} -> {:ok, %{params: params}}
        {:error, :timeout} -> {:error, "no callback for #{key} within #{timeout} ms"}
        {:error, :already_waiting} -> {:error, "another step is already waiting for #{key}"}
      end
    else
      {:error, "timeout must be between 1 and #{@max_timeout} ms"}
    end
  end

  def execute(_input), do: {:error, "key is required"}
end
