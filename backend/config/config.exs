import Config

config :logger, :default_formatter,
  format: "$time [$level] $metadata$message\n",
  metadata: [:file, :line]

import_config "#{config_env()}.exs"
