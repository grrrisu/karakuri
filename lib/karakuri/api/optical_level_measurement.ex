defmodule Karakuri.Api.OpticalLevelMeasurement do
  @moduledoc """
  Mock of the SAFE OMA Attenuation optical level measurement: parameter
  validation and fake results. The process side lives in
  `Karakuri.Api.OpticalLevelMeasurements`.

  Every measurement draws new levels, so measuring the same port before and
  after a change gives different values. About one in five site ends comes out
  with an rx level below range.
  """

  # 1000BASE-LX10 power budget in dBm
  @min_tx -9.0
  @max_tx -3.0
  @min_rx -19.0
  @max_rx -3.0

  @doc """
  Validates the `optical_level_measurement` request body. Mandatory are
  `callback_url`, `access_device`, and either `cc` or `access_interface`.
  """
  def validate(params) when is_map(params) do
    with {:ok, callback_url} <- required_string(params, "callback_url"),
         {:ok, device} <- required_string(params, "access_device"),
         {:ok, cc} <- cc(params["cc"]),
         {:ok, port} <- port(params["access_interface"], cc) do
      {:ok,
       %{
         callback_url: callback_url,
         access_device: device,
         access_interface: port,
         cc: cc,
         user_id: params["user_id"],
         card_name: params["card_name"],
         task: params["task"]
       }}
    end
  end

  def validate(_params), do: {:error, "optical_level_measurement is required"}

  defp required_string(params, key) do
    case params[key] do
      value when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:error, "#{key} is required"}
    end
  end

  defp cc(nil), do: {:ok, nil}
  defp cc(cc) when is_integer(cc) and cc > 0, do: {:ok, cc}

  defp cc(cc) when is_binary(cc) do
    case Integer.parse(cc) do
      {int, ""} when int > 0 -> {:ok, int}
      _ -> {:error, "cc is ill-formed"}
    end
  end

  defp cc(_cc), do: {:error, "cc is ill-formed"}

  defp port(port, _cc) when is_binary(port) and port != "", do: {:ok, port}
  defp port(_port, nil), do: {:error, "either cc or access_interface is required"}
  defp port(_port, cc), do: {:ok, "1/1/#{rem(cc, 48) + 1}"}

  @doc "A measurement that has just been requested."
  def new(id, request, now) do
    %{
      id: id,
      user_id: request.user_id,
      options: %{
        access_device: request.access_device,
        access_interface: request.access_interface,
        card_name: request.card_name
      },
      cross_check: false,
      created_at: now,
      updated_at: now,
      aasm_state: "running",
      error_message: nil,
      cc: request.cc,
      m1400: "M1400-#{rem(:erlang.phash2(request.access_device), 90_000) + 10_000}",
      site_name: site_name(request.access_device),
      task: request.task,
      callback_url: request.callback_url,
      optical_level_results: []
    }
  end

  @doc "Completes a running measurement with fake results for both site ends."
  def finish(measurement, now) do
    %{options: %{access_device: device, access_interface: port}} = measurement

    %{
      measurement
      | aasm_state: "finished",
        updated_at: now,
        optical_level_results: [
          result("A", device, port),
          result("B", remote_device(device), port)
        ]
    }
  end

  def running?(%{aasm_state: state}), do: state == "running"

  def same_port?(measurement, request) do
    measurement.options.access_device == request.access_device and
      measurement.options.access_interface == request.access_interface
  end

  defp result(site_end, device, port) do
    tx = level(-6.5, 2.0)
    rx = if :rand.uniform() < 0.2, do: level(-22.0, 2.0), else: level(-11.0, 4.0)

    tx_valid = tx >= @min_tx and tx <= @max_tx
    rx_valid = rx >= @min_rx and rx <= @max_rx

    %{
      site_end: site_end,
      device: device,
      port: port,
      sfp_type: "1000BASE-LX10",
      tx: [format(tx)],
      tx_range_valid: tx_valid,
      rx: [format(rx)],
      rx_range_valid: rx_valid,
      status_message: status_message(tx_valid, rx_valid),
      min_tx: @min_tx,
      max_tx: @max_tx,
      min_rx: @min_rx,
      max_rx: @max_rx
    }
  end

  # uniform in center ± spread
  defp level(center, spread) do
    Float.round(center + (:rand.uniform() * 2 - 1) * spread, 2)
  end

  defp format(level), do: :erlang.float_to_binary(level, decimals: 2)

  defp status_message(true, true), do: "OK"
  defp status_message(false, true), do: "Tx level out of range"
  defp status_message(true, false), do: "Rx level out of range"
  defp status_message(false, false), do: "Tx and Rx levels out of range"

  defp site_name(device), do: device |> String.split(~r/[-_.]/) |> hd() |> String.upcase()

  defp remote_device(device), do: "#{device}-remote"
end
