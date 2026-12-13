defmodule RoonBackend.Server do
  use GenServer

  alias RoonBackend.Moo.Protocol
  alias RoonBackend.Server.Registration

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(opts) do
    host = Keyword.fetch!(opts, :host)
    port = Keyword.fetch!(opts, :port)
    path = Keyword.fetch!(opts, :path)
    core_id = Keyword.fetch!(opts, :core_id)
    token = Keyword.fetch!(opts, :token)

    {:ok, conn} = Mint.HTTP.connect(:http, host, port, protocols: [:http1])
    {:ok, conn, ref} = Mint.WebSocket.upgrade(:ws, conn, path, [])

    state = %{
      conn: conn,
      ref: ref,
      core_id: core_id,
      token: token,
      registered?: false,
      status: nil,
      upgrade_headers: [],
      websocket: nil,
      stop?: false
    }

    {:ok, state}
  end

  @impl true
  def handle_info({:tcp, _socket, _data} = msg, state) do
    handle_net(msg, state)
  end

  def handle_info({:tcp_closed, _socket} = msg, state) do
    handle_net(msg, state)
  end

  def handle_info({:tcp_error, _socket, _reason} = msg, state) do
    handle_net(msg, state)
  end

  def handle_info(other, state) do
    IO.inspect(other, label: "*** Unexpected Roon core message")
    {:noreply, state}
  end

  defp handle_net(msg, state) do
    case Mint.WebSocket.stream(state.conn, msg) do
      {:ok, conn, responses} ->
        state = %{state | conn: conn}
        next_state = Enum.reduce(responses, state, &handle_response/2)

        if next_state.stop? do
          {:stop, :normal, next_state}
        else
          {:noreply, next_state}
        end

      {:error, _conn, reason, _responses} ->
        IO.inspect(reason, label: "*** Roon core socket error")
        {:noreply, state}

      :unknown ->
        {:noreply, state}
    end
  end

  defp handle_response({:done, ref}, %{ref: ref} = state) do
    status = state.status || 101

    case Mint.WebSocket.new(state.conn, ref, status, state.upgrade_headers) do
      {:ok, conn, websocket} ->
        state = %{state | conn: conn, websocket: websocket, registered?: false}
        send_register(state)

      {:error, _conn, reason} ->
        IO.inspect(reason, label: "*** Websocket upgrade error")
        %{state | stop?: true}
    end
  end

  defp handle_response({:headers, ref, headers}, %{ref: ref} = state) do
    %{state | upgrade_headers: headers}
  end

  defp handle_response({:status, ref, _status}, %{ref: ref} = state) do
    state
  end

  defp handle_response({:data, ref, data}, %{ref: ref, websocket: ws} = state)
       when not is_nil(ws) do
    case Mint.WebSocket.decode(ws, data) do
      {:ok, ws, frames} ->
        state = %{state | websocket: ws}
        Enum.reduce(frames, state, &handle_frame/2)

      {:error, _ws, reason} ->
        IO.inspect(reason, label: "*** Websocket frames decode error")
        state
    end
  end

  defp handle_response(_other, state) do
    state
  end

  defp handle_frame({:binary, payload}, state) do
    classification = Protocol.classify_frame(payload)

    case classification do
      {:ping, request_id} ->
        send_ws_frame(state, {:binary, Protocol.build_ping_reply_frame(request_id)})

      {:registration_data, %{"core_id" => core_id, "token" => token}} ->
        if state.core_id != core_id or state.token != token do
          Registration.persist(core_id, token)
          %{state | core_id: core_id, token: token}
        else
          state
        end

      :registered ->
        %{state | registered?: true}

      {:other, _map} ->
        state

      {:moo_decode_error, reason} ->
        IO.inspect(reason, label: "*** Roon core MOO/1 decode error")
        state

      {:json_decode_error, reason} ->
        IO.inspect(reason, label: "*** Roon core JavaScript decode error")
        state
    end
  end

  defp handle_frame({:close, code, reason}, state) do
    IO.inspect({code, reason}, label: "*** Roon core connection termination")
    %{state | registered?: false, websocket: nil}
  end

  defp handle_frame(_frame, state) do
    IO.inspect(frame, label: "*** Unexpected Roon core websocket frame")
    state
  end

  defp send_register(state) do
    frame = Protocol.build_register_frame(state.token)
    send_ws_frame(state, {:binary, frame})
  end

  defp send_ws_frame(%{conn: conn, ref: ref, websocket: ws} = state, frame) when not is_nil(ws) do
    {:ok, ws, data} = Mint.WebSocket.encode(ws, frame)

    case Mint.WebSocket.stream_request_body(conn, ref, data) do
      {:ok, conn} ->
        %{state | conn: conn, websocket: ws}

      {:error, conn, reason} ->
        IO.inspect(reason, label: "*** Websocket stream request body error")
        %{state | conn: conn, websocket: ws}
    end
  end

  defp send_ws_frame(state, _frame) do
    state
  end
end
