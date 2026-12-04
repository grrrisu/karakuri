defmodule Karakuri.Api.OpticalLevelMeasurements do
  @moduledoc """
  In-memory store for mock optical level measurements.

  `create/1` answers with an id straight away. After `:callback_delay` ms the
  measurement finishes and the `callback_url` receives a POST with the id; the
  caller then fetches the details with `get/1`.

  Config (`config :karakuri, #{inspect(__MODULE__)}`):

    * `:callback_delay` — ms until a measurement finishes, default 3000
    * `:req_options` — merged into the callback request (tests plug `Req.Test` here)
  """
  use GenServer

  require Logger

  alias Karakuri.Api.OpticalLevelMeasurement

  def start_link(opts) do
    GenServer.start_link(__MODULE__, :ok, name: opts[:name] || __MODULE__)
  end

  @doc "Validates the request and starts a measurement. Returns its id."
  def create(params) do
    with {:ok, request} <- OpticalLevelMeasurement.validate(params) do
      GenServer.call(__MODULE__, {:create, request})
    end
  end

  def get(id) do
    GenServer.call(__MODULE__, {:get, id})
  end

  @impl true
  def init(:ok) do
    {:ok, %{next_id: 1, measurements: %{}}}
  end

  @impl true
  def handle_call({:create, request}, _from, state) do
    if Enum.any?(Map.values(state.measurements), fn measurement ->
         OpticalLevelMeasurement.running?(measurement) and
           OpticalLevelMeasurement.same_port?(measurement, request)
       end) do
      {:reply,
       {:error,
        "a measurement is already running for #{request.access_device} #{request.access_interface}"},
       state}
    else
      id = state.next_id
      measurement = OpticalLevelMeasurement.new(id, request, now())
      Process.send_after(self(), {:finish, id}, config(:callback_delay, 3000))

      {:reply, {:ok, id},
       %{state | next_id: id + 1, measurements: Map.put(state.measurements, id, measurement)}}
    end
  end

  def handle_call({:get, id}, _from, state) do
    case Map.fetch(state.measurements, id) do
      {:ok, measurement} -> {:reply, {:ok, measurement}, state}
      :error -> {:reply, {:error, :not_found}, state}
    end
  end

  @impl true
  def handle_info({:finish, id}, state) do
    measurement = OpticalLevelMeasurement.finish(state.measurements[id], now())

    # The callback may hit this app and call get/1, so it must not run in here.
    Task.Supervisor.start_child(Karakuri.Api.TaskSupervisor, fn -> callback(measurement) end)

    {:noreply, %{state | measurements: Map.put(state.measurements, id, measurement)}}
  end

  defp callback(measurement) do
    options =
      Keyword.merge(
        [
          url: measurement.callback_url,
          json: %{optical_level_measurement_id: measurement.id},
          retry: false
        ],
        config(:req_options, [])
      )

    case Req.post(options) do
      {:ok, %Req.Response{status: status}} when status in 200..299 ->
        :ok

      {:ok, %Req.Response{status: status}} ->
        Logger.warning("optical level measurement #{measurement.id}: callback got #{status}")

      {:error, exception} ->
        Logger.warning(
          "optical level measurement #{measurement.id}: callback failed: #{Exception.message(exception)}"
        )
    end
  end

  defp config(key, default) do
    :karakuri |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
  end

  defp now, do: DateTime.utc_now(:second)
end
