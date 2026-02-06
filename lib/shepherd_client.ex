defmodule ShepherdClient do
  @moduledoc """
  Fleet management agent for Nerves devices.

  ## Configuration

      config :shepherd_client,
        server_url: "https://your-fleet-server.fly.dev",
        cert_path: "/data/certs/device_cert.der",
        key_path: "/data/certs/device_key.pem"

  ## Optional Configuration

      config :shepherd_client,
        # Reconnection interval in ms (default 5000)
        reconnect_interval: 5_000,
        # Heartbeat interval in ms (default 30000)
        heartbeat_interval: 30_000

  ## Device Serial Number

  The device serial number is read from the `nerves_serial_number` boot-env variable
  on Nerves devices. Set it using:

      fw_setenv nerves_serial_number YOUR-SERIAL-NUMBER

  On host machines, a hostname-based fallback is used automatically for development.

  ## Usage

  Add to your supervision tree:

      def children(_target) do
        [
          ShepherdClient
        ]
      end

  """

  use Supervisor

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    metrics_enabled = Application.get_env(:shepherd_client, :metrics_enabled, true)

    children =
      [
        ShepherdClient.Connection,
        ShepherdClient.UpdateManager
      ] ++
        if metrics_enabled do
          [ShepherdClient.Metrics.Reporter]
        else
          []
        end

    Supervisor.init(children, strategy: :one_for_one)
  end

  @doc """
  Returns current connection status: `:connected` or `:disconnected`
  """
  def status do
    ShepherdClient.Connection.status()
  end

  @doc """
  Returns the device serial number being used for identification.
  """
  def device_serial do
    ShepherdClient.Auth.device_serial()
  end
end
