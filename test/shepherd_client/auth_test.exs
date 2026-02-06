defmodule ShepherdClient.AuthTest do
  use ExUnit.Case, async: true

  alias ShepherdClient.Auth

  describe "device_serial/0" do
    test "returns system serial (hostname-based on host)" do
      serial = Auth.device_serial()
      assert String.starts_with?(serial, "host-")
    end
  end

  describe "build_auth_params/0" do
    setup do
      # Create temporary test certificates
      tmp_dir = System.tmp_dir!()
      cert_dir = Path.join(tmp_dir, "shepherd_client_test_#{:rand.uniform(100_000)}")
      File.mkdir_p!(cert_dir)

      # Generate test key and cert
      private_key = X509.PrivateKey.new_ec(:secp256r1)

      certificate =
        X509.Certificate.self_signed(
          private_key,
          "/CN=TEST-DEVICE",
          validity: 1
        )

      cert_der_path = Path.join(cert_dir, "device_cert.der")
      key_path = Path.join(cert_dir, "device_key.pem")

      File.write!(cert_der_path, X509.Certificate.to_der(certificate))
      File.write!(key_path, X509.PrivateKey.to_pem(private_key))

      Application.put_env(:shepherd_client, :cert_path, cert_der_path)
      Application.put_env(:shepherd_client, :key_path, key_path)

      on_exit(fn ->
        Application.delete_env(:shepherd_client, :cert_path)
        Application.delete_env(:shepherd_client, :key_path)
        File.rm_rf!(cert_dir)
      end)

      :ok
    end

    test "returns map with required keys" do
      params = Auth.build_auth_params()

      assert is_map(params)
      assert Map.has_key?(params, "serial")
      assert Map.has_key?(params, "timestamp")
      assert Map.has_key?(params, "signature")
      assert Map.has_key?(params, "cert")
    end

    test "serial matches system value (hostname-based on host)" do
      params = Auth.build_auth_params()
      assert String.starts_with?(params["serial"], "host-")
    end

    test "timestamp is recent" do
      params = Auth.build_auth_params()
      now = System.system_time(:second)

      assert is_integer(params["timestamp"])
      assert abs(params["timestamp"] - now) < 2
    end

    test "signature is base64 encoded" do
      params = Auth.build_auth_params()

      assert is_binary(params["signature"])
      assert {:ok, _} = Base.decode64(params["signature"])
    end

    test "cert is base64 encoded DER" do
      params = Auth.build_auth_params()

      assert is_binary(params["cert"])
      {:ok, der} = Base.decode64(params["cert"])
      assert {:ok, _} = X509.Certificate.from_der(der)
    end
  end
end
