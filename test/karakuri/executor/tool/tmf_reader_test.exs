defmodule Karakuri.Executor.Tool.TmfReaderTest do
  use ExUnit.Case, async: true

  alias Karakuri.Api.WorkOrder
  alias Karakuri.Executor.Tool.TmfReader

  defp item(port, children \\ []) do
    characteristics = if port, do: [%{"name" => "Port", "value" => port}], else: []

    %{
      "work" => %{"workCharacteristic" => [%{"name" => "Slot", "value" => "0"} | characteristics]},
      "workOrderItem" => children
    }
  end

  test "reads the first port with a value from the FANO work order" do
    # the first card's SFP has a Port without a value
    assert {:ok, %{value: "1.1.1"}} =
             TmfReader.execute(%{work_order: WorkOrder.work_order("ipd-01"), property: "port"})
  end

  test "searches depth first, in order" do
    work_order = %{
      "workOrderItem" => [item(nil, [item(""), item(nil, [item("2.1.1")])]), item("3.1.1")]
    }

    assert {:ok, %{value: "2.1.1"}} =
             TmfReader.execute(%{work_order: work_order, property: "port"})
  end

  test "takes the work order as JSON too" do
    json = Jason.encode!(%{"workOrderItem" => [item("1.1.1")]})
    assert {:ok, %{value: "1.1.1"}} = TmfReader.execute(%{work_order: json, property: "port"})

    assert {:error, "work_order must be a JSON object"} =
             TmfReader.execute(%{work_order: "[]", property: "port"})
  end

  test "fails when no port has a value" do
    work_order = %{"id" => "WO-1", "workOrderItem" => [item(nil, [item("")])]}

    assert {:error, "no port in work order WO-1"} =
             TmfReader.execute(%{work_order: work_order, property: "port"})
  end

  test "refuses other properties and wrong input" do
    assert {:error, ~s/unsupported property "slot", supported: port/} =
             TmfReader.execute(%{work_order: %{}, property: "slot"})

    assert {:error, "property is required"} = TmfReader.execute(%{work_order: %{}})
    assert {:error, "work_order is required"} = TmfReader.execute(%{property: "port"})

    assert {:error, "work_order must be an object, got a list"} =
             TmfReader.execute(%{work_order: [%{}], property: "port"})
  end
end
