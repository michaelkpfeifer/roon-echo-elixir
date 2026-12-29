defmodule RoonBackendWeb.ControlTest do
  use ExUnit.Case, async: true
  import Plug.Test

  @moduletag :tmp_dir
  @moduletag :capture_log

  alias RoonBackend.{FakeCore, Server}
  alias RoonBackendWeb.Router

  setup %{tmp_dir: tmp_dir} do
    server =
      start_supervised!(
        Supervisor.child_spec(
          {Server,
           host: "127.0.0.1",
           port: FakeCore.start(),
           path: "/api",
           registration_path: Path.join(tmp_dir, "registration.json"),
           name: nil,
           pubsub: :"pubsub_#{System.unique_integer([:positive])}"},
          restart: :temporary
        )
      )

    %{server: server}
  end

  defp post(server, path, body) do
    Router.call(conn(:post, path, body), server: server)
  end

  test "an invalid control is a 400", %{server: server} do
    conn = post(server, "/api/zones/z1/control", ~s({"control":"explode"}))
    assert conn.status == 400
  end

  test "a malformed body is a 400", %{server: server} do
    assert post(server, "/api/zones/z1/control", "{nope").status == 400
    assert post(server, "/api/zones/z1/control", ~s({"other":1})).status == 400
  end

  test "before registration it is a 503", %{server: server} do
    conn = post(server, "/api/zones/z1/control", ~s({"control":"pause"}))
    assert conn.status == 503
    assert JSON.decode!(conn.resp_body) == %{"error" => "not_connected"}
  end
end
