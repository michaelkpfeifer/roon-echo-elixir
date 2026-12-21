defmodule RoonBackend.Server.SocketTest do
  use ExUnit.Case, async: true

  alias RoonBackend.FakeCore
  alias RoonBackend.Server.Socket

  defp connect_and_upgrade do
    port = FakeCore.start()
    {:ok, socket} = Socket.connect("127.0.0.1", port, "/api")

    assert_receive {:tcp, _, _} = msg
    {:ok, socket, []} = Socket.handle_event(socket, msg)
    assert_receive {:fake_core, :connected, server}

    {socket, server}
  end

  defp collect_until_closed(socket, acc \\ []) do
    assert_receive msg, 500

    case Socket.handle_event(socket, msg) do
      {:ok, socket, frames} -> collect_until_closed(socket, acc ++ frames)
      {:closed, _socket, frames} -> acc ++ frames
    end
  end

  describe "connect/3" do
    test "the upgrade response completes the handshake" do
      port = FakeCore.start()

      assert {:ok, socket} = Socket.connect("127.0.0.1", port, "/api")
      assert socket.websocket == nil

      assert_receive {:tcp, _, _} = msg
      assert {:ok, socket, []} = Socket.handle_event(socket, msg)
      assert socket.websocket != nil
    end
  end

  describe "handle_event/2" do
    test "ignores messages when there is no connection" do
      socket = %Socket{conn: nil}

      assert :ignore = Socket.handle_event(socket, {:tcp, self(), "some data"})
    end

    test "returns frames pushed by the server" do
      {socket, server} = connect_and_upgrade()

      send(server, {:push, {:binary, "hello"}})

      assert_receive {:tcp, _, _} = msg
      assert {:ok, _socket, [{:binary, "hello"}]} = Socket.handle_event(socket, msg)
    end

    test "a close frame gives {:closed, ...} with the close frame included" do
      {socket, server} = connect_and_upgrade()

      send(server, :close)

      assert_receive {:tcp, _, _} = msg
      assert {:closed, _socket, frames} = Socket.handle_event(socket, msg)
      assert [{:close, _code, _reason}] = frames
    end

    test "a refused upgrade is reported" do
      port = FakeCore.start()
      {:ok, socket} = Socket.connect("127.0.0.1", port, "/nope")

      assert_receive {:tcp, _, _} = msg
      assert {:error, {:upgrade_failed, _}, _socket, []} = Socket.handle_event(socket, msg)
    end

    test "a dropped TCP connection gives {:closed, ...}" do
      {socket, server} = connect_and_upgrade()

      Process.exit(server, :kill)

      assert_receive {:tcp_closed, _} = msg
      assert {:closed, _socket, []} = Socket.handle_event(socket, msg)
    end

    test "frames pushed just before a close are not lost" do
      {socket, server} = connect_and_upgrade()

      send(server, {:push, {:binary, "last words"}})
      send(server, :close)

      frames = collect_until_closed(socket)

      assert {:binary, "last words"} in frames
      assert Enum.any?(frames, &match?({:close, _, _}, &1))
    end
  end

  describe "send_frame/2" do
    test "sends the frame to the server" do
      {socket, _server} = connect_and_upgrade()

      assert {:ok, _socket} = Socket.send_frame(socket, {:binary, "hello"})
      assert_receive {:fake_core, :received, {:binary, "hello"}}
    end

    test "returns an error when the websocket is not initialized yet" do
      socket = %Socket{conn: :not_a_real_conn, ref: make_ref(), websocket: nil}

      assert {:error, :websocket_not_ready, ^socket} =
               Socket.send_frame(socket, {:binary, "hello"})
    end

    test "returns an error when the connection is closed" do
      {socket, _server} = connect_and_upgrade()
      {:ok, closed_conn} = Mint.HTTP.close(socket.conn)
      socket = %{socket | conn: closed_conn}

      assert {:error, _reason, _updated_socket} = Socket.send_frame(socket, {:binary, "hello"})
    end
  end
end
