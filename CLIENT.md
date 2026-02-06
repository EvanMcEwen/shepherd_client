# ShepherdClient Library Implementation

## Overview

A Hex package that Nerves projects can add as a dependency to connect to a Shepherd server. Handles authentication, connection management, metrics reporting, firmware updates, and remote console access.

## Project Setup

Create a standard Elixir library (not a Nerves project):

```bash
mix new shepherd_client
cd shepherd_client
```

## mix.exs

```elixir
defmodule ShepherdClient.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/YOURNAME/shepherd_client"

  def project do
    [
      app: :shepherd_client,
      version: @version,
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description: description(),
      package: package(),
      docs: docs(),
      source_url: @source_url,
      dialyzer: [
        plt_add_apps: [:nerves_runtime]
      ]
    ]
  end

  def application do
    [
      extra_applications: [:logger, :crypto, :public_key]
    ]
  end

  defp deps do
    [
      {:slipstream, "~> 1.1"},
      {:jason, "~> 1.4"},
      {:x509, "~> 0.8"},
      {:nerves_runtime, "~> 0.13", optional: true},
      {:ex_doc, "~> 0.31", only: :dev, runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
    ]
  end

  defp description do
    "Fleet management agent for Nerves devices. Connects to Shepherd server for remote management, metrics, and OTA updates."
  end

  defp package do
    [
      licenses: ["Apache-2.0"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib mix.exs README.md LICENSE)
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: ["README.md"],
      source_ref: "v#{@version}"
    ]
  end
end
```

## File Structure

```
shepherd_client/
├── lib/
│   ├── shepherd_client.ex           # Main module, supervisor
│   └── shepherd_client/
│       ├── auth.ex                      # Certificate loading, message signing
│       ├── connection.ex                # Slipstream WebSocket client
│       ├── system.ex                    # Nerves runtime abstraction
│       └── commands.ex                  # Fleet command handlers (reboot, identify, update)
├── test/
│   ├── test_helper.exs
│   ├── shepherd_client_test.exs
│   └── shepherd_client/
│       ├── auth_test.exs
│       └── system_test.exs
├── mix.exs
├── README.md
├── LICENSE
└── .gitignore
```

## Module Implementations

### lib/shepherd_client.ex

Main entry point and supervisor. Consumers add this to their supervision tree.

```elixir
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
        # Override auto-detected serial
        device_serial: "CUSTOM-SERIAL",
        # Reconnection interval in ms (default 5000)
        reconnect_interval: 5_000,
        # Heartbeat interval in ms (default 30000)
        heartbeat_interval: 30_000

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
    children = [
      ShepherdClient.Connection
    ]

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
```

### lib/shepherd_client/system.ex

Abstraction over Nerves.Runtime for host compatibility during development/testing.

```elixir
defmodule ShepherdClient.System do
  @moduledoc """
  System information abstraction.

  Uses Nerves.Runtime when available, falls back to host-compatible
  implementations for development and testing.
  """

  require Logger

  @doc """
  Returns the device serial number.
  """
  def serial_number do
    if nerves?() do
      Nerves.Runtime.serial_number()
    else
      hostname()
    end
  end

  @doc """
  Returns the current firmware version.
  """
  def firmware_version do
    if nerves?() do
      Nerves.Runtime.KV.get("nerves_fw_version")
    else
      "0.0.0-host"
    end
  end

  @doc """
  Returns the firmware target/platform.
  """
  def firmware_target do
    if nerves?() do
      Nerves.Runtime.KV.get("nerves_fw_platform")
    else
      "host"
    end
  end

  @doc """
  Returns the firmware UUID.
  """
  def firmware_uuid do
    if nerves?() do
      Nerves.Runtime.KV.get("nerves_fw_uuid")
    else
      nil
    end
  end

  @doc """
  Reboots the device.
  """
  def reboot do
    if nerves?() do
      Logger.info("[ShepherdClient] Rebooting device")
      Nerves.Runtime.reboot()
    else
      Logger.warning("[ShepherdClient] Reboot requested but running on host, ignoring")
      :ok
    end
  end

  @doc """
  Returns system uptime in seconds.
  """
  def uptime_seconds do
    {uptime_ms, _} = :erlang.statistics(:wall_clock)
    div(uptime_ms, 1000)
  end

  defp nerves? do
    Code.ensure_loaded?(Nerves.Runtime)
  end

  defp hostname do
    {:ok, name} = :inet.gethostname()
    "host-#{to_string(name)}"
  end
end
```

