defmodule RoonBackend.ServerTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  @moduletag :tmp_dir
  @moduletag :capture_log

  alias RoonBackend.{FakeCore, Server}
  alias RoonBackend.Moo.Codec
  alias RoonBackend.Server.Registration

  defp start_server(ctx, extra_opts \\ []) do
    opts =
      [
        host: "127.0.0.1",
        port: ctx.port,
        path: "/api",
        registration_path: ctx.registration_path,
        name: nil,
        backoff_base: 10,
        backoff_max: 50,
        pubsub: ctx.pubsub
      ]
      |> Keyword.merge(extra_opts)

    start_supervised!(Supervisor.child_spec({Server, opts}, restart: :temporary))
  end

  defp await_register do
    assert_receive {:fake_core, :connected, core}, 500
    assert_receive {:fake_core, :received, {:binary, register}}, 500
    {core, register}
  end

  defp registered_frame(core_id, token) do
    body = JSON.encode!(%{"core_id" => core_id, "token" => token})

    {:binary,
     "MOO/1 CONTINUE Registered\nContent-Type: application/json\nRequest-Id: 1\n" <>
       "Content-Length: #{byte_size(body)}\n\n" <> body}
  end

  defp zones_frame(name, body) do
    json = JSON.encode!(body)

    {:binary,
     "MOO/1 CONTINUE #{name}\nContent-Type: application/json\nRequest-Id: 2\n" <>
       "Content-Length: #{byte_size(json)}\n\n" <> json}
  end

  defp complete_frame(id, name) do
    {:binary, "MOO/1 COMPLETE #{name}\nRequest-Id: #{id}\n\n"}
  end

  defp eventually(fun, attempts \\ 50) do
    cond do
      fun.() -> :ok
      attempts == 0 -> flunk("condition was not met in time")
      true -> Process.sleep(10) && eventually(fun, attempts - 1)
    end
  end

  defp unused_port do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listen)
    :gen_tcp.close(listen)
    port
  end

  defp registered_server(ctx, extra_opts \\ []) do
    server = start_server(ctx, extra_opts)
    {core, _register} = await_register()
    send(core, {:push, registered_frame("core-1", "token-1")})
    assert_receive {:fake_core, :received, {:binary, _subscribe}}, 500
    send(core, {:push, zones_frame("Subscribed", %{"zones" => [%{"zone_id" => "z1"}]})})
    eventually(fn -> Map.has_key?(Server.zones(server), "z1") end)
    {server, core}
  end

  setup %{tmp_dir: tmp_dir} do
    pubsub = :"pubsub_#{System.unique_integer([:positive])}"
    start_supervised!({Phoenix.PubSub, name: pubsub})

    %{
      port: FakeCore.start(),
      registration_path: Path.join(tmp_dir, "registration.json"),
      pubsub: pubsub
    }
  end

  describe "registration" do
    test "a first start without a registratoin file registers without a token", ctx do
      server = start_server(ctx)

      {_core, register} = await_register()

      assert {:ok, %{target: "com.roonlabs.registry:1/register", body: body}} =
               Codec.decode(register)

      refute Map.has_key?(JSON.decode!(body), "token")
      assert :sys.get_state(server).registered? == false
    end

    test "a saved token is sent with the register request", ctx do
      :ok = Registration.persist(ctx.registration_path, "core-1", "saved-token")
      start_server(ctx)

      {_core, register} = await_register()
      assert {:ok, %{body: body}} = Codec.decode(register)
      assert JSON.decode!(body)["token"] == "saved-token"
    end

    test "Registered sets registered? and persists the new token", ctx do
      server = start_server(ctx)
      {core, _register} = await_register()

      send(core, {:push, registered_frame("core-1", "new-token")})

      eventually(fn -> :sys.get_state(server).registered? end)

      assert {:ok, %{core_id: "core-1", token: "new-token"}} =
               Registration.load(ctx.registration_path)
    end

    test "Registered with an unchanged token still sets registered?", ctx do
      :ok = Registration.persist(ctx.registration_path, "core-1", "same-token")

      server = start_server(ctx)
      {core, _register} = await_register()

      send(core, {:push, registered_frame("core-1", "same-token")})

      eventually(fn -> :sys.get_state(server).registered? end)
    end
  end

  describe "connection" do
    test "a ping is answered with the same Request-Id", ctx do
      start_server(ctx)
      {core, _register} = await_register()

      send(
        core,
        {:push,
         {:binary, "MOO/1 REQUEST com.roonlabs.ping:1/ping\nLogging: quiet\nRequest-Id: 2\n\n"}}
      )

      assert_receive {:fake_core, :received, {:binary, reply}}, 500

      assert {:ok, %{verb: "COMPLETE", target: "Success", headers: %{"request-id" => "2"}}} =
               Codec.decode(reply)
    end
  end

  describe "zones" do
    test "subscribes after Registered and stores the snapshot", ctx do
      server = start_server(ctx)
      {core, _register} = await_register()

      send(core, {:push, registered_frame("core-1", "token-1")})
      assert_receive {:fake_core, :received, {:binary, subscribe}}, 500

      assert {:ok,
              %{
                target: "com.roonlabs.transport:2/subscribe_zones",
                headers: %{"request-id" => "2"}
              }} = Codec.decode(subscribe)

      send(
        core,
        {:push,
         zones_frame("Subscribed", %{"zones" => [%{"zone_id" => "z1", "state" => "stopped"}]})}
      )

      eventually(fn -> Map.has_key?(:sys.get_state(server).zones, "z1") end)
    end

    test "a Changed event updates the stored zones", ctx do
      server = start_server(ctx)
      {core, _register} = await_register()
      send(core, {:push, registered_frame("core-1", "token-1")})
      assert_receive {:fake_core, :received, {:binary, _subscribe}}, 500

      send(
        core,
        {:push,
         zones_frame("Subscribed", %{"zones" => [%{"zone_id" => "z1", "state" => "stopped"}]})}
      )

      send(
        core,
        {:push,
         zones_frame("Changed", %{"zones_changed" => [%{"zone_id" => "z1", "state" => "playing"}]})}
      )

      eventually(fn -> :sys.get_state(server).zones["z1"]["state"] == "playing" end)
    end

    test "a second Registered does not subscribe again", ctx do
      start_server(ctx)
      {core, _register} = await_register()

      send(core, {:push, registered_frame("core-1", "token-1")})
      assert_receive {:fake_core, :received, {:binary, _subscribe}}, 500

      send(core, {:push, registered_frame("core-1", "token-1")})
      send(core, {:push, {:binary, "MOO/1 REQUEST com.roonlabs.ping:1/ping\nRequest-Id: 9\n\n"}})

      assert_receive {:fake_core, :received, {:binary, reply}}, 500
      assert {:ok, %{verb: "COMPLETE", headers: %{"request-id" => "9"}}} = Codec.decode(reply)
    end

    test "after a reconnect the server subscribes again with fresh state", ctx do
      server = start_server(ctx)
      {core, _register} = await_register()
      send(core, {:push, registered_frame("core-1", "token-1")})
      assert_receive {:fake_core, :received, {:binary, _subscribe}}, 500
      send(core, {:push, zones_frame("Subscribed", %{"zones" => [%{"zone_id" => "z1"}]})})
      eventually(fn -> Map.has_key?(:sys.get_state(server).zones, "z1") end)

      send(core, :close)

      assert_receive {:fake_core, :connected, new_core}, 1_000
      assert_receive {:fake_core, :received, {:binary, _register}}, 1_000
      assert :sys.get_state(server).zones == %{}

      send(new_core, {:push, registered_frame("core-1", "token-1")})
      assert_receive {:fake_core, :received, {:binary, subscribe}}, 1_000
      assert {:ok, %{headers: %{"request-id" => "2"}}} = Codec.decode(subscribe)
    end
  end

  describe "warnings and errors" do
    test "an unexpected request is logged and otherwise ignored", ctx do
      server = start_server(ctx)
      {core, _register} = await_register()
      before = :sys.get_state(server)

      log =
        capture_log(fn ->
          send(
            core,
            {:push,
             {:binary,
              "MOO/1 REQUEST com.roonlabs.non-existent:1/non-existent\nRequest-Id: 10\n\n"}}
          )

          send(
            core,
            {:push, {:binary, "MOO/1 REQUEST com.roonlabs.ping:1/ping\nRequest-Id: 11\n\n"}}
          )

          assert_receive {:fake_core, :received, {:binary, reply}}, 500
          assert {:ok, %{headers: %{"request-id" => "11"}}} = Codec.decode(reply)
        end)

      assert log =~ "non-existent"
      assert :sys.get_state(server) == before
    end
  end

  describe "reconnecting" do
    test "reconnects and registers again after the core closes the connection", ctx do
      server = start_server(ctx)
      {core, _register} = await_register()

      send(core, :close)

      assert_receive {:fake_core, :connected, new_core}, 1_000
      assert new_core != core
      assert_receive {:fake_core, :received, {:binary, register}}, 1_000
      assert {:ok, %{target: "com.roonlabs.registry:1/register"}} = Codec.decode(register)
      assert Process.alive?(server)
    end

    test "registered? is reset when the connection is lost", ctx do
      server = start_server(ctx)
      {core, _register} = await_register()
      send(core, {:push, registered_frame("core-1", "token-1")})
      eventually(fn -> :sys.get_state(server).registered? end)

      send(core, :close)

      eventually(fn -> not :sys.get_state(server).registered? end)
    end

    test "starts and keeps retrying while the core is unreachable", ctx do
      server = start_server(ctx, port: unused_port())

      assert :sys.get_state(server).socket == nil
      eventually(fn -> :sys.get_state(server).attempt >= 2 end)
      assert Process.alive?(server)
    end
  end

  describe "startup" do
    test "the application does not start a Server in the test environment" do
      assert Process.whereis(RoonBackend.Server) == nil
    end
  end

  describe "reading and publishing state" do
    test "status/1 and zones/1 reflect the current state", ctx do
      server = start_server(ctx)
      {core, _register} = await_register()

      assert Server.status(server) == :connected
      assert Server.zones(server) == %{}

      send(core, {:push, registered_frame("core-1", "token-1")})
      eventually(fn -> Server.status(server) == :registered end)

      assert_receive {:fake_core, :received, {:binary, _subscribe}}, 500
      send(core, {:push, zones_frame("Subscribed", %{"zones" => [%{"zone_id" => "z1"}]})})
      eventually(fn -> Map.has_key?(Server.zones(server), "z1") end)
    end

    test "status changes are broadcast", ctx do
      Phoenix.PubSub.subscribe(ctx.pubsub, "status")
      start_server(ctx)
      {core, _register} = await_register()
      assert_receive {:status, :connected}, 500

      send(core, {:push, registered_frame("core-1", "token-1")})
      assert_receive {:status, :registered}, 500

      send(core, :close)
      assert_receive {:status, :disconnected}, 500
    end

    test "zone changes are broadcast, and cleared when the connection is lost", ctx do
      Phoenix.PubSub.subscribe(ctx.pubsub, "zones")
      start_server(ctx)
      {core, _register} = await_register()
      send(core, {:push, registered_frame("core-1", "token-1")})
      assert_receive {:fake_core, :received, {:binary, _subscribe}}, 500

      send(core, {:push, zones_frame("Subscribed", %{"zones" => [%{"zone_id" => "z1"}]})})
      assert_receive {:zones, %{"z1" => _}}, 500

      send(core, :close)
      assert_receive {:zones, zones} when zones == %{}, 500
    end

    test "frames that change nothing broadcast nothing", ctx do
      Phoenix.PubSub.subscribe(ctx.pubsub, "zones")
      start_server(ctx)
      {core, _register} = await_register()

      send(core, {:push, {:binary, "MOO/1 REQUEST com.roonlabs.ping:1/ping\nRequest-Id: 9\n\n"}})
      assert_receive {:fake_core, :received, {:binary, _ping_reply}}, 500

      refute_receive {:zones, _}, 100
    end
  end

  describe "control/3" do
    test "sends the request and returns :ok on COMPLETE Success", ctx do
      {server, core} = registered_server(ctx)
      task = Task.async(fn -> Server.control(server, "z1", "pause") end)
      assert_receive {:fake_core, :received, {:binary, raw}}, 500

      assert {:ok,
              %{
                target: "com.roonlabs.transport:2/control",
                headers: %{"request-id" => "3"},
                body: body
              }} =
               Codec.decode(raw)

      assert JSON.decode!(body) == %{"zone_or_output_id" => "z1", "control" => "pause"}

      send(core, {:push, complete_frame("3", "Success")})
      assert Task.await(task) == :ok
    end

    test "returns the core's error name on another COMPLETE", ctx do
      {server, core} = registered_server(ctx)

      task = Task.async(fn -> Server.control(server, "z1", "pause") end)
      assert_receive {:fake_core, :received, {:binary, _}}, 500

      send(core, {:push, complete_frame("3", "InvalidRequest")})

      assert Task.await(task) == {:error, "InvalidRequest"}
    end

    test "times out when the core does not answer", ctx do
      {server, _core} = registered_server(ctx, request_timeout: 50)

      assert Server.control(server, "z1", "pause") == {:error, :timeout}
      assert Process.alive?(server)
    end

    test "fails waiting callers when the connection is lost", ctx do
      {server, core} = registered_server(ctx)
      task = Task.async(fn -> Server.control(server, "z1", "pause") end)
      assert_receive {:fake_core, :received, {:binary, _}}, 500

      send(core, :close)
      assert Task.await(task) == {:error, :disconnected}
    end

    test "rejects bad input without talking to the core", ctx do
      {server, _core} = registered_server(ctx)

      assert Server.control(server, "z1", "explode") == {:error, :invalid_control}
      assert Server.control(server, "nope", "pause") == {:error, :unknown_zone}
      refute_receive {:fake_core, :received, _}, 100
    end

    test "returns :not_connected before registration", ctx do
      server = start_server(ctx)
      assert Server.control(server, "z1", "pause") == {:error, :not_connected}
    end
  end

  describe "request/3" do
    test "returns the core's answer unchanged", ctx do
      {server, core} = registered_server(ctx)
      task = Task.async(fn -> Server.request(server, "svc:1/method", %{a: 1}) end)

      assert_receive {:fake_core, :received, {:binary, raw}}, 500
      assert {:ok, %{target: "svc:1/method", headers: %{"request-id" => "3"}}} = Codec.decode(raw)

      body = JSON.encode!(%{"ok" => true})
      send(core, {:push, {:binary, "MOO/1 COMPLETE Success\nRequest-Id: 3\n\n" <> body}})

      assert Task.await(task) == {:ok, "COMPLETE", "Success", %{"ok" => true}}
    end

    test "times out when the core does not answer", ctx do
      {server, _core} = registered_server(ctx, request_timeout: 50)
      assert Server.request(server, "svc:1/method", %{}) == {:error, :timeout}
    end
  end
end
