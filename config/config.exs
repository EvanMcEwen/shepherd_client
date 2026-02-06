import Config

config :shepherd_client,
  metrics_enabled: true,
  metrics_interval_ms: 60_000,
  metrics_collectors: []
