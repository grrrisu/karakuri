defmodule Karakuri.Executor.Tool.Uuid do
  @moduledoc """
  Makes a random UUID, different on every run. For callback keys, use
  `Tool.CallbackUrl`, which also builds the URL.
  """
  @behaviour Karakuri.Executor.Tool

  @impl true
  def execute(_input), do: {:ok, %{uuid: Ecto.UUID.generate()}}
end
