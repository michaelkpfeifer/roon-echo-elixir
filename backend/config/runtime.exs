import Config

config_path = "config/config.json"
registration_path = "config/registration.json"

config =
  %{"host" => host, "port" => port, "path" => path} =
  case File.read(config_path) do
    {:ok, raw} ->
      case JSON.decode(raw) do
        {:ok, map} when is_map(map) -> map
        _ -> %{}
      end

    {:error, _} ->
      %{}
  end

registration =
  %{"coreId" => core_id, "token" => token} =
  case File.read(registration_path) do
    {:ok, raw} ->
      case JSON.decode(raw) do
        {:ok, map} when is_map(map) -> map
        _ -> %{"coreId" => nil, "token" => nil}
      end

    {:error, _} ->
      %{"coreId" => nil, "token" => nil}
  end

config :roon_backend, RoonBackend.Server,
  host: host,
  port: port,
  path: path,
  core_id: core_id,
  token: token,
  registration_path: registration_path

config :roon_backend, RoonBackend.Server.Registration, registration_path: registration_path
