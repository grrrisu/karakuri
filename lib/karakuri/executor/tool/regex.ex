defmodule Karakuri.Executor.Tool.Regex do
  @behaviour Karakuri.Executor.Tool

  def execute(%{pattern: pattern, text: text}) do
    with {:ok, regex} <- compile(pattern),
         {:ok, groups} <- count_groups(pattern) do
      match(regex, groups, text)
    end
  end

  defp compile(pattern) do
    case Regex.compile(pattern, "u") do
      {:ok, regex} -> {:ok, regex}
      {:error, {reason, position}} -> {:error, "invalid pattern: #{reason} at #{position}"}
    end
  end

  # `Regex.run/3` drops trailing groups that didn't participate, so the match
  # can't tell how many groups the pattern has. The probe can: its first branch
  # always fails, so the empty group after it always participates and is the
  # last capture. `\E` closes an unterminated `\Q` in the pattern.
  defp count_groups(pattern) do
    with {:ok, probe} <- compile("(?:" <> pattern <> "\\E)(*F)|()") do
      {:ok, length(Regex.run(probe, "")) - 2}
    end
  end

  defp match(_regex, groups, _text) when groups > 1,
    do: {:error, "pattern has more than one capture group"}

  defp match(regex, groups, text) do
    case {groups, Regex.run(regex, text, return: :index)} do
      {_groups, nil} ->
        {:error, "no match"}

      {0, [whole]} ->
        {:ok, %{match: slice(text, whole)}}

      {1, [_whole, {start, _length} = group]} when start >= 0 ->
        {:ok, %{match: slice(text, group)}}

      {1, _not_participating} ->
        {:error, "capture group did not match"}
    end
  end

  defp slice(text, {start, length}), do: binary_part(text, start, length)
end
