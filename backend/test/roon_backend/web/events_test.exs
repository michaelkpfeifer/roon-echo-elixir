defmodule RoonBackend.Web.EventsTest do
  use ExUnit.Case, async: true

  @moduletag :tmp_dir
  @moduletag :capture_log

  alias RoonBackend.Server
  alias RoonBackend.Web.Router

  defp open_stream(port) do
    {:ok, conn} = Mint.HTTP.connect(:http, "127.0.0.1", port)
    {:ok, conn, ref} = Mint.HTTP.request(conn, "GET", "/api/events", [], nil)
    {conn, ref}
  end

  defp read_events(conn, ref, count, buffer \\ "", events \\ []) do
    {blocks, rest} = split_blocks(buffer)
    events = events ++ Enum.flat_map(blocks, &parse_event/1)

    if length(events) >= count do
      {conn, events}
    else
      assert_receive msg, 1_000
      {:ok, conn, responses} = Mint.HTTP.stream(conn, msg)
      data = for {:data, ^ref, chunk} <- responses, into: "", do: chunk
      read_events(conn, ref, count, rest <> data, events)
    end
  end

  defp split_blocks(buffer) do
    {complete, [rest]} = buffer |> String.split("\n\n") |> Enum.split(-1)
    {complete, rest}
  end

  defp parse_event(block) do
    lines = String.split(block, "\n")

    event =
      Enum.find_value(lines, fn
        "event: " <> name -> name
        _ -> nil
      end)

    data =
      Enum.find_value(lines, fn
        "data: " <> json -> JSON.decode!(json)
        _ -> nil
      end)

    if event, do: [{event, data}], else: []
  end

  defp unused_port do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listen)
    :gen_tcp.close(listen)
    port
  end

  setup %{tmp_dir: tmp_dir} do
    pubsub = :"pubsub_#{System.unique_integer([:positive])}"
    start_supervised!({Phoenix.PubSub, name: pubsub})

    server =
      start_supervised!(
        Supervisor.child_spec(
          {Server,
           host: "127.0.0.1",
           port: unused_port(),
           path: "/api",
           registration_path: Path.join(tmp_dir, "registration.json"),
           name: nil,
           pubsub: pubsub,
           backoff_base: 10,
           backoff_max: 50},
          restart: :temporary
        )
      )

    web =
      start_supervised!(
        {Bandit,
         plug: {Router, server: server, pubsub: pubsub},
         port: 0,
         ip: :loopback,
         startup_log: false,
         thousand_island_options: [shutdown_timeout: 100]}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(web)
    %{port: port, pubsub: pubsub}
  end

  test "responds with an event stream", %{port: port} do
    {conn, ref} = open_stream(port)

    assert_receive {:tcp, _, _} = msg, 1_000
    {:ok, _conn, responses} = Mint.HTTP.stream(conn, msg)

    assert {:status, ^ref, 200} = List.keyfind(responses, :status, 0)
    {:headers, ^ref, headers} = List.keyfind(responses, :headers, 0)
    assert {"content-type", "text/event-stream" <> _} = List.keyfind(headers, "content-type", 0)
  end

  test "sends the status and zones snapshot first", %{port: port} do
    {conn, ref} = open_stream(port)

    {_conn, events} = read_events(conn, ref, 2)

    assert events == [
             {"status", %{"status" => "disconnected"}},
             {"zones", %{"zones" => []}}
           ]
  end

  test "forwards later changes", %{port: port, pubsub: pubsub} do
    {conn, ref} = open_stream(port)
    {conn, _snapshot} = read_events(conn, ref, 2)

    # the snapshot arrived, so the stream is subscribed
    zone = %{"zone_id" => "z1", "state" => "playing"}
    Phoenix.PubSub.broadcast(pubsub, "zones", {:zones, %{"z1" => zone}})
    Phoenix.PubSub.broadcast(pubsub, "status", {:status, :registered})

    {_conn, events} = read_events(conn, ref, 2)

    assert {"zones", %{"zones" => [zone]}} in events
    assert {"status", %{"status" => "registered"}} in events
  end

  test "unknown paths are a 404", %{port: port} do
    {:ok, conn} = Mint.HTTP.connect(:http, "127.0.0.1", port)
    {:ok, conn, ref} = Mint.HTTP.request(conn, "GET", "/nope", [], nil)

    assert_receive {:tcp, _, _} = msg, 1_000
    {:ok, _conn, responses} = Mint.HTTP.stream(conn, msg)
    assert {:status, ^ref, 404} = List.keyfind(responses, :status, 0)
  end
end
