defmodule RoonBackend.Server do
  use GenServer

  require Logger

  alias RoonBackend.Moo.Protocol
  alias RoonBackend.Server.{Backoff, Registration, Socket}
  alias RoonBackend.Zones

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @impl true
  def init(opts) do
    registration_path = Keyword.fetch!(opts, :registration_path)

    {core_id, token} =
      case Registration.load(registration_path) do
        {:ok, %{core_id: core_id, token: token}} -> {core_id, token}
        _ -> {nil, nil}
      end

    state = %{
      host: Keyword.fetch!(opts, :host),
      port: Keyword.fetch!(opts, :port),
      path: Keyword.fetch!(opts, :path),
      registration_path: registration_path,
      backoff_base: Keyword.get(opts, :backoff_base, 500),
      backoff_max: Keyword.get(opts, :backoff_max, 30_000),
      socket: nil,
      attempt: 0,
      core_id: core_id,
      token: token,
      registered?: false,
      next_request_id: 2,
      pending: %{},
      zones: Zones.new(),
      pubsub: Keyword.get(opts, :pubsub, RoonBackend.PubSub),
      request_timeout: Keyword.get(opts, :request_timeout, 5_000)
    }

    {:ok, state, {:continue, :connect}}
  end

  @impl true
  def handle_continue(:connect, state) do
    {:noreply, connect(state)}
  end

  @impl true
  def handle_info(:connect, state) do
    {:noreply, connect(state)}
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

  def handle_info({:request_timeout, id, token}, state) do
    case state.pending do
      %{^id => {kind, from, ^token}} when kind in [:control, :request] ->
        GenServer.reply(from, {:error, :timeout})
        {:noreply, %{state | pending: Map.delete(state.pending, id)}}

      _already_answered_or_stale ->
        {:noreply, state}
    end
  end

  def handle_info(other, state) do
    Logger.warning("Unexpected message: #{inspect(other)}")
    {:noreply, state}
  end

  @impl true
  def handle_call(:status, _from, state) do
    {:reply, status_of(state), state}
  end

  def handle_call(:zones, _from, state) do
    {:reply, state.zones, state}
  end

  def handle_call({:control, zone_id, control}, from, state) do
    cond do
      not Protocol.valid_control?(control) -> {:reply, {:error, :invalid_control}, state}
      status_of(state) != :registered -> {:reply, {:error, :not_connected}, state}
      not Map.has_key?(state.zones, zone_id) -> {:reply, {:error, :unknown_zone}, state}
      true -> {:noreply, send_control(state, from, zone_id, control)}
    end
  end

  def handle_call({:request, target, body}, from, state) do
    if status_of(state) == :registered do
      {:noreply, send_request(state, from, target, body)}
    else
      {:reply, {:error, :not_connected}, state}
    end
  end

  defp send_control(state, from, zone_id, control) do
    token = make_ref()

    {id, state} = track_request(state, {:control, from, token})

    Process.send_after(self(), {:request_timeout, id, token}, state.request_timeout)

    send_ws_frame(state, {:binary, Protocol.build_control_frame(id, zone_id, control)})
  end

  defp send_request(state, from, target, body) do
    token = make_ref()
    {id, state} = track_request(state, {:request, from, token})
    Process.send_after(self(), {:request_timeout, id, token}, state.request_timeout)

    send_ws_frame(state, {:binary, Protocol.build_request_frame(id, target, body)})
  end

  defp process_socket_msg(_msg, %{socket: nil} = state) do
    {:noreply, state}
  end

  defp process_socket_msg(msg, state) do
    was_connected? = not is_nil(state.socket.websocket)

    case Socket.handle_event(state.socket, msg) do
      {:ok, socket, frames} ->
        state = %{state | socket: socket}

        state =
          if not was_connected? and not is_nil(socket.websocket),
            do: send_register(%{state | attempt: 0}),
            else: state

        {:noreply, Enum.reduce(frames, state, &handle_frame/2)}

      {:closed, socket, frames} ->
        state = Enum.reduce(frames, %{state | socket: socket}, &handle_frame/2)
        Logger.warning("Connection to Roon core closed")
        {:noreply, schedule_reconnect(state)}

      {:error, reason, socket, frames} ->
        state = Enum.reduce(frames, %{state | socket: socket}, &handle_frame/2)
        Logger.error("Socket error: #{inspect(reason)}")
        Socket.close(state.socket)
        {:noreply, schedule_reconnect(state)}

      :ignore ->
        Logger.warning("Socket ignored message: #{inspect(msg)}")
        {:noreply, state}
    end
  end

  defp handle_socket_msg(msg, state) do
    {:noreply, new_state} = process_socket_msg(msg, state)
    publish_changes(state, new_state)
    {:noreply, new_state}
  end

  defp publish_changes(old, new) do
    if status_of(old) != status_of(new) do
      broadcast(new, "status", {:status, status_of(new)})
    end

    if old.zones != new.zones do
      broadcast(new, "zones", {:zones, new.zones})
    end
  end

  defp broadcast(state, topic, message) do
    Phoenix.PubSub.broadcast(state.pubsub, topic, message)
  end

  defp handle_frame({:binary, payload}, state) do
    case Protocol.classify_frame(payload) do
      {:ping, request_id} ->
        send_ws_frame(state, {:binary, Protocol.build_ping_reply_frame(request_id)})

      {:registered, %{"core_id" => core_id, "token" => token}} ->
        Logger.info("Registered, core ID: #{core_id}")
        handle_registered(state, core_id, token)

      {:response, id, verb, name, body} ->
        handle_response(state, id, Map.get(state.pending, id), verb, name, body)

      {:other, _map} ->
        Logger.warning("MOO/1 frame unexpected, payload: #{inspect(payload)}")
        state

      {:moo_decode_error, reason} ->
        "MOO/1 decoding error: reason: #{inspect(reason)}, " <>
          "#{byte_size(payload)} bytes: #{inspect(payload, limit: 300, printable_limit: 300)}"

        state

      {:json_decode_error, reason} ->
        Logger.error("JSON decoding error, reason: #{inspect(reason)}")
        state
    end
  end

  defp handle_frame({:close, code, reason}, state) do
    Logger.warning("Closed connection, reason: #{inspect(reason)} (#{code})")
    state
  end

  defp handle_frame(frame, state) do
    Logger.warning("Unexpected frame: #{inspect(frame)}")
    state
  end

  defp connect(state) do
    case Socket.connect(state.host, state.port, state.path) do
      {:ok, socket} ->
        %{state | socket: socket}

      {:error, reason} ->
        Logger.warning("Reconnect to Roon core failed, reason: #{inspect(reason)}")
        schedule_reconnect(state)
    end
  end

  defp schedule_reconnect(state) do
    fail_pending(state.pending, :disconnected)

    delay =
      state.attempt
      |> Backoff.delay(state.backoff_base, state.backoff_max)
      |> Backoff.jitter()

    Logger.info("Reconnecting to Roon core in #{delay} ms (attempt #{state.attempt + 1})")
    Process.send_after(self(), :connect, delay)

    %{
      state
      | socket: nil,
        registered?: false,
        attempt: state.attempt + 1,
        next_request_id: 2,
        pending: %{},
        zones: Zones.new()
    }
  end

  defp fail_pending(pending, reason) do
    for {_id, {kind, from, _token}} <- pending, kind in [:control, :request] do
      GenServer.reply(from, {:error, reason})
    end

    :ok
  end

  defp handle_registered(state, core_id, token) do
    state =
      if state.core_id != core_id or state.token != token do
        case Registration.persist(state.registration_path, core_id, token) do
          :ok -> :ok
          {:error, reason} -> Logger.error("Registration error, reason: #{inspect(reason)}")
        end

        %{state | core_id: core_id, token: token}
      else
        state
      end

    state = %{state | registered?: true}

    subscribe_zones(state)
  end

  defp handle_response(state, _id, :subscribe_zones, "CONTINUE", name, body)
       when name in ["Subscribed", "Changed"] and is_map(body) do
    %{state | zones: Zones.apply_event(state.zones, name, body)}
  end

  defp handle_response(state, id, nil, verb, name, _body) do
    Logger.warning("Response for unknown request #{id}: #{verb} #{name}")
    state
  end

  defp handle_response(state, id, {:control, from, _token}, "COMPLETE", name, _body) do
    GenServer.reply(
      from,
      if name == "Success" do
        :ok
      else
        {:error, name}
      end
    )

    %{state | pending: Map.delete(state.pending, id)}
  end

  defp handle_response(state, id, {:request, from, _token}, verb, name, body) do
    GenServer.reply(from, {:ok, verb, name, body})

    if verb == "COMPLETE" do
      %{state | pending: Map.delete(state.pending, id)}
    else
      state
    end
  end

  defp handle_response(state, id, kind, verb, name, body) do
    Logger.warning("Unexpected #{verb} #{name} for #{inspect(kind)}: #{inspect(body)}")

    if verb == "COMPLETE", do: %{state | pending: Map.delete(state.pending, id)}, else: state
  end

  defp track_request(state, kind) do
    id = Integer.to_string(state.next_request_id)

    state = %{
      state
      | next_request_id: state.next_request_id + 1,
        pending: Map.put(state.pending, id, kind)
    }

    {id, state}
  end

  defp subscribe_zones(state) do
    if :subscribe_zones in Map.values(state.pending) do
      state
    else
      {id, state} = track_request(state, :subscribe_zones)
      send_ws_frame(state, {:binary, Protocol.build_subscribe_zones_frame(id, "zones")})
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
        Logger.warning("WebSocket send failure, reason: #{inspect(reason)}")
        %{state | socket: socket}
    end
  end

  def status(server \\ __MODULE__) do
    GenServer.call(server, :status)
  end

  def zones(server \\ __MODULE__) do
    GenServer.call(server, :zones)
  end

  defp status_of(%{socket: nil}) do
    :disconnected
  end

  defp status_of(%{socket: %{websocket: nil}}) do
    :disconnected
  end

  defp status_of(%{registered?: true}) do
    :registered
  end

  defp status_of(_state) do
    :connected
  end

  def control(server \\ __MODULE__, zone_id, control) do
    GenServer.call(server, {:control, zone_id, control}, :infinity)
  end

  def request(server \\ __MODULE__, target, body) do
    GenServer.call(server, {:request, target, body}, :infinity)
  end
end