### lib/shepherd_client/auth.ex

Certificate loading and authentication parameter building.

```elixir
defmodule ShepherdClient.Auth do
  @moduledoc """
  Handles authentication with the fleet server.

  Devices authenticate by signing a message with their private key.
  The server verifies the signature using the public key from the
  device certificate, and verifies the certificate was signed by
  the fleet CA.
  """

  @doc """
  Builds authentication parameters for WebSocket connection.

  Returns a map with:
  - `"serial"` - device serial number
  - `"timestamp"` - current unix timestamp
  - `"signature"` - base64-encoded signature of "serial:timestamp"
  - `"cert"` - base64-encoded DER certificate
  """
  def build_auth_params do
    serial = device_serial()
    timestamp = System.system_time(:second)
    message = "#{serial}:#{timestamp}"

    signature =
      message
      |> sign_message()
      |> Base.encode64()

    cert_der =
      cert_der_path()
      |> File.read!()
      |> Base.encode64()

    %{
      "serial" => serial,
      "timestamp" => timestamp,
      "signature" => signature,
      "cert" => cert_der
    }
  end

  @doc """
  Returns the device serial number.

  Checks in order:
  1. `:device_serial` config option
  2. `Nerves.Runtime.serial_number()` (on device)
  3. Hostname-based fallback (on host)
  """
  def device_serial do
    Application.get_env(:shepherd_client, :device_serial) ||
      ShepherdClient.System.serial_number() ||
      raise """
      Could not determine device serial number.

      Set the :device_serial config option:

          config :shepherd_client,
            device_serial: "YOUR-DEVICE-SERIAL"
      """
  end

  defp sign_message(message) do
    private_key = load_private_key()
    :public_key.sign(message, :sha256, private_key)
  end

  defp load_private_key do
    key_path()
    |> File.read!()
    |> X509.PrivateKey.from_pem!()
  end

  defp cert_der_path do
    Application.get_env(:shepherd_client, :cert_path) ||
      find_cert_file("device_cert.der")
  end

  defp key_path do
    Application.get_env(:shepherd_client, :key_path) ||
      find_cert_file("device_key.pem")
  end

  defp find_cert_file(filename) do
    candidates = [
      # Nerves data partition (persists across firmware updates)
      "/data/shepherd_client/#{filename}",
      # Application priv directory
      Application.app_dir(:shepherd_client, "priv/certs/#{filename}"),
      # Development fallback
      "priv/certs/#{filename}"
    ]

    Enum.find(candidates, &File.exists?/1) ||
      raise """
      Certificate file not found: #{filename}

      Searched locations:
      #{Enum.map_join(candidates, "\n", &"  - #{&1}")}

      Set the path explicitly:

          config :shepherd_client,
            cert_path: "/path/to/device_cert.der",
            key_path: "/path/to/device_key.pem"
      """
  end
end
```

### lib/shepherd_client/commands.ex

Handles fleet management commands received from server.

```elixir
defmodule ShepherdClient.Commands do
  @moduledoc """
  Handles fleet management commands received from the server.

  These are infrastructure commands for managing the device itself,
  not application-level business logic.
  """

  require Logger

  @doc """
  Handles a command received from the fleet server.
  """
  def handle(command, payload)

  def handle("reboot", _payload) do
    Logger.info("[ShepherdClient] Reboot command received")
    ShepherdClient.System.reboot()
  end

  def handle("identify", _payload) do
    Logger.info("[ShepherdClient] Identify command received")
    # Future: could trigger LED blink via Circuits.GPIO
    :ok
  end

  def handle("ping", _payload) do
    Logger.debug("[ShepherdClient] Ping received")
    :ok
  end

  def handle(command, payload) do
    Logger.warning("[ShepherdClient] Unknown command: #{command}, payload: #{inspect(payload)}")
    {:error, :unknown_command}
  end
end
```

