defmodule RoonBackend.Server.SocketTest do
  use ExUnit.Case, async: true

  alias RoonBackend.Server.Socket

  describe "handle_event/2" do
    test "ignores messages when there is no connection" do
      socket = %Socket{conn: nil}

      assert :ignore = Socket.handle_event(socket, {:tcp, self(), "some data"})
    end
  end

  describe "send_frame/2" do
    test "returns an error when the websocket is not initialized yet" do
      socket = %Socket{conn: :not_a_real_conn, ref: make_ref(), websocket: nil}

      assert {:error, :websocket_not_ready, ^socket} =
               Socket.send_frame(socket, {:binary, "hello"})
    end
  end
end
