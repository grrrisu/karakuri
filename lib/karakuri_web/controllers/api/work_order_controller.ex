defmodule KarakuriWeb.Api.WorkOrderController do
  use KarakuriWeb, :controller

  alias Karakuri.Api.WorkOrder

  def index(conn, params) do
    case WorkOrder.list(params) do
      {:ok, work_orders} ->
        count = work_orders |> length() |> Integer.to_string()

        conn
        |> put_resp_header("x-total-count", count)
        |> put_resp_header("x-result-count", count)
        |> json(work_orders)

      {:error, message} ->
        conn
        |> put_status(:bad_request)
        |> json(%{code: "400", reason: "Bad Request", message: message, "@type": "Error"})
    end
  end

  def update(conn, %{"id" => id}) do
    case WorkOrder.complete(id, conn.body_params) do
      {:ok, work_order} ->
        json(conn, work_order)

      {:error, status, message} ->
        code = Plug.Conn.Status.code(status)

        conn
        |> put_status(status)
        |> json(%{
          code: Integer.to_string(code),
          reason: Plug.Conn.Status.reason_phrase(code),
          message: message,
          "@type": "Error"
        })
    end
  end
end