### lib/shepherd_client/connection.ex

WebSocket client using Slipstream.

```elixir
defmodule ShepherdClient.Connection do
  @moduledoc """
  Manages WebSocket connection to the fleet server.

  Handles:
  - Connection with certificate-based authentication
  - Automatic reconnection on disconnect
  - Heartbeat to maintain connection and report status
  - Receiving and dispatching commands
  """

  use Slipstream

  require Logger

  @default_reconnect_interval 5_000
  @default_heartbeat_interval 30_000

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

  @impl true
  def init(_opts) do
    server_url = Application.fetch_env!(:shepherd_client, :server_url)

    state =
      new_socket()
      |> assign(:server_url, server_url)
      |> assign(:serial, ShepherdClient.Auth.device_serial())
      |> assign(:status, :disconnected)

    {:ok, state, {:continue, :connect}}
  end

  @impl true
  def handle_continue(:connect, socket) do
    Logger.info("[ShepherdClient] Connecting to #{socket.assigns.server_url}")

    auth_params = ShepherdClient.Auth.build_auth_params()
    uri = build_websocket_uri(socket.assigns.server_url, auth_params)

    {:noreply, connect!(socket, uri: uri)}
  end

  @impl true
  def handle_connect(socket) do
    Logger.info("[ShepherdClient] WebSocket connected, joining channel")

    topic = "device:#{socket.assigns.serial}"
    {:ok, socket |> assign(:status, :connected) |> join(topic)}
  end

  @impl true
  def handle_join(topic, response, socket) do
    Logger.info("[ShepherdClient] Joined #{topic}: #{inspect(response)}")

    schedule_heartbeat()
    send(self(), :report_status)

    {:ok, socket}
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
  def handle_call(:status, _from, socket) do
    {:reply, socket.assigns.status, socket}
  end

  @impl true
  def handle_info(:heartbeat, socket) do
    if connected?(socket) do
      topic = "device:#{socket.assigns.serial}"

      push(socket, topic, "heartbeat", %{
        firmware_version: ShepherdClient.System.firmware_version(),
        firmware_target: ShepherdClient.System.firmware_target(),
        uptime: ShepherdClient.System.uptime_seconds()
      })

      schedule_heartbeat()
    end

    {:noreply, socket}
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
  def handle_disconnect(reason, socket) do
    Logger.warning("[ShepherdClient] Disconnected: #{inspect(reason)}")

    reconnect_interval = Application.get_env(
      :shepherd_client,
      :reconnect_interval,
      @default_reconnect_interval
    )

    Process.sleep(reconnect_interval)

    {:reconnect, assign(socket, :status, :disconnected)}
  end

  @impl true
  def handle_topic_close(topic, reason, socket) do
    Logger.warning("[ShepherdClient] Channel #{topic} closed: #{inspect(reason)}")
    {:ok, socket}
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

  defp schedule_heartbeat do
    interval = Application.get_env(
      :shepherd_client,
      :heartbeat_interval,
      @default_heartbeat_interval
    )

    Process.send_after(self(), :heartbeat, interval)
  end
end
```

## Tests

### test/test_helper.exs

```elixir
ExUnit.start()
```

### test/shepherd_client/system_test.exs

```elixir
defmodule ShepherdClient.SystemTest do
  use ExUnit.Case, async: true

  alias ShepherdClient.System

  describe "serial_number/0" do
    test "returns hostname-based serial on host" do
      serial = System.serial_number()
      assert String.starts_with?(serial, "host-")
    end
  end

  describe "firmware_version/0" do
    test "returns host version on host" do
      assert System.firmware_version() == "0.0.0-host"
    end
  end

  describe "firmware_target/0" do
    test "returns host on host" do
      assert System.firmware_target() == "host"
    end
  end

  describe "uptime_seconds/0" do
    test "returns positive integer" do
      uptime = System.uptime_seconds()
      assert is_integer(uptime)
      assert uptime >= 0
    end
  end

  describe "reboot/0" do
    test "returns :ok on host without rebooting" do
      assert System.reboot() == :ok
    end
  end
end
```

