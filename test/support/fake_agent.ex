defmodule Karakuri.Designer.Agent.FakeAgent do
  @moduledoc """
  A designer agent that isn't mocked: `start_agent/1` starts a real process,
  so tests can check it gets stopped. It never calls a tool. With "wait" in the
  prompt, `await/2` blocks until the task is killed.
  """
  @behaviour Karakuri.Designer.Agent.Behaviour

  @impl true
  def start_agent(_id) do
    {:ok,
     spawn(fn ->
       receive do
       after
         :infinity -> :ok
       end
     end)}
  end

  @impl true
  def stop_agent(pid) do
    Process.exit(pid, :kill)
    :ok
  end

  @impl true
  def ask_stream(_pid, message, _opts) do
    {:ok, %{request: %{wait?: message =~ "wait"}, events: []}}
  end

  @impl true
  def await(%{wait?: true}, _opts) do
    receive do
    after
      :infinity -> {:ok, "never"}
    end
  end

  def await(_request, _opts), do: {:ok, "done"}

  @impl true
  def mocked?, do: false
end
