defmodule Karakuri.Executor.Tool.Http do
  @moduledoc """
  Sends one HTTP request and returns the response body as a string.

  A non-2xx status is an `{:error, _}`. Req retries transient failures of
  GET and HEAD requests.

  Credentials never come from the definition: `auth` names an entry in
  `config :karakuri, #{inspect(__MODULE__)}, credentials: %{name => req_auth}`,
  e.g. `%{"oma" => {:basic, "user:password"}}`. `:req_options` in the same
  config is merged into every request (tests plug `Req.Test` there).
  """
  @behaviour Karakuri.Executor.Tool

  @methods %{
    "GET" => :get,
    "POST" => :post,
    "PUT" => :put,
    "PATCH" => :patch,
    "DELETE" => :delete
  }

  @impl true
  def execute(%{url: url} = input) when is_binary(url) do
    with {:ok, method} <- method(Map.get(input, :method, "GET")),
         {:ok, auth} <- auth(Map.get(input, :auth)) do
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

  def execute(_input), do: {:error, "url is required"}

  defp method(method) when is_binary(method) do
    case Map.fetch(@methods, String.upcase(method)) do
      {:ok, method} -> {:ok, method}
      :error -> {:error, "unsupported method #{method}"}
    end
  end

  defp method(method), do: {:error, "unsupported method #{inspect(method)}"}

  defp auth(nil), do: {:ok, []}

  defp auth(name) do
    case config(:credentials, %{}) do
      %{^name => auth} -> {:ok, [auth: auth]}
      _ -> {:error, "unknown credentials #{inspect(name)}"}
    end
  end

  defp body(nil), do: []

  defp body(body) when is_binary(body),
    do: [body: body, headers: [content_type: "application/json"]]

  defp body(body), do: [json: body]

  defp config(key, default) do
    :karakuri |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)
  end
end
