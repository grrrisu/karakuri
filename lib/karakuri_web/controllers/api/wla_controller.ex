defmodule KarakuriWeb.Api.WlaController do
  use KarakuriWeb, :controller

  alias Karakuri.Api.Wla

  def start(conn, %{"hostname" => hostname}) do
    case Wla.start(hostname, conn.body_params) do
      {:ok, started} ->
        json(conn, started)

      {:error, :bad_request, message} ->
        conn
        |> put_status(:bad_request)
        |> json(%{code: "400", reason: "Bad Request", message: message})

      {:error, :conflict, message} ->
        conn
        |> put_status(:conflict)
        |> json(%{code: "409", reason: "Conflict", message: message})
    end
  end
end
