defmodule RoonBackend.Server.Registration do
  @type registration_path :: String.t()
  @type core_id :: String.t()
  @type token :: String.t()

  @spec persist(registration_path, core_id(), token()) :: :ok | {:error, File.posix()}
  def persist(registration_path, core_id, token) when is_binary(core_id) and is_binary(token) do
    json = JSON.encode_to_iodata!(%{coreId: core_id, token: token})

    with :ok <- File.mkdir_p(Path.dirname(registration_path)) do
      File.write(registration_path, json)
    end
  end
end
