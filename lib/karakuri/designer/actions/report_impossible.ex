defmodule Karakuri.Designer.Actions.ReportImpossible do
  use Jido.Action,
    name: "report_impossible",
    description: """
    Report that the available step tools cannot do what the requirement asks.
    Call it instead of checking when no combination of the step tools can produce
    the value. The session ends afterwards: stop working.
    """,
    schema: [
      reason: [type: :string, required: true, doc: "What is missing, in one or two sentences."],
      suggested_tools: [
        type: {:list, :string},
        default: [],
        doc: "Step tools that would be needed, e.g. \"pdf2text\"."
      ]
    ]

  alias Karakuri.Designer

  @impl true
  def run(%{reason: reason} = params, %{session_id: session_id} = context) do
    Designer.report_impossible(
      session_id,
      reason,
      Map.get(params, :suggested_tools, []),
      Map.get(context, :registry, Designer.Registry)
    )
  end
end
