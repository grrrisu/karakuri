defmodule Karakuri.Executor.Tool.CallbackUrl do
  @moduledoc """
  Makes a callback key, different on every run, and the URL a service calls
  back on: `<callbacks base_url>/<key>` (`Karakuri.Executor.Apis`). A workflow
  hands the URL to the service and waits with `callback@1` on the key, so two
  runs never take each other's callback, and no definition holds our own host.
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Apis

  @impl true
  def definition do
    %{
      key: "callback_url@1",
      deterministic?: false,
      side_effects?: false,
      description:
        "Makes a new callback key on every run and the URL a service calls back on. Give the service the url, then wait with callback@1 on the key, so each run waits for its own callback.",
      input: [],
      output: %{
        key: [type: :string, doc: "The callback key, for callback@1."],
        url: [type: :string, doc: "The URL to give the service as its callback URL."]
      },
      example: %{name: "callback", tool: "callback_url@1", input: %{}}
    }
  end

  @impl true
  def execute(_input) do
    key = Ecto.UUID.generate()
    {:ok, %{key: key, url: Apis.callback_url(key)}}
  end
end
