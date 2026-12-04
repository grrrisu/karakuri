defmodule Karakuri.Executor.Tool.TemplateTest do
  use ExUnit.Case, async: true

  alias Karakuri.Executor.Tool.Template

  test "fills placeholders as text" do
    assert Template.execute(%{template: "http://x/things/{a}?v={b}&again={a}", a: 7, b: "v1"}) ==
             {:ok, %{text: "http://x/things/7?v=v1&again=7"}}
  end

  test "leaves other braces alone" do
    assert {:ok, %{text: ~s({"id": 7, "x": "{f}"})}} =
             Template.execute(%{template: ~s({"id": {a}, "x": "{f}"}), a: 7})
  end

  test "json encoding quotes and escapes every value" do
    input = %{
      template: ~s({"device": {a}, "port": {b}, "tags": {c}}),
      encoding: "json",
      a: ~s(ipd-"504"),
      b: 2,
      c: ["x"]
    }

    assert {:ok, %{text: text}} = Template.execute(input)
    assert Jason.decode!(text) == %{"device" => ~s(ipd-"504"), "port" => 2, "tags" => ["x"]}
  end

  test "url encoding percent-encodes values" do
    assert {:ok, %{text: "http://x/ports/1%2F1%2F3"}} =
             Template.execute(%{template: "http://x/ports/{a}", encoding: "url", a: "1/1/3"})
  end

  test "text encoding writes objects as JSON" do
    assert {:ok, %{text: ~s(params: {"id":1})}} =
             Template.execute(%{template: "params: {a}", a: %{"id" => 1}})
  end

  test "a placeholder without a value is an error" do
    assert {:error, "no value for {b}, {c}"} =
             Template.execute(%{template: "{a}{b}{c}{b}", a: "x"})
  end

  test "rejects bad input" do
    assert {:error, "unsupported encoding" <> _} =
             Template.execute(%{template: "{a}", a: 1, encoding: "xml"})

    assert {:error, "template is required"} = Template.execute(%{a: 1})
  end
end
