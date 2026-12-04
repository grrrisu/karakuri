defmodule Karakuri.Executor.Tool.Uuid do
  @moduledoc """
  Makes a random UUID, different on every run. Meant for callback keys: a
  workflow builds its callback URL from it and waits on the same key, so two
  runs never take each other's callback.
  """
  @behaviour Karakuri.Executor.Tool

  @impl true
  def execute(_input), do: {:ok, %{uuid: Ecto.UUID.generate()}}
end
