defmodule RoonBackend.Server.Registration do
  @moduledoc """
  Reads and writes Roon core registration data.
  """

  @type registration_path :: Path.t()
  @type core_id :: String.t()
  @type token :: String.t()

  @spec persist(registration_path(), core_id(), token()) :: :ok | {:error, File.posix()}
  def persist(registration_path, core_id, token) when is_binary(core_id) and is_binary(token) do
    json = JSON.encode_to_iodata!(%{coreId: core_id, token: token})

    with :ok <- File.mkdir_p(Path.dirname(registration_path)) do
      File.write(registration_path, json)
    end
  end

  def load(registration_path) do
    case File.read(registration_path) do
      {:ok, json} -> decode(json)
      {:error, :enoent} -> {:error, :not_found}
      {:error, reason} -> {:error, {:read_failed, reason}}
    end
  end

  defp decode(json) do
    case JSON.decode(json) do
      {:ok, %{"coreId" => core_id, "token" => token}}
      when is_binary(core_id) and is_binary(token) ->
        {:ok, %{core_id: core_id, token: token}}

      {:ok, _other} ->
        {:error, :invalid_format}

      {:error, reason} ->
        {:error, {:invalid_json, reason}}
    end
  end
end
