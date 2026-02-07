defmodule ShepherdClient.System do
  @moduledoc """
  System information abstraction.

  Uses Nerves.Runtime when available, falls back to host-compatible
  implementations for development and testing.
  """

  require Logger

  # Nerves.Runtime is optional - suppress warnings for undefined module
  @compile {:no_warn_undefined, [Nerves.Runtime, Nerves.Runtime.KV]}

  @doc """
  Returns the device serial number.

  On Nerves devices, reads from the `nerves_serial_number` boot-env.
  On host machines, generates a hostname-based fallback.
  """
  def serial_number do
    if nerves?() do
      Nerves.Runtime.KV.get("nerves_serial_number")
    else
      hostname()
    end
  end

  @doc """
  Returns the current firmware version.
  """
  def firmware_version do
    if nerves?() do
      get_active_fw_attr("nerves_fw_version")
    else
      "0.0.0-host"
    end
  end

  @doc """
  Returns the firmware target/platform.
  """
  def firmware_target do
    if nerves?() do
      get_active_fw_attr("nerves_fw_platform")
    else
      "host"
    end
  end

  @doc """
  Returns the firmware UUID.
  """
  def firmware_uuid do
    if nerves?() do
      get_active_fw_attr("nerves_fw_uuid")
    else
      nil
    end
  end

  # Get firmware attribute from the active partition
  # Nerves systems with A/B partitioning store metadata as "a.nerves_fw_*" or "b.nerves_fw_*"
  defp get_active_fw_attr(key) do
    active = Nerves.Runtime.KV.get("nerves_fw_active") || "a"
    Nerves.Runtime.KV.get("#{active}.#{key}")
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

  @doc """
  Returns true if running on a Nerves device.
  """
  def nerves? do
    Code.ensure_loaded?(Nerves.Runtime)
  end

  defp hostname do
    {:ok, name} = :inet.gethostname()
    "host-#{to_string(name)}"
  end
end
