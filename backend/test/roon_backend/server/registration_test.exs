defmodule RoonBackend.Server.RegistrationTest do
  use ExUnit.Case, async: false

  alias RoonBackend.Server.Registration

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    path = Path.join([tmp_dir, "config", "registration.json"])

    original = Application.fetch_env(:roon_backend, Registration)
    Application.put_env(:roon_backend, Registration, registration_path: path)

    on_exit(fn ->
      case original do
        {:ok, value} -> Application.put_env(:roon_backend, Registration, value)
        :error -> Application.delete_env(:roon_backend, Registration)
      end
    end)

    %{path: path}
  end

  describe "persist/2" do
    test "writes core_id and token as JSON data", %{path: path} do
      assert :ok = Registration.persist("core-123", "secret-token")

      assert path |> File.read!() |> JSON.decode!() == %{
               "coreId" => "core-123",
               "token" => "secret-token"
             }
    end

    test "overwrites an existing registration", %{path: path} do
      :ok = Registration.persist("old-core", "old-token")
      :ok = Registration.persist("new-core", "new-token")

      assert %{"coreId" => "new-core", "token" => "new-token"} =
               path |> File.read!() |> JSON.decode!()
    end

    test "rejects non-string arguments" do
      assert_raise FunctionClauseError, fn -> Registration.persist(123, "token") end
    end
  end
end
