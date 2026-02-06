defmodule ShepherdClient.UpdateManager do
  @moduledoc """
  Manages firmware updates.

  Downloads firmware from a URL, streams it to fwup for application,
  and optionally reboots the device.

  Progress is reported back to the server via the WebSocket connection.
  """

  use GenServer
  require Logger

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Applies a firmware update from the given URL.

  Options:
    - `:reboot` - Whether to reboot after applying (default: true)

  Returns immediately. Progress is reported via update_status events.
  """
  def apply(url, opts \\ []) do
    GenServer.cast(__MODULE__, {:apply, url, opts})
  end

  @doc """
  Returns the current update status.

  Returns `:idle`, `:downloading`, `:applying`, or `{:error, reason}`.
  """
  def status do
    GenServer.call(__MODULE__, :status)
  end

  # GenServer implementation

  @impl true
  def init(_opts) do
    {:ok, %{status: :idle, current_update: nil}}
  end

  @impl true
  def handle_cast({:apply, url, opts}, %{status: :idle} = state) do
    # Start update in a separate process to not block the GenServer
    parent = self()

    Task.start(fn ->
      result = do_apply(url, opts)
      GenServer.cast(parent, {:update_complete, result})
    end)

    {:noreply, %{state | status: :downloading, current_update: url}}
  end

  def handle_cast({:apply, _url, _opts}, state) do
    Logger.warning("[UpdateManager] Update already in progress, ignoring")
    report_status(%{status: "error", error: "update_in_progress", message: "Another update is already in progress"})
    {:noreply, state}
  end

  def handle_cast({:update_complete, :ok}, state) do
    {:noreply, %{state | status: :idle, current_update: nil}}
  end

  def handle_cast({:update_complete, {:error, reason}}, state) do
    Logger.error("[UpdateManager] Update failed: #{inspect(reason)}")
    {:noreply, %{state | status: :idle, current_update: nil}}
  end

  @impl true
  def handle_call(:status, _from, state) do
    {:reply, state.status, state}
  end

  # Private implementation

  defp do_apply(url, opts) do
    reboot = Keyword.get(opts, :reboot, true)

    with :ok <- report_status(%{status: "downloading", progress: 0}),
         {:ok, firmware_path} <- download_firmware(url),
         :ok <- report_status(%{status: "applying", progress: 0}),
         :ok <- apply_firmware(firmware_path),
         :ok <- cleanup(firmware_path) do
      if reboot do
        report_status(%{status: "rebooting"})
        # Small delay to allow status message to be sent
        Process.sleep(500)
        ShepherdClient.System.reboot()
      else
        report_status(%{status: "complete", needs_reboot: true})
      end

      :ok
    else
      {:error, reason} = error ->
        report_status(%{
          status: "error",
          error: error_to_string(reason),
          message: safe_error_message(reason)
        })

        error
    end
  end

  defp download_firmware(url) do
    Logger.info("[UpdateManager] Downloading firmware from #{url}")

    tmp_path = "/tmp/firmware_#{System.system_time(:millisecond)}.fw"

    try do
      # Simple streaming download with Req
      Req.get!(url,
        into: File.stream!(tmp_path),
        receive_timeout: 300_000,
        http_errors: :raise
      )

      Logger.info("[UpdateManager] Download complete: #{tmp_path}")
      {:ok, tmp_path}
    rescue
      e ->
        Logger.error("[UpdateManager] Download failed: #{Exception.message(e)}")
        File.rm_rf(tmp_path)
        {:error, e}
    end
  end

  defp apply_firmware(firmware_path) do
    Logger.info("[UpdateManager] Applying firmware")

    if ShepherdClient.System.nerves?() do
      apply_firmware_nerves(firmware_path)
    else
      apply_firmware_host(firmware_path)
    end
  end

  defp apply_firmware_nerves(firmware_path) do
    # Use fwup to apply the firmware
    # This writes to the inactive partition
    devpath = Nerves.Runtime.KV.get("nerves_fw_devpath") || "/dev/mmcblk0"

    args = [
      "-a",           # --apply
      "-d", devpath,  # device path
      "-i", firmware_path,  # input firmware file
      "-t", "upgrade"  # task to run
    ]

    Logger.info("[UpdateManager] Running fwup with: #{inspect(args)}")

    case System.cmd("fwup", args, stderr_to_stdout: true) do
      {output, 0} ->
        Logger.info("[UpdateManager] fwup succeeded: #{output}")
        report_status(%{status: "applying", progress: 100})
        :ok

      {output, code} ->
        Logger.error("[UpdateManager] fwup failed (code #{code}): #{output}")
        {:error, {:fwup_failed, code, output}}
    end
  end

  @compile {:no_warn_undefined, Nerves.Runtime.KV}

  defp apply_firmware_host(firmware_path) do
    # On host, just verify the file exists and log
    if File.exists?(firmware_path) do
      Logger.info("[UpdateManager] Host mode: would apply #{firmware_path}")
      report_status(%{status: "applying", progress: 100})
      :ok
    else
      {:error, :firmware_not_found}
    end
  end

  defp cleanup(firmware_path) do
    File.rm(firmware_path)
    :ok
  end

  defp report_status(status) do
    ShepherdClient.Connection.push_update_status(status)
    :ok
  end

  defp error_to_string(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_to_string({reason, _}), do: error_to_string(reason)
  defp error_to_string(%{__exception__: true} = e), do: e.__struct__ |> Module.split() |> List.last()
  defp error_to_string(_), do: "unknown_error"

  defp safe_error_message(%{__exception__: true} = e) do
    Exception.message(e)
  rescue
    _ -> "Error: #{inspect(e)}"
  end

  defp safe_error_message(msg) when is_binary(msg), do: msg
  defp safe_error_message(reason), do: inspect(reason)
end
