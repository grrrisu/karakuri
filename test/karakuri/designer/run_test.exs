defmodule Karakuri.Designer.RunTest do
  use ExUnit.Case, async: true

  alias Karakuri.Designer
  alias Karakuri.Executor.Callbacks
  alias Karakuri.Executor.Execution
  alias Karakuri.Executor.Workflow

  defp spec(overrides \\ %{}) do
    Map.merge(
      %{
        "name" => "find_number",
        "input" => "text",
        "steps" => [
          %{
            "name" => "number",
            "tool" => "regex@1",
            "input" => %{"text" => ["args", "text"], "pattern" => "\\d+"}
          }
        ],
        "output" => ["ref", "number", "match"]
      },
      overrides
    )
  end

  test "a valid spec runs on the sample" do
    assert {:ok, %Workflow{name: "find_number"}, %Execution{status: :completed, output: "42"}} =
             Designer.run(Jason.encode!(spec()), "The answer is 42")
  end

  test "an invalid spec returns the compiler errors" do
    spec = put_in(spec()["steps"], [%{hd(spec()["steps"]) | "tool" => "regexp@1"}])
    available = Enum.join(Karakuri.Toolbox.tool_keys(), ", ")

    assert Designer.run(spec, "The answer is 42") ==
             {:error,
              {:invalid, [~s|step "number": unknown tool "regexp@1" (available: #{available})|]}}
  end

  test "a spec that fails on the sample returns the failed execution" do
    assert {:error, {:dry_run_failed, %Execution{status: :failed} = execution}} =
             Designer.run(spec(), "No numbers here")

    assert [%{error: {:tool_result, "no match"}}] = execution.steps
  end

  test "the sample is bound to the arg name the spec declares" do
    spec =
      spec(%{"input" => "invoice_text"})
      |> put_in(["steps", Access.at(0), "input", "text"], ["args", "invoice_text"])

    assert {:ok, %Workflow{input: "invoice_text"}, %Execution{output: "42"}} =
             Designer.run(spec, "Total 42")
  end

  test "leaves no notifications in the caller's mailbox" do
    assert {:ok, _workflow, _execution} = Designer.run(spec(), "The answer is 42")
    assert {:error, {:dry_run_failed, _execution}} = Designer.run(spec(), "No numbers here")

    refute_received {:notify, _event, _workflow, _payload}
  end

  test "a dry run that dies leaves no callback waiter behind" do
    spec = %{
      "name" => "wait_for_callback",
      "input" => "text",
      "steps" => [
        %{"name" => "callback_key", "tool" => "uuid@1", "input" => %{}},
        %{
          "name" => "done",
          "tool" => "callback@1",
          "input" => %{"key" => ["ref", "callback_key", "uuid"], "timeout" => 60_000}
        }
      ],
      "output" => ["ref", "done", "params"]
    }

    task = Task.async(fn -> Designer.run(spec, "x") end)
    wait_until(fn -> waiting?(task.pid) end)

    # as when the agent's tool call times out and Jido kills it
    Task.shutdown(task, :brutal_kill)
    refute waiting?(task.pid)
  end

  defp waiting?(pid) do
    Callbacks
    |> :sys.get_state()
    |> Map.fetch!(:waiters)
    |> Enum.any?(fn {_key, %{from: {from, _tag}}} -> from == pid end)
  end

  defp wait_until(fun), do: unless(fun.(), do: wait_until(fun))
end
