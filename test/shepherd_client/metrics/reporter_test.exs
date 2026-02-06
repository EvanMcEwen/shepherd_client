defmodule ShepherdClient.Metrics.ReporterTest do
  use ExUnit.Case

  alias ShepherdClient.Metrics.Reporter

  # These are basic unit tests. Full integration requires a running connection.

  describe "start_link/1" do
    test "starts the reporter" do
      # Reporter requires Connection to be running for full functionality,
      # but it should start without error
      assert {:ok, pid} = Reporter.start_link([])
      assert Process.alive?(pid)
      GenServer.stop(pid)
    end
  end
end
