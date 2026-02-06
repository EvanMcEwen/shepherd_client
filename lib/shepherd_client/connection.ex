defmodule ShepherdClient.Connection do
  @moduledoc """
  Manages WebSocket connection to the fleet server.

  Handles:
  - Connection with certificate-based authentication
  - Automatic reconnection on transient disconnect
  - Receiving and dispatching commands
  - Status reporting on join

  Authentication failures (HTTP 403) are permanent — the process stops
  rather than retrying, since the issue is the device certificate, not
  the network.
  """

  use Slipstream

  require Logger

  def start_link(opts \\ []) do
    Slipstream.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Returns current connection status.
  """
  def status do
    if GenServer.whereis(__MODULE__) do
      GenServer.call(__MODULE__, :status)
    else
      :disconnected
    end
  end

  @doc """
  Pushes metrics to the server.

  Returns `:ok` or `{:error, reason}`.
  """
  def push_metrics(metrics) when is_list(metrics) do
    GenServer.call(__MODULE__, {:push_metrics, metrics})
  end

  @doc """
  Pushes update status to the server.
  """
  def push_update_status(status) when is_map(status) do
    GenServer.cast(__MODULE__, {:push_update_status, status})
  end

  @impl true
  def init(_opts) do
    server_url = Application.fetch_env!(:shepherd_client, :server_url)

    state =
      new_socket()
      |> assign(:server_url, server_url)
      |> assign(:serial, ShepherdClient.Auth.device_serial())
      |> assign(:status, :disconnected)
      |> assign(:auth_retry_count, 0)

    {:ok, state, {:continue, :connect}}
  end

  @impl true
  def handle_continue(:connect, socket) do
    if time_synchronized?() do
      current_time = DateTime.utc_now()
      Logger.info("[ShepherdClient] Connecting to #{socket.assigns.server_url} at #{current_time}")

      auth_params = ShepherdClient.Auth.build_auth_params()
      uri = build_websocket_uri(socket.assigns.server_url, auth_params)

      {:noreply, connect!(socket, uri: uri)}
    else
      Logger.info("[ShepherdClient] Waiting for NTP time synchronization...")
      Process.send_after(self(), :retry_connect, 2_000)
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info(:retry_connect, socket) do
    {:noreply, socket, {:continue, :connect}}
  end

  @impl true
  def handle_info(:retry_auth, socket) do
    Logger.info("[ShepherdClient] Retrying authentication...")
    {:noreply, socket, {:continue, :connect}}
  end

  @impl true
  def handle_info(:report_status, socket) do
    if connected?(socket) do
      topic = "device:#{socket.assigns.serial}"

      push(socket, topic, "status", %{
        firmware_version: ShepherdClient.System.firmware_version(),
        firmware_target: ShepherdClient.System.firmware_target(),
        firmware_uuid: ShepherdClient.System.firmware_uuid()
      })
    end

    {:noreply, socket}
  end

  @impl true
  def handle_connect(socket) do
    Logger.info("[ShepherdClient] WebSocket connected, joining channel")

    topic = "device:#{socket.assigns.serial}"
    {:ok, socket |> assign(:status, :connected) |> assign(:topic, topic) |> join(topic)}
  end

  @impl true
  def handle_join(topic, response, socket) do
    Logger.info("[ShepherdClient] Joined #{topic}: #{inspect(response)}")

    # Reset auth retry count on successful join
    socket = assign(socket, :auth_retry_count, 0)

    # Report device status once on join
    send(self(), :report_status)

    {:ok, assign(socket, :joined, true)}
  end

  @impl true
  def handle_message(_topic, "revoked", _payload, socket) do
    Logger.warning("[ShepherdClient] Device has been revoked by the server. Will not reconnect.")
    {:ok, assign(socket, :revoked, true)}
  end

  @impl true
  def handle_message(_topic, "command", payload, socket) do
    command = payload["command"]
    command_payload = payload["payload"] || %{}

    Logger.debug("[ShepherdClient] Received command: #{command}")
    ShepherdClient.Commands.handle(command, command_payload)

    {:ok, socket}
  end

  @impl true
  def handle_disconnect(reason, socket) do
    socket = assign(socket, :status, :disconnected)

    if socket.assigns[:revoked] do
      # "revoked" message arrived before the channel closed — skip reconnect entirely.
      {:noreply, socket}
    else
      case reason do
        {:error, {:upgrade_failure, %{status_code: 403}}} ->
          handle_auth_failure(socket)

        _ ->
          # Reset auth retry count on non-auth disconnects
          socket = assign(socket, :auth_retry_count, 0)
          Logger.warning("[ShepherdClient] Disconnected: #{inspect(reason)}, will reconnect")

          case reconnect(socket) do
            {:ok, socket} -> {:ok, socket}
            {:error, reason} -> {:stop, reason, socket}
          end
      end
    end
  end

  defp handle_auth_failure(socket) do
    retry_count = socket.assigns[:auth_retry_count] || 0
    max_retries = 5

    if retry_count < max_retries do
      # Auth failures can be transient (e.g., clock not synced yet)
      # Retry with exponential backoff
      backoff_ms = (:math.pow(2, retry_count) * 5_000) |> trunc()
      # Cap at 60 seconds
      backoff_ms = min(backoff_ms, 60_000)

      Logger.warning(
        "[ShepherdClient] Authentication rejected (403). " <>
          "Retry #{retry_count + 1}/#{max_retries} in #{div(backoff_ms, 1000)}s " <>
          "(may be due to clock not synced)"
      )

      socket = assign(socket, :auth_retry_count, retry_count + 1)
      Process.send_after(self(), :retry_auth, backoff_ms)
      {:noreply, socket}
    else
      Logger.error(
        "[ShepherdClient] Authentication permanently rejected after #{max_retries} attempts. " <>
          "Check device certificate and ensure system clock is synchronized."
      )

      {:noreply, socket}
    end
  end

  @impl true
  def handle_topic_close(topic, reason, socket) do
    Logger.warning("[ShepherdClient] Channel #{topic} closed: #{inspect(reason)}")
    {:ok, socket}
  end

  @impl true
  def handle_call(:status, _from, socket) do
    {:reply, socket.assigns.status, socket}
  end

  @impl true
  def handle_call({:push_metrics, metrics}, _from, socket) do
    if connected?(socket) do
      topic = socket.assigns.topic || "device:#{socket.assigns.serial}"

      case push(socket, topic, "metrics", %{metrics: metrics}) do
        {:ok, _ref} ->
          {:reply, :ok, socket}

        {:error, reason} ->
          {:reply, {:error, reason}, socket}
      end
    else
      {:reply, {:error, :not_connected}, socket}
    end
  end

  @impl true
  def handle_cast({:push_update_status, status}, socket) do
    if connected?(socket) do
      topic = "device:#{socket.assigns.serial}"
      push(socket, topic, "update_status", status)
    end

    {:noreply, socket}
  end

  defp build_websocket_uri(base_url, params) do
    uri = URI.parse(base_url)

    query =
      params
      |> Enum.map(fn {k, v} -> "#{k}=#{URI.encode_www_form(to_string(v))}" end)
      |> Enum.join("&")

    scheme = if uri.scheme == "https", do: "wss", else: "ws"
    port = uri.port || if(uri.scheme == "https", do: 443, else: 80)

    "#{scheme}://#{uri.host}:#{port}/device/websocket?#{query}"
  end

  # Check if system time is synchronized (not at Unix epoch)
  # Nerves devices start at Jan 1, 1970 until NTP sync completes
  defp time_synchronized? do
    now = DateTime.utc_now()
    # If year is >= 2020, time is likely synchronized
    # This gives plenty of buffer even if NTP is slightly off
    now.year >= 2020
  end
end
