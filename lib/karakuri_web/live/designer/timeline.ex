defmodule KarakuriWeb.DesignerLive.Timeline do
  @moduledoc """
  Turns a design session's agent events and attempts into timeline entries.

  Every entry has a stable `id`, derived from the event or attempt it shows, so
  the same thing seen twice (once in the session read at mount, once as a live
  broadcast) is the same entry. The struct remembers which ids it has produced
  and never produces one again; that also keeps "Checking draft n…" counting
  each check once.

  Entries:

  - `%{id, type: :tool, label}` for `:tool_started` of the designer's tools
  - `%{id, type: :attempt, index, attempt}` for a recorded attempt, `index`
    counting from 1 at the oldest
  - `%{id, type: :text, text}` and `%{id, type: :reasoning, text}` for an
    `:llm_completed` with text or thinking
  - `%{id, type: :warning, text}` for `:request_failed` / `:request_cancelled`

  Every other event kind is ignored.
  """

  defstruct seen: MapSet.new(), checks: 0, attempts: 0

  @attempt_tools ["check_workflow", "submit_workflow"]
  @attempt_statuses ["passed", "invalid", "failed"]

  @doc """
  The entries for a session read from the Registry: its messages in order, each
  attempt right after the tool call that recorded it, and any attempt that can't
  be placed at the end.
  """
  def from_session(session) do
    attempts = session.attempts |> Enum.reverse() |> Enum.with_index(1)

    {timeline, entries, unplaced} =
      Enum.reduce(session.messages, {%__MODULE__{}, [], attempts}, fn event,
                                                                      {timeline, entries,
                                                                       attempts} ->
        {timeline, new} = event(timeline, event)

        {timeline, placed, attempts} =
          if records_attempt?(event),
            do: place(timeline, attempts),
            else: {timeline, [], attempts}

        {timeline, entries ++ new ++ placed, attempts}
      end)

    {timeline, rest} = add_attempts(timeline, unplaced)
    {timeline, entries ++ rest}
  end

  @doc "The entries for one live agent event: none if it is ignored or already shown."
  def event(timeline, event) do
    event
    |> entries_for()
    |> Enum.reduce({timeline, []}, fn entry, {timeline, entries} ->
      if MapSet.member?(timeline.seen, entry.id) do
        {timeline, entries}
      else
        {mark(timeline, entry), entries ++ [finish(timeline, entry)]}
      end
    end)
  end

  @doc "The entries for the attempts (newest first, as in the session) not shown yet."
  def attempts(timeline, attempts) do
    unseen =
      attempts
      |> Enum.reverse()
      |> Enum.with_index(1)
      |> Enum.drop(timeline.attempts)

    add_attempts(timeline, unseen)
  end

  defp place(timeline, [next | rest]) do
    {timeline, entries} = add_attempts(timeline, [next])
    {timeline, entries, rest}
  end

  defp place(timeline, []), do: {timeline, [], []}

  defp add_attempts(timeline, indexed_attempts) do
    Enum.reduce(indexed_attempts, {timeline, []}, fn {attempt, index}, {timeline, entries} ->
      entry = %{id: "attempt-#{index}", type: :attempt, index: index, attempt: attempt}

      if MapSet.member?(timeline.seen, entry.id) do
        {timeline, entries}
      else
        {%{mark(timeline, entry) | attempts: max(timeline.attempts, index)}, entries ++ [entry]}
      end
    end)
  end

  # Only the first check of a tool call bumps the counter.
  defp mark(timeline, %{type: :tool, tool: "check_workflow"} = entry),
    do: %{timeline | seen: MapSet.put(timeline.seen, entry.id), checks: timeline.checks + 1}

  defp mark(timeline, entry), do: %{timeline | seen: MapSet.put(timeline.seen, entry.id)}

  defp finish(timeline, %{type: :tool, tool: "check_workflow"} = entry),
    do: entry |> Map.put(:label, "Checking draft #{timeline.checks + 1}…") |> Map.delete(:tool)

  defp finish(_timeline, %{type: :tool} = entry), do: Map.delete(entry, :tool)
  defp finish(_timeline, entry), do: entry

  defp entries_for(%{kind: :tool_started} = event) do
    data = data(event)
    tool = Map.get(data, :tool_name) || Map.get(event, :tool_name)

    id =
      "tool-" <>
        key(Map.get(data, :tool_call_id) || Map.get(event, :tool_call_id) || Map.get(event, :id))

    case tool do
      "check_workflow" -> [%{id: id, type: :tool, tool: tool}]
      "submit_workflow" -> [%{id: id, type: :tool, tool: tool, label: "Submitting…"}]
      "report_impossible" -> [%{id: id, type: :tool, tool: tool, label: "Reporting impossible…"}]
      _other -> []
    end
  end

  defp entries_for(%{kind: :llm_completed} = event) do
    data = data(event)
    call_id = key(Map.get(data, :call_id) || Map.get(event, :llm_call_id) || Map.get(event, :id))

    reasoning =
      if present?(data[:thinking_content]),
        do: [%{id: "reasoning-" <> call_id, type: :reasoning, text: data.thinking_content}],
        else: []

    text =
      if present?(data[:text]),
        do: [%{id: "text-" <> call_id, type: :text, text: data.text}],
        else: []

    reasoning ++ text
  end

  defp entries_for(%{kind: kind} = event) when kind in [:request_failed, :request_cancelled] do
    data = data(event)
    reason = Map.get(data, :error) || Map.get(data, :reason) || kind

    [
      %{
        id: "warning-" <> key(Map.get(event, :id) || kind),
        type: :warning,
        text: describe(reason)
      }
    ]
  end

  defp entries_for(_event), do: []

  # A check, or a failed submit, records an attempt; its result shows which.
  defp records_attempt?(%{kind: :tool_completed} = event) do
    data = data(event)

    Map.get(data, :tool_name, Map.get(event, :tool_name)) in @attempt_tools and
      match?({:ok, %{status: status}, _effects} when status in @attempt_statuses, data[:result])
  end

  defp records_attempt?(_event), do: false

  defp data(event), do: Map.get(event, :data) || %{}

  defp present?(text), do: is_binary(text) and String.trim(text) != ""

  # Ids end up in DOM ids.
  defp key(value), do: value |> to_string() |> String.replace(~r/[^A-Za-z0-9_-]/, "-")

  defp describe(reason) when is_binary(reason), do: reason
  defp describe(%{message: message}) when is_binary(message), do: message
  defp describe(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp describe(reason), do: inspect(reason)
end
