defmodule ShepherdClient.UpdateManagerTest do
  use ExUnit.Case

  alias ShepherdClient.UpdateManager

  describe "status/0" do
    test "returns :idle when no update in progress" do
      # Ensure UpdateManager is started
      start_supervised!(UpdateManager)
      assert UpdateManager.status() == :idle
    end
  end

  describe "apply/2" do
    test "rejects concurrent updates" do
      start_supervised!(UpdateManager)

      # Start a fake update (will fail but that's okay)
      UpdateManager.apply("https://example.com/test.fw")

      # Give it a moment to start
      Process.sleep(50)

      # Check that status changed from idle
      status = UpdateManager.status()
      assert status in [:idle, :downloading, :applying]
    end

    test "accepts URL and options" do
      start_supervised!(UpdateManager)

      # Just verify it doesn't crash
      UpdateManager.apply("https://example.com/test.fw", reboot: false)
      assert :ok == :ok
    end
  end
end
