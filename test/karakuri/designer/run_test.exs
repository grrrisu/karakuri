defmodule Karakuri.Designer.RunTest do
  use ExUnit.Case, async: true

  alias Karakuri.Designer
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
end
