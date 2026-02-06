defmodule ShepherdClient.Metrics.Reporter do
  @moduledoc """
  Periodically collects and reports metrics to the server.

  Runs configured collectors on an interval and pushes results
  through the WebSocket connection.

  ## Configuration

      config :shepherd_client,
        metrics_enabled: true,
        metrics_interval_ms: 60_000,
        metrics_collectors: [MyApp.CustomCollector]

  Custom collectors are added to the default SystemCollector.
  Set `metrics_enabled: false` to disable metrics entirely.
  """

  use GenServer
  require Logger

  @default_interval_ms 60_000

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Forces an immediate metrics collection and report.
  """
  def report_now do
    GenServer.cast(__MODULE__, :report_now)
  end

  @impl true
  def init(_opts) do
    schedule_report()
    {:ok, %{}}
  end

  @impl true
  def handle_info(:report, state) do
    do_report()
    schedule_report()
    {:noreply, state}
  end

  @impl true
  def handle_cast(:report_now, state) do
    do_report()
    {:noreply, state}
  end

  defp do_report do
    case ShepherdClient.Connection.status() do
      :connected ->
        metrics = collect_all()

        if metrics != [] do
          case ShepherdClient.Connection.push_metrics(metrics) do
            :ok ->
              :ok

            {:error, reason} ->
              Logger.warning("[MetricsReporter] Failed to push metrics: #{inspect(reason)}")
          end
        end

      _other ->
        :ok
    end
  end

  defp collect_all do
    collectors = [
      ShepherdClient.Metrics.SystemCollector
      | Application.get_env(:shepherd_client, :metrics_collectors, [])
    ]

    timestamp = System.system_time(:second)

    collectors
    |> Enum.flat_map(&safe_collect/1)
    |> Enum.map(fn metric ->
      Map.put(metric, :recorded_at, timestamp)
    end)
  end

  defp safe_collect(collector) do
    collector.collect()
  rescue
    e ->
      Logger.warning("[MetricsReporter] Collector #{inspect(collector)} failed: #{Exception.message(e)}")
      []
  end

  defp schedule_report do
    interval = Application.get_env(:shepherd_client, :metrics_interval_ms, @default_interval_ms)
    Process.send_after(self(), :report, interval)
  end
end
