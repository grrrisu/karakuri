defmodule Karakuri.DesignerHelpers do
  @moduledoc """
  Test helpers for design sessions on a `Karakuri.Designer.Registry`.
  """

  alias Karakuri.Designer
  alias Karakuri.Designer.Registry
  alias Karakuri.Designer.Session

  @doc ~s(Lets a mock agent started with a "wait" requirement begin.)
  def release_agent(session_id, registry \\ Registry) do
    send(Registry.agent_task_pid(registry, session_id), :go)
    :ok
  end

  @doc """
  Puts `session` straight into the Registry's state, without an agent and
  without broadcasts. Registries started in tests take `sessions:` instead; this
  is for the application's Registry, which LiveViews use.
  """
  def seed_session(%Session{} = session, registry \\ Registry) do
    :sys.replace_state(registry, fn state -> put_in(state.sessions[session.id], session) end)
    session
  end

  @doc "A completed session whose workflow is compiled from `spec` and dry-run on `sample`."
  def completed_session(spec, sample, attrs \\ []) do
    {:ok, workflow, execution} = Designer.run(spec, sample)

    struct!(
      %Session{
        id: Ecto.UUID.generate(),
        requirement: "Find the number",
        sample: sample,
        status: :completed,
        workflow: workflow,
        execution: execution
      },
      attrs
    )
  end
end
