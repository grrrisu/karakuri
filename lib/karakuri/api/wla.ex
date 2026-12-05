defmodule Karakuri.Api.Wla do
  @moduledoc """
  Mock of WLA's ZTD predeployment start:

      POST /cip-routes/provisioning/ztd/<hostname>/start
      {"sourceSystem": "access-pfm", "resourceItems": [{"resourceSerialNumber": "<esn>"}]}

  Synchronous: it answers with the started predeployment, there is no callback.

  Stateless, so dry runs and repeated demos keep working: nothing is stored,
  and the same hostname can be started any number of times. Any serial number
  is accepted.

  A hostname containing `-ztdfail-` is refused with a conflict, as if a
  predeployment were already running for it.
  """

  # the same hostnames iplan_work_order@1 accepts
  @hostname ~r/^[A-Za-z0-9._-]+$/

  @doc """
  Starts the ZTD predeployment of `hostname` with the decoded request `body`.
  Returns `{:ok, started}`, or `{:error, :bad_request | :conflict, message}`.
  """
  def start(hostname, body, now \\ DateTime.utc_now()) do
    with :ok <- check_hostname(hostname),
         {:ok, source_system} <- source_system(body),
         {:ok, serial_numbers} <- serial_numbers(body),
         :ok <- check_conflict(hostname) do
      {:ok,
       %{
         "hostname" => hostname,
         "status" => "started",
         "sourceSystem" => source_system,
         "resourceSerialNumbers" => serial_numbers,
         "startedAt" => now |> DateTime.truncate(:millisecond) |> DateTime.to_iso8601()
       }}
    end
  end

  defp check_hostname(hostname) do
    if Regex.match?(@hostname, hostname),
      do: :ok,
      else: {:error, :bad_request, "invalid hostname #{inspect(hostname)}"}
  end

  defp source_system(%{"sourceSystem" => source_system})
       when is_binary(source_system) and source_system != "",
       do: {:ok, source_system}

  defp source_system(_body),
    do: {:error, :bad_request, "sourceSystem must be a non-empty string"}

  defp serial_numbers(%{"resourceItems" => [_ | _] = items}) do
    serial_numbers =
      Enum.map(items, fn
        %{"resourceSerialNumber" => serial} when is_binary(serial) and serial != "" -> serial
        _item -> nil
      end)

    if nil in serial_numbers,
      do: {:error, :bad_request, "every resourceItem needs a non-empty resourceSerialNumber"},
      else: {:ok, serial_numbers}
  end

  defp serial_numbers(_body),
    do: {:error, :bad_request, "resourceItems must be a non-empty list"}

  defp check_conflict(hostname) do
    if hostname =~ "-ztdfail-",
      do: {:error, :conflict, "ZTD predeployment already running for #{hostname}"},
      else: :ok
  end
end
