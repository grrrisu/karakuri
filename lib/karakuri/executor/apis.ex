defmodule Karakuri.Executor.Apis do
  @moduledoc """
  The external APIs tools call, by name, and the base URL inbound callbacks
  arrive on. A workflow names an API (`api: "oma"`); its host and credentials
  come from here, never from the definition.

      config :karakuri, :apis, %{
        "oma" => %{base_url: "https://oma.example.com/api", auth: {:basic, "user:password"}}
      }

      config :karakuri, :callbacks, base_url: "https://karakuri.example.com/callbacks"

  `auth` is a `Req` `:auth` value, or `nil` for none.
  """

  @doc "The configured API `name`: `%{base_url: _, auth: _}`."
  def fetch(name) do
    case Map.fetch(all(), name) do
      {:ok, api} ->
        {:ok, api}

      :error ->
        {:error, ~s|unknown api #{inspect(name)} (configured: #{Enum.join(names(), ", ")})|}
    end
  end

  def names, do: all() |> Map.keys() |> Enum.sort()

  @doc "Where the callback with `key` arrives."
  def callback_url(key), do: "#{callbacks_base_url()}/#{key}"

  def callbacks_base_url,
    do: :karakuri |> Application.fetch_env!(:callbacks) |> Keyword.fetch!(:base_url)

  @doc """
  Who `url` points at, by host and port: `{:apis, names}` for the configured
  APIs on that host, `:callbacks` for the callbacks' base URL, or `nil`.
  """
  def owner(url) do
    host = host(url)

    case Enum.filter(names(), &(host(all()[&1].base_url) == host)) do
      _names when is_nil(host) -> nil
      [] -> if host(callbacks_base_url()) == host, do: :callbacks
      names -> {:apis, names}
    end
  end

  defp host(url) do
    case URI.parse(url) do
      %URI{host: host, port: port} when is_binary(host) and host != "" ->
        {String.downcase(host), port}

      _ ->
        nil
    end
  end

  defp all, do: Application.fetch_env!(:karakuri, :apis)
end
