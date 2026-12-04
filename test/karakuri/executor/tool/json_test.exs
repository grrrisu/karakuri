defmodule Karakuri.Executor.Tool.JsonTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Tool.Json

  @json ~s({"m": {"id": 7, "state": "finished", "results": [{"rx": ["-11.9"]}, {"rx": ["-21.3"]}]}})

  test "reads one value" do
    assert Json.execute(%{json: @json, paths: "m.id"}) == {:ok, %{value: 7, values: [7]}}
  end

  test "reads several values, in order" do
    assert {:ok, %{value: "finished", values: ["finished", 7]}} =
             Json.execute(%{json: @json, paths: "m.state, m.id"})
  end

  test "indexes arrays and maps over them with *" do
    assert {:ok, %{values: [["-11.9"], ["-11.9", "-21.3"]]}} =
             Json.execute(%{json: @json, paths: "m.results.0.rx, m.results.*.rx.0"})
  end

  test "accepts decoded JSON, e.g. a callback's params" do
    assert {:ok, %{value: 1}} = Json.execute(%{json: %{"id" => 1}, paths: "id"})
  end

  test "returns objects and arrays as values" do
    assert {:ok, %{value: %{"rx" => ["-11.9"]}}} =
             Json.execute(%{json: @json, paths: "m.results.0"})
  end

  test "a missing path is an error" do
    assert {:error, "path not found: m.nope"} =
             Json.execute(%{json: @json, paths: "m.id, m.nope"})

    assert {:error, "path not found: m.results.5"} =
             Json.execute(%{json: @json, paths: "m.results.5"})

    assert {:error, "path not found: m.id.x"} = Json.execute(%{json: @json, paths: "m.id.x"})
  end

  test "invalid input is an error" do
    assert {:error, "invalid JSON" <> _} = Json.execute(%{json: "{nope", paths: "a"})
    assert {:error, "paths is empty"} = Json.execute(%{json: @json, paths: " , "})
    assert {:error, _} = Json.execute(%{json: 42, paths: "a"})
  end
end
