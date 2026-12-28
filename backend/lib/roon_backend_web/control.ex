defmodule RoonBackendWeb.Control do
  @moduledoc "POST /api/zones/:id/control with a body like {\"control\": \"pause\"}"

  import Plug.Conn

  alias RoonBackend.Server

  def call(conn, zone_id, opts) do
    server = Keyword.get(opts, :server, Server)

    with {:ok, body, conn} <- read_body(conn),
         {:ok, %{"control" => control}} when is_binary(control) <- JSON.decode(body),
         :ok <- Server.control(server, zone_id, control) do
      send_resp(conn, 204, "")
    else
      {:error, :invalid_control} -> error(conn, 400, "invalid_control")
      {:error, :unknown_zone} -> error(conn, 404, "unknown_zone")
      {:error, :not_connected} -> error(conn, 503, "not_connected")
      {:error, :disconnected} -> error(conn, 503, "not_connected")
      {:error, :timeout} -> error(conn, 504, "timeout")
      {:error, name} when is_binary(name) -> error(conn, 502, "core_error: " <> name)
      _ -> error(conn, 400, "invalid_request")
    end
  end

  defp error(conn, status, message) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, JSON.encode!(%{error: message}))
  end
end
