defmodule Karakuri.Executor.Tool.Params do
  @moduledoc """
  Input checks for tools, with messages that name the param and what arrived,
  e.g. `port must be a string, got a list`.
  """

  @doc "The non-empty string under `key`."
  def string(input, key) do
    case Map.fetch(input, key) do
      {:ok, value} when is_binary(value) and value != "" -> {:ok, value}
      {:ok, ""} -> {:error, "#{key} must not be empty"}
      {:ok, nil} -> {:error, "#{key} is required"}
      {:ok, value} -> {:error, "#{key} must be a string, got #{kind(value)}"}
      :error -> {:error, "#{key} is required"}
    end
  end

  # A hostname goes into URL paths and IPlan's filter, so nothing that could
  # break out of either (quotes, slashes, spaces) gets in.
  @hostname ~r/^[A-Za-z0-9._-]+$/

  @doc "The hostname under `key`: a non-empty string of letters, digits, `.`, `_` and `-`."
  def hostname(input, key) do
    with {:ok, hostname} <- string(input, key) do
      if Regex.match?(@hostname, hostname),
        do: {:ok, hostname},
        else: {:error, "invalid #{key} #{inspect(hostname)}"}
    end
  end

  @doc "How a message names the type of `value`."
  def kind(value) when is_binary(value), do: "a string"
  def kind(value) when is_integer(value), do: "an integer"
  def kind(value) when is_float(value), do: "a number"
  def kind(value) when is_boolean(value), do: "a boolean"
  def kind(nil), do: "null"
  def kind(value) when is_list(value), do: "a list"
  def kind(value) when is_map(value), do: "an object"
  def kind(_value), do: "an unsupported value"
end
