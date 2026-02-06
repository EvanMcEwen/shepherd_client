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

  def handle("update", payload) do
    url = payload["url"]
    reboot = Map.get(payload, "reboot", true)

    if url do
      Logger.info("[Commands] Update requested: #{url}, reboot: #{reboot}")
      ShepherdClient.UpdateManager.apply(url, reboot: reboot)
    else
      Logger.warning("[Commands] Update command missing URL")
      {:error, :missing_url}
    end
  end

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
