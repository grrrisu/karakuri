defmodule Karakuri.Api.WlaTest do
  use ExUnit.Case, async: true

  alias Karakuri.Api.Wla

  @now ~U[2026-12-05 10:00:00.123456Z]
  @body %{
    "sourceSystem" => "access-pfm",
    "resourceItems" => [%{"resourceSerialNumber" => "ESN-POC-0001"}]
  }

  test "starts the ZTD predeployment of a hostname" do
    assert {:ok, started} = Wla.start("ipd-mus999-olt-fh-01", @body, @now)

    assert started == %{
             "hostname" => "ipd-mus999-olt-fh-01",
             "status" => "started",
             "sourceSystem" => "access-pfm",
             "resourceSerialNumbers" => ["ESN-POC-0001"],
             "startedAt" => "2026-12-05T10:00:00.123Z"
           }
  end

  test "is stateless: the same hostname can be started again" do
    assert {:ok, started} = Wla.start("ipd-01", @body, @now)
    assert {:ok, ^started} = Wla.start("ipd-01", @body, @now)
  end

  test "refuses an invalid body" do
    for body <- [
          Map.delete(@body, "sourceSystem"),
          %{@body | "sourceSystem" => ""},
          %{@body | "sourceSystem" => 1}
        ] do
      assert {:error, :bad_request, "sourceSystem must be a non-empty string"} =
               Wla.start("ipd-01", body)
    end

    for items <- [nil, [], %{"resourceSerialNumber" => "ESN"}] do
      assert {:error, :bad_request, "resourceItems must be a non-empty list"} =
               Wla.start("ipd-01", %{@body | "resourceItems" => items})
    end

    for item <- [%{}, %{"resourceSerialNumber" => ""}, %{"resourceSerialNumber" => 1}, "ESN"] do
      assert {:error, :bad_request, "every resourceItem needs a non-empty resourceSerialNumber"} =
               Wla.start("ipd-01", %{@body | "resourceItems" => [item]})
    end
  end

  test "refuses an invalid hostname" do
    assert {:error, :bad_request, "invalid hostname" <> _} = Wla.start("ipd 01", @body)
  end

  test "a -ztdfail- hostname conflicts" do
    assert {:error, :conflict, "ZTD predeployment already running for ipd-ztdfail-01"} =
             Wla.start("ipd-ztdfail-01", @body)
  end
end
