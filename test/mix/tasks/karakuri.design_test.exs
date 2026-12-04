defmodule Mix.Tasks.Karakuri.DesignTest do
  # Uses the application's global Designer.Registry.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  test "runs a session with the mock agent and prints the report" do
    output =
      capture_io(fn ->
        Mix.Tasks.Karakuri.Design.run([
          "Find the number",
          "--sample",
          "The answer is 42",
          "--mock"
        ])
      end)

    assert output =~ "status:  completed"
    assert output =~ "checks:  2 of 3 used"
    assert output =~ ~s|output:  "42"|
  end
end
