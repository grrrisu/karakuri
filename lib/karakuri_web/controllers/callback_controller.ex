defmodule KarakuriWeb.CallbackController do
  use KarakuriWeb, :controller

  alias Karakuri.Executor.Callbacks

  def create(conn, %{"key" => key}) do
    :ok = Callbacks.deliver(key, Map.merge(conn.query_params, conn.body_params))
    send_resp(conn, :no_content, "")
  end
end
