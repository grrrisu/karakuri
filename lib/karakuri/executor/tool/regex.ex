defmodule Karakuri.Executor.Tool.Regex do
  @behaviour Karakuri.Executor.Tool

  def execute(%{pattern: pattern, text: text}) do
    case Regex.compile(pattern) do
      {:ok, regex} -> run(regex, text)
      {:error, {reason, position}} -> {:error, "invalid pattern: #{reason} at #{position}"}
    end
  end

  defp run(regex, text) do
    case Regex.run(regex, text) do
      nil -> {:error, "no match"}
      [_all, capture] -> {:ok, %{match: capture}}
      [match] -> {:ok, %{match: match}}
      _ -> {:error, "pattern has more than one capture group"}
    end
  end
end
