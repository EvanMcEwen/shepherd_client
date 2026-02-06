# ShepherdClient

An Elixir library for connecting [Nerves](https://nerves-project.org/) devices to a [Shepherd](https://github.com/EvanMcEwen/shepherd) fleet management server. Provides secure authentication, metrics reporting, remote command execution, and over-the-air firmware updates.

## Features

- **Certificate-based auth** — Devices authenticate by signing messages with their EC private key, verified by the server against the Fleet CA.
- **Automatic reconnection** — Exponential backoff with NTP-awareness. Handles clock sync delays gracefully.
- **System metrics** — Collects and reports memory usage, CPU load, and temperature out of the box.
- **Custom metrics** — Implement the `Collector` behaviour to report application-specific metrics.
- **Remote commands** — Responds to server commands: `reboot`, `identify`, `ping`, `update`.
- **OTA firmware updates** — Downloads and applies firmware via `fwup`, with progress reporting back to the server.
- **Host mode** — Runs on development machines with sensible fallbacks (no Nerves required for testing).

## Installation

ShepherdClient is not yet published on Hex. Add it as a Git dependency:

```elixir
def deps do
  [
    {:shepherd_client, github: "EvanMcEwen/shepherd_client"}
  ]
end
```

## Quick Start

### 1. Configure

```elixir
# config/target.exs (or config/config.exs for development)
config :shepherd_client,
  server_url: "https://your-fleet-server.fly.dev"
```

### 2. Add to your supervision tree

```elixir
# lib/my_app/application.ex
def children(_target) do
  [
    ShepherdClient
  ]
end
```

### 3. Provision certificates

Generate certificates using the Shepherd server's Mix tasks:

```bash
# On your build machine (in the shepherd server project)
mix fleet.gen.device_cert --serial MY_DEVICE_001
```

Copy the generated files to your device:
- `device_cert.der` and `device_key.pem` to `/data/certs/` (persists across firmware updates)
- Or bundle in your project's `priv/certs/` for development

Set the device serial on Nerves:
```bash
fw_setenv nerves_serial_number MY_DEVICE_001
```

## Configuration

| Option | Default | Description |
|---|---|---|
| `:server_url` | *required* | Shepherd server URL |
| `:device_serial` | auto-detected | Override serial number detection |
| `:cert_path` | auto-discovered | Path to device certificate (DER) |
| `:key_path` | auto-discovered | Path to device private key (PEM) |
| `:metrics_enabled` | `true` | Enable/disable metrics reporting |
| `:metrics_interval_ms` | `60_000` | Metrics collection interval |
| `:metrics_collectors` | `[]` | Additional collector modules |

### Certificate Discovery

Certificates are located in this order:

1. Explicit `:cert_path` / `:key_path` config
2. `/data/certs/` (production — persists across firmware updates)
3. Application `priv/certs/` (development)

### Serial Number Discovery

1. Explicit `:device_serial` config
2. `nerves_serial_number` from U-Boot environment (Nerves)
3. `host-{hostname}` fallback (development)

## Custom Metrics

Implement the `ShepherdClient.Metrics.Collector` behaviour:

```elixir
defmodule MyApp.SensorCollector do
  @behaviour ShepherdClient.Metrics.Collector

  @impl true
  def collect do
    [
      %{name: "soil_moisture", value: read_moisture(), unit: "percent"},
      %{name: "ambient_light", value: read_lux(), unit: "lux"}
    ]
  end
end
```

Register it in config:

```elixir
config :shepherd_client,
  metrics_collectors: [MyApp.SensorCollector]
```

The built-in `SystemCollector` always runs alongside custom collectors, reporting:
- `memory_used_bytes`, `memory_total_bytes`, `memory_percent`
- `load_1`, `load_5`, `load_15`
- `cpu_temp_celsius`

## Public API

```elixir
# Check connection status
ShepherdClient.status()
# => :connected | :disconnected

# Get the device serial
ShepherdClient.device_serial()
# => "MY_DEVICE_001"

# Force an immediate metrics report
ShepherdClient.Metrics.Reporter.report_now()
```

## Architecture

ShepherdClient runs as a supervision tree with three main processes:

```
ShepherdClient (Supervisor)
├── Connection    — WebSocket client (Slipstream), handles auth & reconnection
├── UpdateManager — Firmware download and apply lifecycle
└── Reporter      — Periodic metrics collection and push (if enabled)
```

### Connection Lifecycle

1. Wait for NTP time sync (year >= 2020)
2. Connect via WebSocket with signed auth params
3. Join channel `device:{serial}`
4. Report device status (firmware version, target, etc.)
5. Listen for commands, push metrics
6. On disconnect: reconnect with exponential backoff
7. On auth failure: retry up to 5 times (handles NTP sync delays)
8. On revocation: stop permanently

## Development

Run against a local Shepherd server:

```bash
# Terminal 1 — Start the server
cd shepherd
iex -S mix phx.server

# Terminal 2 — Start the client
cd shepherd_client
iex -S mix
```

```elixir
# In the client IEx session
Application.put_env(:shepherd_client, :server_url, "http://localhost:4000")
{:ok, _} = ShepherdClient.start_link()
ShepherdClient.status()
# => :connected
```

## Testing

```bash
mix test
```

## Requirements

- Elixir ~> 1.18
- A running [Shepherd](https://github.com/EvanMcEwen/shepherd) server
- Device certificate signed by the Fleet CA
