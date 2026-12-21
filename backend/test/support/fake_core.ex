defmodule RoonBackend.FakeCore do
  @moduledoc """
  A minimal WebSocket server that plays the Roon core in tests.

  It reports everything to the test process, and the test can make it
  push frames or close the connection.
  """

  @behaviour WebSock

  @doc "Starts a server on a free port. Returns the port."
  def start(test_pid \\ self()) do
    pid =
      ExUnit.Callbacks.start_supervised!(
        {Bandit,
         plug: {RoonBackend.FakeCore.Router, test_pid}, port: 0, ip: :loopback, startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(pid)
    port
  end

  @impl true
  def init(test_pid) do
    send(test_pid, {:fake_core, :connected, self()})
    {:ok, test_pid}
  end

  @impl true
  def handle_in({data, [opcode: opcode]}, test_pid) do
    send(test_pid, {:fake_core, :received, {opcode, data}})
    {:ok, test_pid}
  end

  @impl true
  def handle_info({:push, frame}, state) do
    {:push, frame, state}
  end

  def handle_info(:close, state) do
    {:stop, :normal, state}
  end

  def handle_info(_other, state) do
    {:ok, state}
  end
end

defmodule RoonBackend.FakeCore.Router do
  @moduledoc false
  @behaviour Plug
  import Plug.Conn

  @impl true
  def init(test_pid) do
    test_pid
  end

  @impl true
  def call(%{request_path: "/api"} = conn, test_pid) do
    WebSockAdapter.upgrade(conn, RoonBackend.FakeCore, test_pid, [])
  end

  def call(conn, _test_pid) do
    send_resp(conn, 404, "not found")
  end
end
