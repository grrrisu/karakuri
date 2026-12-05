defmodule Karakuri.Executor.ApisTest do
  # not async: one test changes app config
  use ExUnit.Case, async: false

  alias Karakuri.Compiler
  alias Karakuri.Executor.Apis

  test "fetch/1 finds an api by name and lists the configured ones otherwise" do
    assert {:ok, %{base_url: "http" <> _, auth: {:basic, _}}} = Apis.fetch("oma")
    assert {:error, ~s|unknown api "nope" (configured: iplan, oma, wla)|} = Apis.fetch("nope")
  end

  test "owner/1 compares host and port" do
    assert {:apis, ["iplan", "oma", "wla"]} = Apis.owner("http://LOCALHOST:4000/anything")
    assert nil == Apis.owner("http://localhost:4001/api")
    assert nil == Apis.owner("not a url")
  end

  test "a literal url to the callbacks is a compile error too" do
    config = Application.fetch_env!(:karakuri, :callbacks)
    Application.put_env(:karakuri, :callbacks, base_url: "http://hooks.test/callbacks")
    on_exit(fn -> Application.put_env(:karakuri, :callbacks, config) end)

    assert :callbacks == Apis.owner("http://hooks.test/callbacks/1")

    spec = %{
      "name" => "poke",
      "input" => "text",
      "steps" => [
        %{
          "name" => "poke",
          "tool" => "http@1",
          "input" => %{"url" => "http://hooks.test/callbacks/1"}
        }
      ],
      "output" => ["ref", "poke", "body"]
    }

    assert {:error,
            [~s|step "poke": use callback_url@1 instead of a url to this server's callbacks|]} ==
             Compiler.compile(spec)
  end
end
