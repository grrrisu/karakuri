defmodule Karakuri.Executor.Tool.DateWindow do
  @moduledoc """
  Guard: passes when `from <= at <= to`, both limits included, and fails the
  step otherwise, so the run halts before the later steps.

  All three are ISO 8601 datetimes with an offset. `at` defaults to now (UTC).
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Tool.Params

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
