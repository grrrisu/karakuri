defmodule Karakuri.Executor.Tool.IplanCompleteWorkOrder do
  @moduledoc """
  Sets an IPlan work order to `completed` through the IPlan Work Order API
  (TMF697), with the `http@1` tool on the API configured as `"iplan"`. IPlan
  only completes a work order that is `inProgress`.
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Tool
  alias Karakuri.Executor.Tool.Params

  @api "iplan"
  @path "/tmf-api/workOrderManagement/v5/workOrder"

  @impl true
  def execute(input) do
    with {:ok, id} <- Params.string(input, :id),
         {:ok, %{body: body}} <-
           Tool.Http.execute(%{
             api: @api,
             method: "PATCH",
             path: "#{@path}/#{URI.encode(id, &URI.char_unreserved?/1)}",
             body: %{"state" => "completed"}
           }) do
      case Jason.decode(body) do
        {:ok, %{"id" => id, "state" => state}} -> {:ok, %{id: id, state: state}}
        _ -> {:error, "expected a work order with id and state, got: #{body}"}
      end
    end
  end
end