### test/shepherd_client/auth_test.exs

```elixir
defmodule ShepherdClient.AuthTest do
  use ExUnit.Case, async: true

  alias ShepherdClient.Auth

  describe "device_serial/0" do
    test "returns configured serial when set" do
      Application.put_env(:shepherd_client, :device_serial, "TEST-SERIAL")

      assert Auth.device_serial() == "TEST-SERIAL"

      Application.delete_env(:shepherd_client, :device_serial)
    end

    test "falls back to system serial when not configured" do
      Application.delete_env(:shepherd_client, :device_serial)

      serial = Auth.device_serial()
      assert String.starts_with?(serial, "host-")
    end
  end

  describe "build_auth_params/0" do
    setup do
      # Create temporary test certificates
      tmp_dir = System.tmp_dir!()
      cert_dir = Path.join(tmp_dir, "shepherd_client_test_#{:rand.uniform(100_000)}")
      File.mkdir_p!(cert_dir)

      # Generate test key and cert
      private_key = X509.PrivateKey.new_ec(:secp256r1)

      certificate =
        X509.Certificate.self_signed(
          private_key,
          "/CN=TEST-DEVICE",
          validity: 1
        )

      cert_der_path = Path.join(cert_dir, "device_cert.der")
      key_path = Path.join(cert_dir, "device_key.pem")

      File.write!(cert_der_path, X509.Certificate.to_der(certificate))
      File.write!(key_path, X509.PrivateKey.to_pem(private_key))

      Application.put_env(:shepherd_client, :cert_path, cert_der_path)
      Application.put_env(:shepherd_client, :key_path, key_path)
      Application.put_env(:shepherd_client, :device_serial, "TEST-DEVICE")

      on_exit(fn ->
        Application.delete_env(:shepherd_client, :cert_path)
        Application.delete_env(:shepherd_client, :key_path)
        Application.delete_env(:shepherd_client, :device_serial)
        File.rm_rf!(cert_dir)
      end)

      :ok
    end

    test "returns map with required keys" do
      params = Auth.build_auth_params()

      assert is_map(params)
      assert Map.has_key?(params, "serial")
      assert Map.has_key?(params, "timestamp")
      assert Map.has_key?(params, "signature")
      assert Map.has_key?(params, "cert")
    end

    test "serial matches configured value" do
      params = Auth.build_auth_params()
      assert params["serial"] == "TEST-DEVICE"
    end

    test "timestamp is recent" do
      params = Auth.build_auth_params()
      now = System.system_time(:second)

      assert is_integer(params["timestamp"])
      assert abs(params["timestamp"] - now) < 2
    end

    test "signature is base64 encoded" do
      params = Auth.build_auth_params()

      assert is_binary(params["signature"])
      assert {:ok, _} = Base.decode64(params["signature"])
    end

    test "cert is base64 encoded DER" do
      params = Auth.build_auth_params()

      assert is_binary(params["cert"])
      {:ok, der} = Base.decode64(params["cert"])
      assert {:ok, _} = X509.Certificate.from_der(der)
    end
  end
end
```

### test/shepherd_client/commands_test.exs

```elixir
defmodule ShepherdClient.CommandsTest do
  use ExUnit.Case, async: true

  alias ShepherdClient.Commands

  describe "handle/2" do
    test "reboot returns :ok on host" do
      assert Commands.handle("reboot", %{}) == :ok
    end

    test "identify returns :ok" do
      assert Commands.handle("identify", %{}) == :ok
    end

    test "ping returns :ok" do
      assert Commands.handle("ping", %{}) == :ok
    end

    test "unknown command returns error" do
      assert Commands.handle("unknown_command", %{}) == {:error, :unknown_command}
    end
  end
end
```

## README.md

