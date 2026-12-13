defmodule RoonBackend.Moo.ProtocolTest do
  use ExUnit.Case, async: true

  alias RoonBackend.Moo.Codec
  alias RoonBackend.Moo.Protocol

  describe "bulid_register_frame/1" do
    test "omits token when token is nil" do
      raw = Protocol.build_register_frame(nil)

      assert {:ok, %{verb: "REQUEST", headers: headers, body: body}} = Codec.decode(raw)

      assert headers["Request-Id"] == "1"
      assert headers["Content-Type"] == "application/json"

      decoded_body = JSON.decode!(body)
      assert decoded_body["extension_id"] == "org.roon-echo-elixir"
      assert decoded_body["display_name"] == "Roon Echo Elixir"
      refute Map.has_key?(decoded_body, "token")
    end

    test "omits token when token is an empty string" do
      raw = Protocol.build_register_frame("")

      assert {:ok, %{body: body}} = Codec.decode(raw)
      decoded_body = JSON.decode!(body)
      refute Map.has_key?(decoded_body, "token")
    end

    test "includes token when token is a non-empty-string" do
      raw = Protocol.build_register_frame("token-123")

      assert {:ok, %{body: body}} = Codec.decode(raw)
      decoded_body = JSON.decode!(body)
      assert decoded_body["token"] == "token-123"
    end
  end

  describe "build_ping_reply_frame/1" do
    test "builds a COMPLETE Success frame echoing Request-Id" do
      raw = Protocol.build_ping_reply_frame("42")

      assert {:ok, %{verb: "COMPLETE", target: "Success", headers: headers, body: ""}} =
               Codec.decode(raw)

      assert headers["Request-Id"] == "42"
      assert headers["Content-Type"] == "application/json"
    end
  end

  describe "classify_frame/1" do
    test "classifies ping request with Request-Id" do
      raw = Codec.encode("REQUEST", "com.roonlabs.ping:1/ping", "7", "application/json", "")

      assert {:ping, "7"} = Protocol.classify_frame(raw)
    end
  end

  test "classifies ping request with lowercase request-id header" do
    raw = "MOO/1 REQUEST com.roonlabs.ping:1/ping\nrequest-id: 9\nContent-Length: 0\n\n"

    assert {:ping, "9"} = Protocol.classify_frame(raw)
  end

  test "defaults ping request id to \"0\" when header is missing" do
    raw = "MOO/1 REQUEST com.roonlabs.ping:1/ping\nContent-Length: 0\n\n"

    assert {:ping, "0"} = Protocol.classify_frame(raw)
  end

  test "classifies CONTINUE Registered frame with valid code_id and token" do
    body = JSON.encode!(%{"core_id" => "core-1", "token" => "secret-token"})

    raw =
      Codec.encode("CONTINUE", "Registered", "1", "application/json", body)

    assert {:registration_data, %{"core_id" => "core-1", "token" => "secret-token"}} =
             Protocol.classify_frame(raw)
  end

  test "returns :json_decode_error on CONTINUE Registered with invalid JSON body" do
    raw = Codec.encode("CONTINUE", "Registered", "1", "application/json", "{not-json")

    assert {:json_decode_error, _reason} = Protocol.classify_frame(raw)
  end

  test "returns :other on CONTINUE Registered with valid JSON missing core_id or token" do
    for payload <- [
          %{"core_id" => "core-1"},
          %{"token" => "secret-token"},
          %{"core_id" => "", "token" => "secret-token"},
          %{"core_id" => "core-1", "token" => ""},
          %{"core_id" => nil, "token" => "secret-token"},
          %{"core_id" => "core-1", "token" => nil}
        ] do
      body = JSON.encode!(payload)
      raw = Codec.encode("CONTINUE", "Registered", "1", "application/json", body)

      assert {:other, _other} = Protocol.classify_frame(raw)
    end
  end

  test "classifies COMPLETE frame for registration request id 1 as :registered" do
    raw = Codec.encode("COMPLETE", "Success", "1", "application/json", "")

    assert :registered = Protocol.classify_frame(raw)
  end

  test "classifies other valid MOO/1 frames as :other" do
    raw = Codec.encode("COMPLETE", "Success", "2", "application/json", "")

    assert {:other, %{verb: "COMPLETE", target: "Success", body: ""}} =
             Protocol.classify_frame(raw)
  end

  test "returns :moo_decode_error when MOO/1 decoding fails" do
    assert {:moo_decode_error, {:invalid_start_line, "BAD"}} =
             Protocol.classify_frame("BAD\n\n")
  end
end
