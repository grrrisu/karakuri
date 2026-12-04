defmodule Karakuri.Executor.Tool.CallbackTest do
  use KarakuriWeb.ConnCase, async: true

  alias Karakuri.Executor.Callbacks
  alias Karakuri.Executor.Tool.Callback

  defp key, do: "test-#{System.unique_integer([:positive])}"

  test "returns a callback that arrives while waiting", %{conn: conn} do
    key = key()
    task = Task.async(fn -> Callback.execute(%{key: key, timeout: 5_000}) end)
    wait_until_waiting(key)

    conn = post(conn, ~p"/callbacks/#{key}?source=oma", %{"optical_level_measurement_id" => 1})
    assert response(conn, 204)

    assert {:ok, %{params: %{"optical_level_measurement_id" => 1, "source" => "oma"}}} =
             Task.await(task)
  end

  test "returns a callback that arrived before the step started" do
    key = key()
    :ok = Callbacks.deliver(key, %{"n" => 1})
    :ok = Callbacks.deliver(key, %{"n" => 2})

    assert {:ok, %{params: %{"n" => 1}}} = Callback.execute(%{key: key})
    assert {:ok, %{params: %{"n" => 2}}} = Callback.execute(%{key: key})
  end

  test "times out" do
    assert {:error, "no callback for " <> _} = Callback.execute(%{key: key(), timeout: 10})
  end

  test "only one step waits per key" do
    key = key()
    task = Task.async(fn -> Callback.execute(%{key: key, timeout: 5_000}) end)
    wait_until_waiting(key)

    assert {:error, "another step is already waiting" <> _} = Callback.execute(%{key: key})

    :ok = Callbacks.deliver(key, %{})
    assert {:ok, _} = Task.await(task)
  end

  test "forgets a waiter that died" do
    key = key()
    task = Task.async(fn -> Callback.execute(%{key: key, timeout: 5_000}) end)
    wait_until_waiting(key)
    Task.shutdown(task, :brutal_kill)

    :ok = Callbacks.deliver(key, %{"n" => 1})
    assert {:ok, %{params: %{"n" => 1}}} = Callback.execute(%{key: key})
  end

  test "rejects bad input" do
    assert {:error, "key is required"} = Callback.execute(%{key: ""})
    assert {:error, "timeout must be" <> _} = Callback.execute(%{key: key(), timeout: 0})
  end

  defp wait_until_waiting(key) do
    unless Map.has_key?(:sys.get_state(Callbacks).waiters, key), do: wait_until_waiting(key)
  end
end
