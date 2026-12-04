defmodule Karakuri.Executor.Tool.RegexTest do
  use ExUnit.Case
  alias Karakuri.Executor.Tool.Regex

  test "regex tool matches a pattern in text" do
    input = %{text: "The answer is 42", pattern: "\\d+"}
    assert Regex.execute(input) == {:ok, %{match: "42"}}
  end

  test "regex tool returns capture" do
    input = %{text: "The answer is 42", pattern: "The answer is (\\d+)"}
    assert Regex.execute(input) == {:ok, %{match: "42"}}
  end

  test "regex tool returns no match when pattern is not found" do
    input = %{text: "No numbers here", pattern: "\\d+"}
    assert Regex.execute(input) == {:error, "no match"}
  end

  test "regex tool returns error with multiple captures" do
    input = %{text: "The answer is 42", pattern: "The (.+) is (\\d+)"}
    assert {:error, _} = Regex.execute(input)
  end

  test "regex tool returns error for an invalid pattern" do
    input = %{text: "The answer is 42", pattern: "(\\d+"}
    assert {:error, "invalid pattern" <> _} = Regex.execute(input)
  end

  test "regex tool matches unicode text" do
    assert Regex.execute(%{text: "Größe: 12", pattern: "Größe: (\\d+)"}) == {:ok, %{match: "12"}}
    assert Regex.execute(%{text: "äb", pattern: "^.{2}"}) == {:ok, %{match: "äb"}}
  end

  describe "optional groups" do
    test "a group that participated is the match" do
      assert Regex.execute(%{text: "ab", pattern: "(a)?b"}) == {:ok, %{match: "a"}}
    end

    test "an empty group that participated is an empty match" do
      assert Regex.execute(%{text: "b", pattern: "(a?)b"}) == {:ok, %{match: ""}}
    end

    test "a group that didn't participate is an error" do
      assert Regex.execute(%{text: "b", pattern: "(a)?b"}) ==
               {:error, "capture group did not match"}
    end

    test "groups are counted from the pattern, not the match" do
      assert Regex.execute(%{text: "a", pattern: "(a)(b)?"}) ==
               {:error, "pattern has more than one capture group"}
    end

    test "non-capturing groups don't count" do
      assert Regex.execute(%{text: "The answer is 42", pattern: "(?:answer|question) is (\\d+)"}) ==
               {:ok, %{match: "42"}}
    end
  end
end
