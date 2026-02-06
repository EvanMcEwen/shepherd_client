defmodule ShepherdClient.SystemTest do
  use ExUnit.Case, async: true

  alias ShepherdClient.System

  describe "serial_number/0" do
    test "returns hostname-based serial on host" do
      serial = System.serial_number()
      assert String.starts_with?(serial, "host-")
    end
  end

  describe "firmware_version/0" do
    test "returns host version on host" do
      assert System.firmware_version() == "0.0.0-host"
    end
  end

  describe "firmware_target/0" do
    test "returns host on host" do
      assert System.firmware_target() == "host"
    end
  end

  describe "uptime_seconds/0" do
    test "returns positive integer" do
      uptime = System.uptime_seconds()
      assert is_integer(uptime)
      assert uptime >= 0
    end
  end

  describe "reboot/0" do
    test "returns :ok on host without rebooting" do
      assert System.reboot() == :ok
    end
  end
end
