defmodule ShepherdClient.Metrics.SystemCollectorTest do
  use ExUnit.Case, async: true

  alias ShepherdClient.Metrics.SystemCollector

  describe "collect/0" do
    test "returns a list" do
      assert is_list(SystemCollector.collect())
    end

    test "metrics have required fields" do
      for metric <- SystemCollector.collect() do
        assert Map.has_key?(metric, :name)
        assert Map.has_key?(metric, :value)
        assert is_binary(metric.name)
        assert is_number(metric.value)
      end
    end

    test "does not include recorded_at (reporter adds it)" do
      for metric <- SystemCollector.collect() do
        refute Map.has_key?(metric, :recorded_at)
      end
    end

    test "collects memory metrics" do
      metrics = SystemCollector.collect()
      names = Enum.map(metrics, & &1.name)

      # At least one memory metric should be present
      assert Enum.any?(names, &String.starts_with?(&1, "memory_"))
    end
  end
end
