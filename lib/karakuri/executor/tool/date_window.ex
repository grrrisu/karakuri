defmodule Karakuri.Executor.Tool.DateWindow do
  @moduledoc """
  Guard: passes when `from <= at <= to`, both limits included, and fails the
  step otherwise, so the run halts before the later steps.

  All three are ISO 8601 datetimes with an offset. `at` defaults to now (UTC).
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Tool.Params

  @impl true
  def definition do
    %{
      key: "date_window@1",
      deterministic?: false,
      side_effects?: false,
      description:
        "Guard: checks that at is within from and to, both included. Fails the run when at is outside the window, so later steps don't run.",
      input: [
        from: [
          type: :string,
          required: true,
          doc: "Start of the window, ISO 8601 with offset, e.g. \"2026-07-01T08:00:00.000Z\"."
        ],
        to: [type: :string, required: true, doc: "End of the window, ISO 8601 with offset."],
        at: [
          type: :string,
          required: false,
          doc: "The moment to check, ISO 8601 with offset. Default: now."
        ]
      ],
      output: %{
        ok: [type: :boolean, doc: "Always true: outside the window the step fails."],
        at: [type: :string, doc: "The moment checked, ISO 8601."]
      },
      example: %{
        name: "within_dates",
        tool: "date_window@1",
        input: %{
          from: ["ref", "work_order", "requested_start_date"],
          to: ["ref", "work_order", "requested_completion_date"]
        }
      }
    }
  end

  @impl true
  def execute(input) do
    with {:ok, from} <- datetime(input, :from),
         {:ok, to} <- datetime(input, :to),
         {:ok, at} <- at(input) do
      at_text = DateTime.to_iso8601(at)

      cond do
        DateTime.before?(at, from) -> {:error, "#{at_text} is before from #{input.from}"}
        DateTime.after?(at, to) -> {:error, "#{at_text} is after to #{input.to}"}
        true -> {:ok, %{ok: true, at: at_text}}
      end
    end
  end

  defp at(input) do
    if Map.get(input, :at) == nil,
      do: {:ok, DateTime.utc_now()},
      else: datetime(input, :at)
  end

  defp datetime(input, key) do
    with {:ok, value} <- Params.string(input, key) do
      case DateTime.from_iso8601(value) do
        {:ok, datetime, _offset} ->
          {:ok, datetime}

        {:error, _reason} ->
          {:error, "#{key} is not an ISO 8601 datetime with offset: #{value}"}
      end
    end
  end
end
