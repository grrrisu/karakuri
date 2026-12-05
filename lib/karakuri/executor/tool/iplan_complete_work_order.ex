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
  def definition do
    %{
      key: "iplan_complete_work_order@1",
      deterministic?: false,
      side_effects?: true,
      description:
        "Sets an IPlan work order to completed through the IPlan Work Order API (TMF697). Fails when the work order isn't inProgress.",
      input: [
        id: [
          type: :string,
          required: true,
          doc: "Id of the work order: iplan_work_order@1's id, e.g. \"WO-ipd-mus999-olt-fh-01\"."
        ]
      ],
      output: %{
        id: [type: :string, doc: "Id of the work order."],
        state: [type: :string, doc: "Its new state, \"completed\"."]
      },
      example: %{
        name: "complete",
        tool: "iplan_complete_work_order@1",
        input: %{id: ["ref", "work_order", "id"]}
      }
    }
  end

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
