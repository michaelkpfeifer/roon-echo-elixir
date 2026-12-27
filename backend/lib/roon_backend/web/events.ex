defmodule RoonBackend.Web.Events do
  @moduledoc """
  Server-Sent Events: a snapshot of status and zones, then live updates.
  """

  import Plug.Conn

  alias RoonBackend.Server

  @keepalive_ms 15_000

  def stream(conn, opts) do
    server = Keyword.get(opts, :server, Server)
    pubsub = Keyword.get(opts, :pubsub, RoonBackend.PubSub)

    # Subscribe first, then read the state: no change can slip in between.
    :ok = Phoenix.PubSub.subscribe(pubsub, "status")
    :ok = Phoenix.PubSub.subscribe(pubsub, "zones")

    conn =
      conn
      |> put_resp_header("content-type", "text/event-stream")
      |> put_resp_header("cache-control", "no-cache")
      |> put_resp_header("x-accel-buffering", "no")
      |> send_chunked(200)

    with {:ok, conn} <-
           send_event(conn, "status", %{status: Atom.to_string(Server.status(server))}),
         {:ok, conn} <- send_event(conn, "zones", %{zones: Map.values(Server.zones(server))}) do
      loop(conn)
    else
      {:error, _reason} -> conn
    end
  end

  defp loop(conn) do
    receive do
      {:status, status} ->
        conn |> send_event("status", %{status: Atom.to_string(status)}) |> continue(conn)

      {:zones, zones} ->
        conn |> send_event("zones", %{zones: Map.values(zones)}) |> continue(conn)
    after
      @keepalive_ms ->
        conn |> chunk(": keepalive\n\n") |> continue(conn)
    end
  end

  defp continue({:ok, conn}, _old_conn) do
    loop(conn)
  end

  defp continue({:error, _reason}, conn) do
    conn
  end

  defp send_event(conn, event, data) do
    chunk(conn, "event: #{event}\ndata: #{JSON.encode!(data)}\n\n")
  end
end
