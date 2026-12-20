defmodule RoonBackend.Server do
  use GenServer

  require Logger

  alias RoonBackend.Moo.Protocol
  alias RoonBackend.Server.{Registration, Socket}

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
    registration_path = Keyword.fetch!(opts, :registration_path)

    {:ok, socket} = Socket.connect(host, port, path)

    state = %{
      socket: socket,
      core_id: core_id,
      token: token,
      registered?: false,
      registration_path: registration_path
    }

    {:ok, state}
  end

  @impl true
  def handle_info({:tcp, _socket, _data} = msg, state) do
    handle_socket_msg(msg, state)
  end

  def handle_info({:tcp_closed, _socket} = msg, state) do
    handle_socket_msg(msg, state)
  end

  def handle_info({:tcp_error, _socket, _reason} = msg, state) do
    handle_socket_msg(msg, state)
  end

  def handle_info(other, state) do
    Logger.warning("Unexpected message from Roon core received: #{other}")

    {:noreply, state}
  end

  defp handle_socket_msg(msg, state) do
    was_connected? = not is_nil(state.socket.websocket)

    case Socket.handle_event(state.socket, msg) do
      {:ok, socket, frames} ->
        state = %{state | socket: socket}
        just_upgraded? = not was_connected? and not is_nil(socket.websocket)

        state =
          if just_upgraded? do
            send_register(%{state | registered?: false})
          else
            state
          end

        {:noreply, Enum.reduce(frames, state, &handle_frame/2)}

      {:closed, socket} ->
        {:stop, :normal, %{state | socket: socket, registered?: false}}

      {:error, {:upgrade_failed, reason}, socket} ->
        Logger.critical("Upgrading WebSocket failed: #{reason}")

        {:stop, {:shutdown, reason}, %{state | socket: socket}}

      {:error, reason, socket} ->
        Logger.error("Roon core returned an error: #{reason}")

        {:noreply, %{state | socket: socket}}

      :ignore ->
        {:noreply, state}
    end
  end

  defp handle_frame({:binary, payload}, state) do
    case Protocol.classify_frame(payload) do
      {:ping, request_id} ->
        send_ws_frame(state, {:binary, Protocol.build_ping_reply_frame(request_id)})

      {:registered, %{"core_id" => core_id, "token" => token}} ->
        Logger.info("Received registration data: #{payload}")

        maybe_persist_registration(state, core_id, token)

      {:other, _map} ->
        Logger.warning("Received unexpected MOO/1 frame: #{payload}")

        state

      {:moo_decode_error, reason} ->
        Logger.error("Failed to decode Roon core MOO/1 message: #{reason}")

        state

      {:json_decode_error, reason} ->
        Logger.error("Failed to decode JSON payload in MOO/1 message: #{reason}")

        state
    end
  end

  defp handle_frame({:close, code, reason}, state) do
    Logger.critical("Roon core terminated connection: #{reason}, (#{code})")

    %{state | registered?: false, socket: %{state.socket | websocket: nil}}
  end

  defp handle_frame(frame, state) do
    Logger.warning("Unexpected frame from Roon core received: #{frame}")

    state
  end

  defp maybe_persist_registration(state, core_id, token) do
    if state.core_id != core_id or state.token != token do
      Registration.persist(state.registration_path, core_id, token)
      %{state | core_id: core_id, token: token, registered?: true}
    else
      state
    end
  end

  defp send_register(state) do
    frame = Protocol.build_register_frame(state.token)
    send_ws_frame(state, {:binary, frame})
  end

  defp send_ws_frame(state, frame) do
    case Socket.send_frame(state.socket, frame) do
      {:ok, socket} ->
        %{state | socket: socket}

      {:error, reason, socket} ->
        Logger.critical("Failed to send WebSocket frame: #{reason}")

        %{state | socket: socket}
    end
  end
end
