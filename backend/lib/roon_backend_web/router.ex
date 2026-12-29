defmodule RoonBackendWeb.Router do
  @moduledoc false
  @behaviour Plug
  import Plug.Conn

  @impl true
  def init(opts) do
    opts
  end

  @impl true
  def call(%{method: "GET", path_info: ["api", "events"]} = conn, opts) do
    RoonBackendWeb.Events.stream(conn, opts)
  end

  def call(%{method: "POST", path_info: ["api", "zones", zone_id, "control"]} = conn, opts) do
    RoonBackendWeb.Control.call(conn, zone_id, opts)
  end

  def call(conn, _opts), do: send_resp(conn, 404, "not found")
end
