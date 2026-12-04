defmodule Karakuri.Executor.Callbacks do
  @moduledoc """
  Inbox for inbound callbacks, by key.

  `deliver/2` hands over the params of a request to `/callbacks/<key>`;
  `await/2` blocks until one arrives. A callback that arrives before anyone
  waits is kept, so a step that triggers a callback can run before the step
  that waits for it. One waiter per key.
  """
  use GenServer

  def start_link(opts) do
    GenServer.start_link(__MODULE__, :ok, name: opts[:name] || __MODULE__)
  end

  def deliver(key, params) do
    GenServer.call(__MODULE__, {:deliver, key, params})
  end

  @doc "Returns `{:ok, params}`, or `{:error, :timeout | :already_waiting}`."
  def await(key, timeout) do
    GenServer.call(__MODULE__, {:await, key, timeout}, :infinity)
  end

  @impl true
  def init(:ok) do
    {:ok, %{inbox: %{}, waiters: %{}}}
  end

  @impl true
  def handle_call({:deliver, key, params}, _from, state) do
    case Map.pop(state.waiters, key) do
      {nil, _waiters} ->
        inbox = Map.update(state.inbox, key, [params], &(&1 ++ [params]))
        {:reply, :ok, %{state | inbox: inbox}}

      {waiter, waiters} ->
        cancel(waiter)
        GenServer.reply(waiter.from, {:ok, params})
        {:reply, :ok, %{state | waiters: waiters}}
    end
  end

  def handle_call({:await, key, timeout}, {pid, _tag} = from, state) do
    cond do
      match?([_ | _], state.inbox[key]) ->
        [params | rest] = state.inbox[key]

        inbox =
          if rest == [], do: Map.delete(state.inbox, key), else: Map.put(state.inbox, key, rest)

        {:reply, {:ok, params}, %{state | inbox: inbox}}

      Map.has_key?(state.waiters, key) ->
        {:reply, {:error, :already_waiting}, state}

      true ->
        waiter = %{
          from: from,
          monitor: Process.monitor(pid),
          timer: Process.send_after(self(), {:timeout, key, from}, timeout)
        }

        {:noreply, %{state | waiters: Map.put(state.waiters, key, waiter)}}
    end
  end

  @impl true
  def handle_info({:timeout, key, from}, state) do
    case state.waiters do
      %{^key => %{from: ^from} = waiter} ->
        Process.demonitor(waiter.monitor, [:flush])
        GenServer.reply(from, {:error, :timeout})
        {:noreply, %{state | waiters: Map.delete(state.waiters, key)}}

      _ ->
        {:noreply, state}
    end
  end

  # the waiting step died (run crashed or was killed); don't hand it the next callback
  def handle_info({:DOWN, monitor, :process, _pid, _reason}, state) do
    waiters =
      state.waiters
      |> Enum.reject(fn {_key, waiter} -> waiter.monitor == monitor end)
      |> Map.new()

    {:noreply, %{state | waiters: waiters}}
  end

  defp cancel(waiter) do
    Process.cancel_timer(waiter.timer)
    Process.demonitor(waiter.monitor, [:flush])
  end
end
