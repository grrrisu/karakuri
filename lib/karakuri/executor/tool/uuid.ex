defmodule Karakuri.Executor.Tool.Uuid do
  @moduledoc """
  Makes a random UUID, different on every run. For callback keys, use
  `Tool.CallbackUrl`, which also builds the URL.
  """
  @behaviour Karakuri.Executor.Tool

  @impl true
  def definition do
    %{
      key: "uuid@1",
      deterministic?: false,
      side_effects?: false,
      description:
        "Makes a new random UUID on every run. For a callback, use callback_url@1 instead.",
      input: [],
      output: %{
        uuid: [
          type: :string,
          doc: "A random UUID, e.g. \"7c9e6679-7425-40de-944b-e07fc1f90ae7\"."
        ]
      },
      example: %{name: "request_id", tool: "uuid@1", input: %{}}
    }
  end

  @impl true
  def execute(_input), do: {:ok, %{uuid: Ecto.UUID.generate()}}
end
