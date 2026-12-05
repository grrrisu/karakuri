defmodule Karakuri.Api.WorkOrderTest do
  use ExUnit.Case, async: true

  alias Karakuri.Api.WorkOrder

  defp filter(hostname) do
    ~s/exists($.workOrderItem[*].work.workCharacteristic ? (@.name == "Hostname" && @.value == "#{hostname}"))/
  end

  @now ~U[2026-12-05 10:00:00.123456Z]

  test "a hostname has the same work order at the same moment" do
    assert {:ok, [work_order]} = WorkOrder.list(%{"filter" => filter("zhh-ag-01")}, @now)
    assert {:ok, [^work_order]} = WorkOrder.list(%{"filter" => filter("zhh-ag-01")}, @now)
  end

  test "the requested dates are an hour ago and in 4 hours" do
    work_order = WorkOrder.work_order("zhh-ag-01", @now)

    assert work_order["requestedStartDate"] == "2026-12-05T09:00:00.123Z"
    assert work_order["requestedCompletionDate"] == "2026-12-05T14:00:00.123Z"
    assert work_order["orderDate"] == "2026-07-01T06:00:00.000Z"
  end

  test "-early- hostnames start tomorrow, -late- ones were due yesterday" do
    early = WorkOrder.work_order("ipd-early-olt-01", @now)
    assert early["requestedStartDate"] == "2026-12-06T10:00:00.123Z"
    assert early["requestedCompletionDate"] == "2026-12-06T15:00:00.123Z"

    late = WorkOrder.work_order("ipd-late-olt-01", @now)
    assert late["requestedStartDate"] == "2026-12-04T05:00:00.123Z"
    assert late["requestedCompletionDate"] == "2026-12-04T10:00:00.123Z"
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

  describe "-done- hostnames" do
    test "have a completed work order, so none is inProgress" do
      assert %{"state" => "completed"} = WorkOrder.work_order("ipd-done-01", @now)

      params = %{"filter" => filter("ipd-done-01") <> ~s/ && $.state == "inProgress"/}
      assert {:ok, []} = WorkOrder.list(params)
    end
  end

  describe "complete/3" do
    test "answers with the completed work order and stores nothing" do
      assert {:ok, work_order} =
               WorkOrder.complete("WO-zhh-ag-01", %{"state" => "completed"}, @now)

      assert %{work_order | "state" => "inProgress"} == WorkOrder.work_order("zhh-ag-01", @now)
      assert work_order["state"] == "completed"

      params = %{"filter" => filter("zhh-ag-01") <> ~s/ && $.state == "inProgress"/}
      assert {:ok, [_]} = WorkOrder.list(params)
    end

    test "an id not of the form WO-<hostname> is not found" do
      for id <- ["zhh-ag-01", "WO-", "WO-a b"] do
        assert {:error, :not_found, "work order " <> _} =
                 WorkOrder.complete(id, %{"state" => "completed"})
      end
    end

    test "only completed is supported" do
      for body <- [%{}, %{"state" => "cancelled"}, %{"state" => nil}] do
        assert {:error, :bad_request, "only state completed is supported"} =
                 WorkOrder.complete("WO-zhh-ag-01", body)
      end
    end

    test "a completed work order conflicts" do
      assert {:error, :conflict, "work order is completed, expected inProgress"} =
               WorkOrder.complete("WO-ipd-done-01", %{"state" => "completed"})
    end
  end
end
