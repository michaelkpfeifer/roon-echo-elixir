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
        backoff_max: 50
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

  setup %{tmp_dir: tmp_dir} do
    %{
      port: FakeCore.start(),
      registration_path: Path.join(tmp_dir, "registration.json")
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
end
