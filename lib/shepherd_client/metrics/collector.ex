defmodule ShepherdClient.Metrics.Collector do
  @moduledoc """
  Behaviour for metrics collectors.

  Implement this behaviour to add custom metrics collection.
  Collectors are called periodically by the MetricsReporter.
  """

  @type metric :: %{
          name: String.t(),
          value: number(),
          unit: String.t() | nil
        }

  @doc """
  Collects metrics and returns a list of metric maps.

  Each metric should have:
    - `:name` - string identifying the metric
    - `:value` - numeric value
    - `:unit` - optional string unit (e.g., "percent", "celsius", "bytes")

  The reporter adds `:recorded_at` timestamp before sending.
  """
  @callback collect() :: [metric()]
end
