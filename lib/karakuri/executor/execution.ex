defmodule Karakuri.Executor.Execution do
  defstruct workflow: nil, status: :pending, steps: [], output: nil

  @type t :: %__MODULE__{}

  @doc """
  The reason of an `{:input_error, reason}` as text, with the ref as written in
  a spec, e.g. `["ref", "quote", "match"]: no earlier step "quote" ran`. Read by
  the designer agent and shown in the UI.
  """
  def describe_input_error(%{ref: ref, problem: problem}),
    do: "#{spec_ref(ref)}: #{input_problem(ref, problem)}"

  defp spec_ref({:args, name}), do: ~s(["args", "#{name}"])
  defp spec_ref({:ref, step, field}), do: ~s(["ref", "#{step}", "#{field}"])
  defp spec_ref(ref), do: inspect(ref)

  defp input_problem({:args, name}, :missing_arg), do: ~s(the workflow has no input "#{name}")
  defp input_problem({:ref, step, _field}, :unknown_step), do: ~s(no earlier step "#{step}" ran)

  defp input_problem({:ref, step, field}, :missing_field),
    do: ~s(step "#{step}" has no output "#{field}")

  defp input_problem(_ref, problem), do: inspect(problem)

  defmodule Step do
    @type state :: :pending | :in_progress | :completed | :failed

    @type t :: %__MODULE__{
            name: String.t() | nil,
            status: state(),
            input: map(),
            output: map(),
            error: any(),
            started_at: any() | nil,
            finished_at: any() | nil
          }

    defstruct name: nil,
              status: :pending,
              input: %{},
              output: %{},
              error: nil,
              started_at: nil,
              finished_at: nil
  end
end
