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
