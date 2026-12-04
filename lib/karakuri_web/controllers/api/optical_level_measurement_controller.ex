defmodule KarakuriWeb.Api.OpticalLevelMeasurementController do
  use KarakuriWeb, :controller

  alias Karakuri.Api.OpticalLevelMeasurements

  def create(conn, params) do
    case OpticalLevelMeasurements.create(params["optical_level_measurement"]) do
      {:ok, id} ->
        json(conn, %{optical_level_measurement_id: id})

      {:error, message} ->
        conn |> put_status(:bad_request) |> json(%{error_message: message})
    end
  end

  def show(conn, %{"id" => id}) do
    with {id, ""} <- Integer.parse(id),
         {:ok, measurement} <- OpticalLevelMeasurements.get(id) do
      json(conn, %{optical_level_measurement: measurement})
    else
      _ ->
        conn
        |> put_status(:not_found)
        |> json(%{error_message: "optical level measurement #{id} not found"})
    end
  end
end
