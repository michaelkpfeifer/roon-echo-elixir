defmodule RoonBackend.Server.Registration do
  @type core_id :: String.t()
  @type token :: String.t()

  @spec persist(core_id(), token()) :: :ok | {:error, File.posix()}
  def persist(core_id, token) when is_binary(core_id) and is_binary(token) do
    path = registration_path()
    json = JSON.encode_to_iodata!(%{coreId: core_id, token: token})

    with :ok <- File.mkdir_p(Path.dirname(path)) do
      File.write(path, json)
    end
  end

  defp registration_path do
    :roon_backend
    |> Application.get_env(__MODULE__, [])
    |> Keyword.fetch!(:registration_path)
  end
end
