defmodule Karakuri.Api.WorkOrderTest do
  use ExUnit.Case, async: true

  alias Karakuri.Api.WorkOrder

  defp filter(hostname) do
    ~s/exists($.workOrderItem[*].work.workCharacteristic ? (@.name == "Hostname" && @.value == "#{hostname}"))/
  end

  test "every hostname has the same work order on every call" do
    assert {:ok, [work_order]} = WorkOrder.list(%{"filter" => filter("zhh-ag-01")})
    assert {:ok, [^work_order]} = WorkOrder.list(%{"filter" => filter("zhh-ag-01")})
  end

  test "the work order is in progress and carries the hostname" do
    assert {:ok, [work_order]} = WorkOrder.list(%{"filter" => filter("zhh-ag-01")})

    assert %{
             "@type" => "WorkOrder",
             "id" => "WO-zhh-ag-01",
             "href" => "/tmf-api/workOrderManagement/v5/workOrder/WO-zhh-ag-01",
             "category" => "CREATE_FANO",
             "state" => "inProgress",
             "workOrderItem" => [%{"work" => device}, %{"work" => %{"name" => "Add Card"}}]
           } = work_order

    assert %{"name" => "Add Device", "workCharacteristic" => characteristics} = device
    assert %{"value" => "zhh-ag-01"} = Enum.find(characteristics, &(&1["name"] == "Hostname"))
  end

  test "the state clauses filter by state" do
    params = fn clause -> %{"filter" => filter("zhh-ag-01") <> clause} end

    assert {:ok, [_]} = WorkOrder.list(params.(~s/ && $.state != "cancelled"/))
    assert {:ok, [_]} = WorkOrder.list(params.(~s/ && $.state == "inProgress"/))
    assert {:ok, []} = WorkOrder.list(params.(~s/ && $.state == "cancelled"/))
  end

  test "only the category asked for" do
    params = %{"filter" => filter("zhh-ag-01")}

    assert {:ok, [_]} = WorkOrder.list(Map.put(params, "category", "CREATE_FANO"))
    assert {:ok, []} = WorkOrder.list(Map.put(params, "category", "DELETE_FANO"))
  end

  test "refuses other filters" do
    assert {:error, "filter is required"} = WorkOrder.list(%{})

    assert {:error, "unsupported filter" <> _} =
             WorkOrder.list(%{"filter" => ~s/$.state != "cancelled"/})

    assert {:error, "unsupported filter" <> _} =
             WorkOrder.list(%{"filter" => filter("zhh-ag-01") <> ~s/ || $.state == "held"/})
  end
end
