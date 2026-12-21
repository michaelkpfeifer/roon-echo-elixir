defmodule RoonBackend.Server.RegistrationTest do
  use ExUnit.Case, async: false

  alias RoonBackend.Server.Registration

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    registration_path = Path.join([tmp_dir, "config", "registration.json"])

    %{registration_path: registration_path}
  end

  describe "persist/3" do
    test "writes core_id and token as JSON data", %{registration_path: registration_path} do
      assert :ok = Registration.persist(registration_path, "core-123", "secret-token")

      assert registration_path |> File.read!() |> JSON.decode!() == %{
               "coreId" => "core-123",
               "token" => "secret-token"
             }
    end

    test "overwrites an existing registration", %{registration_path: registration_path} do
      :ok = Registration.persist(registration_path, "old-core", "old-token")
      :ok = Registration.persist(registration_path, "new-core", "new-token")

      assert %{"coreId" => "new-core", "token" => "new-token"} =
               registration_path |> File.read!() |> JSON.decode!()
    end

    test "returns an error when the directory cannot be created", %{
      registration_path: registration_path
    } do
      File.write(Path.dirname(registration_path), "")

      assert {:error, _reason} =
               Registration.persist(registration_path, "core-123", "secret-token")
    end
  end

  describe "load/1" do
    test "reads core_id and token", %{registration_path: registration_path} do
      assert :ok == Registration.persist(registration_path, "core-123", "secret-token")

      assert {:ok, %{core_id: "core-123", token: "secret-token"}} ==
               Registration.load(registration_path)
    end

    test "returns :error if the registration file does not exist", %{
      registration_path: registration_path
    } do
      assert :ok == Registration.persist(registration_path, "core-123", "secret-token")
      nonexistent_path = Path.join([Path.dirname(registration_path), "non-existent"])

      assert {:error, {:read_failed, :enoent}} = Registration.load(nonexistent_path)
    end

    test "returns an error if the data does not have the right shape", %{
      registration_path: registration_path
    } do
      File.mkdir_p!(Path.dirname(registration_path))
      File.write!(registration_path, "{\"a\":1,\"b\":2}")

      assert {:error, :invalid_format} = Registration.load(registration_path)
    end

    test "returns an error if JSON cannot be decoded", %{registration_path: registration_path} do
      File.mkdir_p!(Path.dirname(registration_path))
      File.write!(registration_path, "")

      assert {:error, {:invalid_json, {:unexpected_end, 0}}} =
               Registration.load(registration_path)
    end
  end
end
