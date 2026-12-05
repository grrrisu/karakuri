defmodule Karakuri.Executor.Tool.DateWindowTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Tool.DateWindow

  @from "2026-07-01T08:00:00.000Z"
  @to "2026-07-01T12:00:00.000Z"

  defp check(at), do: DateWindow.execute(%{from: @from, to: @to, at: at})

  test "passes inside the window" do
    assert {:ok, %{ok: true, at: "2026-07-01T10:00:00Z"}} = check("2026-07-01T10:00:00Z")
  end

  test "passes on both limits" do
    assert {:ok, %{ok: true}} = check(@from)
    assert {:ok, %{ok: true}} = check(@to)
  end

  test "fails before and after the window" do
    assert {:error, "2026-07-01T07:59:59Z is before from #{@from}"} ==
             check("2026-07-01T07:59:59Z")

    assert {:error, "2026-07-01T12:00:01Z is after to #{@to}"} == check("2026-07-01T12:00:01Z")
  end

  test "compares moments, whatever the offset" do
    # 09:30 in UTC+2 is 07:30 UTC, before the window
    assert {:error, "2026-07-01T07:30:00Z is before from" <> _} =
             check("2026-07-01T09:30:00+02:00")

    assert {:ok, %{at: "2026-07-01T11:30:00Z"}} = check("2026-07-01T13:30:00+02:00")
  end

  test "checks now when no at is given" do
    from = DateTime.utc_now() |> DateTime.add(-60) |> DateTime.to_iso8601()
    to = DateTime.utc_now() |> DateTime.add(60) |> DateTime.to_iso8601()

    assert {:ok, %{ok: true, at: at}} = DateWindow.execute(%{from: from, to: to})
    assert {:ok, _at, 0} = DateTime.from_iso8601(at)

    past = DateTime.utc_now() |> DateTime.add(-60) |> DateTime.to_iso8601()
    assert {:error, _after} = DateWindow.execute(%{from: from, to: past})
  end

  test "refuses values that aren't ISO 8601 datetimes with offset" do
    assert {:error, "at is not an ISO 8601 datetime with offset: 2026-07-01T10:00:00"} =
             check("2026-07-01T10:00:00")

    assert {:error, "from is not an ISO 8601 datetime with offset: tomorrow"} =
             DateWindow.execute(%{from: "tomorrow", to: @to})

    assert {:error, "to is required"} = DateWindow.execute(%{from: @from})

    assert {:error, "from must be a string, got an integer"} =
             DateWindow.execute(%{from: 1, to: @to})
  end
end
