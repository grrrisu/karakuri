defmodule Karakuri.Designer.Actions.SubmitWorkflow do
  use Jido.Action,
    name: "submit_workflow",
    description: """
    Submit your final workflow spec once a check passed and its output is the value
    the requirement asks for. The spec is checked once more on the sample input,
    without costing a check. If it passes, it is accepted and the session ends:
    stop working. If not, you get the errors back and may continue.
    """,
    schema: [
      spec: [type: :string, required: true, doc: "The final workflow spec as a JSON string."]
    ]

  alias Karakuri.Designer

  @impl true
  def run(%{spec: spec}, %{session_id: session_id} = context) do
    Designer.submit_workflow(session_id, spec, Map.get(context, :registry, Designer.Registry))
  end
end
