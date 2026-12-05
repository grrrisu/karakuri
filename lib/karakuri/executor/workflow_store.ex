defmodule Karakuri.Executor.WorkflowStore do
  @moduledoc """
  The stored workflows, by name, in memory. Seeded with the examples on start.

  Storage only: no runs, no broadcasts. Its API is storage-neutral, so it can
  be backed by a database without changing callers. Every function takes the
  store as an optional first argument (`name: nil` starts one for a test).
  """
  use GenServer

  alias Karakuri.Executor.Workflow

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, :ok, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc "The names of all stored workflows."
  def list_names(server \\ __MODULE__), do: GenServer.call(server, :list_names)

  @doc "The workflow named `name`, or `nil`."
  def get(server \\ __MODULE__, name), do: GenServer.call(server, {:get, name})

  @doc "Stores `workflow`, replacing one with the same name. For seeds; see `add/2`."
  def put(server \\ __MODULE__, workflow), do: GenServer.call(server, {:put, workflow})

  @doc "Stores `workflow` unless a workflow with its name exists; never overwrites."
  def add(server \\ __MODULE__, workflow), do: GenServer.call(server, {:add, workflow})

  @doc "Drops every workflow and seeds the examples again."
  def reset(server \\ __MODULE__), do: GenServer.call(server, :reset)

  @impl true
  def init(:ok), do: {:ok, examples()}

  defp examples do
    Map.new(
      [
        Workflow.example_extract_number(),
        Workflow.example_oma_attenuation(),
        Workflow.example_oma_attenuation_composite(),
        Workflow.example_oma_attenuation_elixir()
      ],
      &{&1.name, &1}
    )
  end

  @impl true
  def handle_call(:list_names, _from, workflows), do: {:reply, Map.keys(workflows), workflows}

  def handle_call({:get, name}, _from, workflows),
    do: {:reply, Map.get(workflows, name), workflows}

  def handle_call({:put, workflow}, _from, workflows),
    do: {:reply, :ok, Map.put(workflows, workflow.name, workflow)}

  def handle_call({:add, workflow}, _from, workflows) do
    if Map.has_key?(workflows, workflow.name),
      do: {:reply, {:error, :already_exists}, workflows},
      else: {:reply, :ok, Map.put(workflows, workflow.name, workflow)}
  end

  def handle_call(:reset, _from, _workflows), do: {:reply, :ok, examples()}
end
