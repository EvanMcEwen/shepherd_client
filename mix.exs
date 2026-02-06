defmodule ShepherdClient.MixProject do
  use Mix.Project

  def project do
    [
      app: :shepherd_client,
      version: "0.1.0",
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger, :crypto, :public_key, :os_mon]
    ]
  end

  defp deps do
    [
      {:slipstream, "~> 1.2"},
      {:jason, "~> 1.4"},
      {:x509, "~> 0.9.2"},
      {:req, "~> 0.5.17"}
    ]
  end
end
