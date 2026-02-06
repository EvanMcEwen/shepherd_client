defmodule ShepherdClient.Metrics.SystemCollector do
  @moduledoc """
  Default collector for system metrics.

  Collects:
    - memory_used_bytes
    - memory_total_bytes
    - memory_percent
    - cpu_temp_celsius (if available)
    - load_1, load_5, load_15

  Disk metrics require :disksup which may not be available on all systems.
  CPU temperature is read from sysfs and may not be available on all hardware.
  """

  @behaviour ShepherdClient.Metrics.Collector

  @impl true
  def collect do
    []
    |> collect_memory()
    |> collect_cpu_temp()
    |> collect_load()
  end

  defp collect_memory(metrics) do
    try do
      data = :memsup.get_system_memory_data()
      total = Keyword.get(data, :total_memory, 0)
      free = Keyword.get(data, :free_memory, 0)
      used = total - free
      percent = if total > 0, do: Float.round(used / total * 100, 2), else: 0.0

      metrics ++
        [
          %{name: "memory_used_bytes", value: used, unit: "bytes"},
          %{name: "memory_total_bytes", value: total, unit: "bytes"},
          %{name: "memory_percent", value: percent, unit: "percent"}
        ]
    rescue
      _ -> metrics
    end
  end

  defp collect_cpu_temp(metrics) do
    paths = [
      "/sys/class/thermal/thermal_zone0/temp",
      "/sys/class/hwmon/hwmon0/temp1_input"
    ]

    case read_first_available(paths) do
      {:ok, content} ->
        case Integer.parse(String.trim(content)) do
          {millidegrees, _} ->
            celsius = Float.round(millidegrees / 1000, 2)
            metrics ++ [%{name: "cpu_temp_celsius", value: celsius, unit: "celsius"}]

          _ ->
            metrics
        end

      :error ->
        metrics
    end
  end

  defp collect_load(metrics) do
    try do
      load1 = :cpu_sup.avg1()
      load5 = :cpu_sup.avg5()
      load15 = :cpu_sup.avg15()

      if is_number(load1) do
        metrics ++
          [
            %{name: "load_1", value: Float.round(load1 / 256, 2), unit: nil},
            %{name: "load_5", value: Float.round(load5 / 256, 2), unit: nil},
            %{name: "load_15", value: Float.round(load15 / 256, 2), unit: nil}
          ]
      else
        metrics
      end
    rescue
      _ -> metrics
    end
  end

  defp read_first_available([]), do: :error

  defp read_first_available([path | rest]) do
    case File.read(path) do
      {:ok, content} -> {:ok, content}
      {:error, _} -> read_first_available(rest)
    end
  end
end
