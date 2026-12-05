defmodule Karakuri.Executor.Tool.CallbackUrlTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Tool.CallbackUrl

  test "makes a new key and its URL under the callbacks' base URL" do
    base_url = Application.fetch_env!(:karakuri, :callbacks)[:base_url]

    assert {:ok, %{key: key, url: url}} = CallbackUrl.execute(%{})
    assert {:ok, _uuid} = Ecto.UUID.cast(key)
    assert url == "#{base_url}/#{key}"

    assert {:ok, %{key: other}} = CallbackUrl.execute(%{})
    refute other == key
  end
end
