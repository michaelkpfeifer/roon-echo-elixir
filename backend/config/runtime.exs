import Config

if config_env() != :test do
  config_path = System.get_env("ROON_CONFIG_PATH", "config/config.json")
  registration_path = System.get_env("ROON_REGISTRATION_PATH", "config/registration.json")

  settings =
    with {:ok, raw} <- File.read(config_path),
         {:ok, %{"host" => host, "port" => port, "path" => path}} <- JSON.decode(raw) do
      [host: host, port: port, path: path]
    else
      error -> raise "cannot load #{config_path} (needs host, port, path): #{inspect(error)}"
    end

  config :roon_backend,
         RoonBackend.Server,
         Keyword.put(settings, :registration_path, registration_path)

  config :roon_backend, :web, port: String.to_integer(System.get_env("PORT", "4000"))
end
