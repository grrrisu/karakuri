defmodule Karakuri.Executor.Tool.Http do
  @moduledoc """
  Sends one HTTP request and returns the response body as a string.

  The target is either a plain `url` (no auth), or a configured API by name
  plus a `path`: `api: "oma", path: "/optical_level_measurements"`. The API's
  base URL and credentials come from `Karakuri.Executor.Apis`, never from the
  definition.

  A non-2xx status is an `{:error, _}`. Req retries transient failures of
  GET and HEAD requests. `:req_options` in `config :karakuri,
  #{inspect(__MODULE__)}` is merged into every request (tests plug `Req.Test`
  there).
  """
  @behaviour Karakuri.Executor.Tool

  alias Karakuri.Executor.Apis

  @methods %{
    "GET" => :get,
    "POST" => :post,
    "PUT" => :put,
    "PATCH" => :patch,
    "DELETE" => :delete
  }

  @impl true
  def execute(input) do
    with {:ok, url, auth} <- target(input),
         {:ok, method} <- method(Map.get(input, :method, "GET")) do
      options =
        [method: method, url: url, decode_body: false]
        |> Keyword.merge(auth)
        |> Keyword.merge(body(Map.get(input, :body)))
        |> Keyword.merge(config(:req_options, []))

      case Req.request(options) do
        {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
          {:ok, %{status: status, body: body}}

        {:ok, %Req.Response{status: status, body: body}} ->
          {:error, "HTTP #{status}: #{body}"}

        {:error, exception} ->
          {:error, "request failed: #{Exception.message(exception)}"}
      end
    end
  end

  defp target(%{url: url} = input) when is_binary(url) and url != "" do
    if Map.has_key?(input, :api) or Map.has_key?(input, :path),
      do: target_error(),
      else: {:ok, url, []}
  end

  defp target(%{api: api, path: path} = input) when is_binary(api) and is_binary(path) do
    cond do
      Map.has_key?(input, :url) ->
        target_error()

      not String.starts_with?(path, "/") ->
        {:error, ~s|path must start with "/", got #{inspect(path)}|}

      true ->
        with {:ok, %{base_url: base_url} = api} <- Apis.fetch(api) do
          auth = if api[:auth], do: [auth: api.auth], else: []
          {:ok, base_url <> path, auth}
        end
    end
  end

  defp target(_input), do: target_error()

  defp target_error, do: {:error, "give either url, or api and path"}

  defp method(method) when is_binary(method) do
    case Map.fetch(@methods, String.upcase(method)) do
      {:ok, method} -> {:ok, method}
      :error -> {:error, "unsupported method #{method}"}
    end
  end

  defp method(method), do: {:error, "unsupported method #{inspect(method)}"}

  defp body(nil), do: []

  defp body(body) when is_binary(body),
    do: [body: body, headers: [content_type: "application/json"]]

  defp body(body), do: [json: body]

  defp config(key, default) do
    :karakuri |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
  end
end
