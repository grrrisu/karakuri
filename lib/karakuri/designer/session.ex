defmodule Karakuri.Designer.Session do
  # The only place the check budget is defined; the agent prompt reads it too.
  @check_budget 3

  defstruct [
    :id,
    # pid for the running Jido agent (the agent task itself lives in the Registry)
    :agent_pid,
    # from the form
    :requirement,
    # raw sample text, bound to the workflow's input on every check
    :sample,
    # compiled %Workflow{} from an accepted submit_workflow
    :workflow,
    # %Execution{} from that submit's dry run
    :execution,
    # :impossible / :failed explanation
    :reason,
    # from report_impossible
    :suggested_tools,
    # the name it was saved under (save_workflow)
    :saved_as,
    # :running | :completed | :impossible | :failed
    status: :running,
    checks_left: @check_budget,
    # newest first: %{spec: String.t(), result: map(), submitted?: boolean()},
    # where result is the Report map
    attempts: [],
    # events from the agent's stream
    messages: []
  ]

  def check_budget, do: @check_budget
end