```markdown
# ShepherdClient

Fleet management agent for Nerves devices. Connects to a Shepherd server
for remote device management.

## Features

- Secure certificate-based authentication
- Automatic connection management with reconnection
- Device status reporting (firmware version, uptime)
- Remote command execution (reboot, identify)
- Heartbeat to maintain connection

## Installation

Add to your Nerves project's dependencies:

```elixir
def deps do
  [
    {:shepherd_client, "~> 0.1.0"}
  ]
end
```

## Configuration

```elixir
# config/target.exs

config :shepherd_client,
  server_url: "https://your-fleet-server.fly.dev",
  cert_path: "/data/shepherd_client/device_cert.der",
  key_path: "/data/shepherd_client/device_key.pem"
```

### Optional Configuration

```elixir
config :shepherd_client,
  # Override auto-detected serial number
  device_serial: "CUSTOM-SERIAL-123",
  # Reconnection interval in milliseconds (default: 5000)
  reconnect_interval: 5_000,
  # Heartbeat interval in milliseconds (default: 30000)
  heartbeat_interval: 30_000
```

## Certificate Setup

Each device requires a unique certificate signed by your fleet's CA.

### Generate Device Certificate

On your build machine with access to the fleet server:

```bash
cd your_fleet_server
mix fleet.gen.device_cert --serial YOUR_DEVICE_SERIAL
```

This creates:
- `priv/devices/YOUR_DEVICE_SERIAL/device_cert.der`
- `priv/devices/YOUR_DEVICE_SERIAL/device_key.pem`

### Install on Device

Copy certificates to your device. Recommended locations:

**Option 1: Data partition (persists across firmware updates)**

```elixir
# In your Nerves app, copy certs to /data on first boot
File.mkdir_p!("/data/shepherd_client")
File.cp!("/path/to/device_cert.der", "/data/shepherd_client/device_cert.der")
File.cp!("/path/to/device_key.pem", "/data/shepherd_client/device_key.pem")
```

**Option 2: Bundle in firmware**

Place in your app's `priv/certs/` directory. Note: requires new firmware
build to change certificates.

## Usage

Add `ShepherdClient` to your application's supervision tree:

```elixir
# lib/my_app/application.ex

def children(_target) do
  [
    # ... other children
    ShepherdClient
  ]
end
```

The agent will automatically:
1. Connect to the configured server
2. Authenticate using the device certificate
3. Register the device (if new) or reconnect (if known)
4. Send periodic heartbeats with device status
5. Reconnect automatically if disconnected

## Checking Status

```elixir
# Check connection status
ShepherdClient.status()
# => :connected or :disconnected

# Get device serial
ShepherdClient.device_serial()
# => "YOUR_DEVICE_SERIAL"
```

## Supported Commands

The fleet server can send these commands to devices:

| Command    | Description                    |
|------------|--------------------------------|
| `reboot`   | Reboots the device             |
| `identify` | Logs identification request    |
| `ping`     | Connection check (no-op)       |

## Development

When running on a host machine (not Nerves), the agent uses mock
implementations that:

- Generate a serial from hostname
- Report firmware version as "0.0.0-host"
- Log reboot requests instead of rebooting

This allows testing the connection logic without hardware.

## License

Apache 2.0
```

## .gitignore

```
# Dependencies
/deps/
/_build/

# Generated files
*.beam
*.plt
/cover/
/doc/

# Editor
.elixir_ls/
*.swp
*.swo
*~

# OS
.DS_Store

# Test artifacts
/priv/certs/
```

## Summary

This library provides:

1. **ShepherdClient** - Supervisor, entry point for consumers
2. **ShepherdClient.Auth** - Certificate loading and auth param building
3. **ShepherdClient.Connection** - Slipstream WebSocket client
4. **ShepherdClient.System** - Nerves.Runtime abstraction for host compatibility
5. **ShepherdClient.Commands** - Fleet command handlers

Consumer usage is minimal:

1. Add dependency
2. Configure server URL and cert paths
3. Add `ShepherdClient` to supervision tree

The library handles all connection management, authentication, and reconnection automatically.
