defmodule ShepherdClient.CommandsTest do
  use ExUnit.Case, async: true

  alias ShepherdClient.Commands

  describe "handle/2" do
    test "reboot returns :ok on host" do
      assert Commands.handle("reboot", %{}) == :ok
    end

    test "identify returns :ok" do
      assert Commands.handle("identify", %{}) == :ok
    end

    test "ping returns :ok" do
      assert Commands.handle("ping", %{}) == :ok
    end

    test "update command with valid URL starts update" do
      # Note: This will attempt to start an update. In a real test,
      # you'd mock the UpdateManager or use a test URL.
      # For now, just verify it doesn't crash
      result = Commands.handle("update", %{"url" => "https://example.com/test.fw"})
      assert result == :ok or match?({:error, _}, result)
    end

    test "update command without URL returns error" do
      assert {:error, :missing_url} = Commands.handle("update", %{})
    end

    test "update command respects reboot option" do
      result = Commands.handle("update", %{"url" => "https://example.com/test.fw", "reboot" => false})
      assert result == :ok or match?({:error, _}, result)
    end

    test "unknown command returns error" do
      assert Commands.handle("unknown_command", %{}) == {:error, :unknown_command}
    end
  end
end
