defmodule Karakuri.Api.OpticalLevelMeasurementTest do
  use ExUnit.Case, async: true

  alias Karakuri.Api.OpticalLevelMeasurement

  defp measure(device, port) do
    {:ok, request} =
      OpticalLevelMeasurement.validate(%{
        "access_device" => device,
        "access_interface" => port,
        "callback_url" => "http://caller.test/callback"
      })

    now = DateTime.utc_now(:second)
    OpticalLevelMeasurement.new(1, request, now) |> OpticalLevelMeasurement.finish(now)
  end

  test "measuring the same port again gives different levels" do
    levels = fn measurement -> Enum.map(measurement.optical_level_results, &{&1.tx, &1.rx}) end

    refute levels.(measure("zhh-ag-01", "1/1/3")) == levels.(measure("zhh-ag-01", "1/1/3"))
  end

  test "range flags and status follow the levels" do
    results =
      for _ <- 1..50, result <- measure("zhh-ag-01", "1/1/3").optical_level_results do
        result
      end

    for result <- results do
      [rx] = result.rx
      rx = String.to_float(rx)
      assert result.rx_range_valid == (rx >= result.min_rx and rx <= result.max_rx)
      assert result.status_message == "OK" == (result.tx_range_valid and result.rx_range_valid)
    end

    assert Enum.any?(results, & &1.rx_range_valid)
    refute Enum.all?(results, & &1.rx_range_valid)
  end
end
