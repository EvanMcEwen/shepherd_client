defmodule ShepherdClient.Auth do
  @moduledoc """
  Handles authentication with the fleet server.

  Devices authenticate by signing a message with their private key.
  The server verifies the signature using the public key from the
  device certificate, and verifies the certificate was signed by
  the fleet CA.

  ## Certificate Location

  Certificates are loaded from the first available location:

  1. Configured path (`:cert_path` and `:key_path` config)
  2. `/data/certs/` (production - device-specific, persists across firmware updates)
  3. `priv/certs/` (development - baked into firmware)

  For production deployments, provision device-specific certificates to `/data/certs/`
  during initial device setup. This allows a single firmware image to be deployed
  to all devices, with each device having unique credentials.
  """

  @doc """
  Builds authentication parameters for WebSocket connection.

  Returns a map with:
  - `"serial"` - device serial number
  - `"timestamp"` - current unix timestamp (UTC)
  - `"signature"` - base64-encoded signature of "serial:timestamp"
  - `"cert"` - base64-encoded DER certificate
  """
  def build_auth_params do
    serial = device_serial()
    timestamp = DateTime.utc_now() |> DateTime.to_unix()
    message = "#{serial}:#{timestamp}"

    require Logger
    Logger.debug("[Auth] Building auth params: serial=#{serial}, timestamp=#{timestamp} (#{DateTime.from_unix!(timestamp)})")


    signature =
      message
      |> sign_message()
      |> Base.encode64()

    cert_der =
      cert_der_path()
      |> File.read!()
      |> Base.encode64()

    params = %{
      "serial" => serial,
      "timestamp" => timestamp,
      "signature" => signature,
      "cert" => cert_der
    }

    Logger.debug("[Auth] Auth params built successfully")
    params
  end

  @doc """
  Returns the device serial number.

  Reads from `nerves_serial_number` boot-env on Nerves devices,
  or generates a hostname-based fallback on host machines.
  """
  def device_serial do
    ShepherdClient.System.serial_number() ||
      raise """
      Could not determine device serial number.

      On Nerves devices, ensure the 'nerves_serial_number' boot-env variable is set.
      You can set it using: `fw_setenv nerves_serial_number YOUR-SERIAL-NUMBER`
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
    cond do
      # 1. Explicit config takes precedence
      path = Application.get_env(:shepherd_client, :cert_path) ->
        path

      # 2. Check /data (production - persists across firmware updates)
      File.exists?("/data/certs/device_cert.der") ->
        "/data/certs/device_cert.der"

      # 3. Fall back to priv (development - baked into firmware)
      true ->
        Application.app_dir(:shepherd_client, "priv/certs/device_cert.der")
    end
  end

  defp key_path do
    cond do
      # 1. Explicit config takes precedence
      path = Application.get_env(:shepherd_client, :key_path) ->
        path

      # 2. Check /data (production - persists across firmware updates)
      File.exists?("/data/certs/device_key.pem") ->
        "/data/certs/device_key.pem"

      # 3. Fall back to priv (development - baked into firmware)
      true ->
        Application.app_dir(:shepherd_client, "priv/certs/device_key.pem")
    end
  end
end
