defmodule RoonBackend.Web.Router do
  @moduledoc false
  @behaviour Plug
  import Plug.Conn

  @impl true
  def init(opts) do
    opts
  end

  @impl true
  def call(%{method: "GET", path_info: ["api", "events"]} = conn, opts) do
    RoonBackend.Web.Events.stream(conn, opts)
  end

  def call(conn, _opts), do: send_resp(conn, 404, "not found")
end
