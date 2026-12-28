defmodule RoonBackend.Moo.ProtocolTest do
  use ExUnit.Case, async: true

  alias RoonBackend.Moo.Codec
  alias RoonBackend.Moo.Protocol

  describe "build_register_frame/1" do
    test "omits token when token is nil" do
      raw = Protocol.build_register_frame(nil)

      assert {:ok,
              %{
                verb: "REQUEST",
                target: "com.roonlabs.registry:1/register",
                headers: headers,
                body: body
              }} = Codec.decode(raw)

      assert headers["request-id"] == "1"
      assert headers["content-type"] == "application/json"

      decoded_body = JSON.decode!(body)

      assert decoded_body["extension_id"] == "org.roon-echo-elixir"
      assert decoded_body["display_name"] == "Roon Echo Elixir"

      assert decoded_body["required_services"] == [
               "com.roonlabs.transport:2",
               "com.roonlabs.browse:1"
             ]

      assert decoded_body["provided_services"] == ["com.roonlabs.ping:1"]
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

      assert headers["request-id"] == "42"
      assert headers["content-type"] == "application/json"
    end
  end

  describe "build_request_frame/2" do
    test "builds a request frame with the body encoded as JSON when there is something to encode" do
      frame =
        Protocol.build_request_frame("10", "com.roonlabs.transport:2/subscribe_zones", %{
          key: "value"
        })

      assert "MOO/1 REQUEST com.roonlabs.transport:2/subscribe_zones\n" <>
               "Request-Id: 10\n" <>
               "Content-Length: 15\n" <>
               "Content-Type: application/json\n\n" <> "{\"key\":\"value\"}" ==
               frame
    end

    test "builds a request frame with an empty body when there is nothing to encode" do
      frame = Protocol.build_request_frame("10", "com.roonlabs.transport:2/subscribe_zones")

      assert "MOO/1 REQUEST com.roonlabs.transport:2/subscribe_zones\n" <>
               "Request-Id: 10\nContent-Length: 0\nContent-Type: application/json\n\n" ==
               frame
    end
  end

  describe "build_subscribe_zones_frame/2" do
    test "has a well-formed start line" do
      raw = Protocol.build_subscribe_zones_frame("2", "zones")

      assert String.starts_with?(raw, "MOO/1 REQUEST com.roonlabs.transport:2/subscribe_zones\n")
    end

    test "builds a subscribe_zones request with the given Request-Id and key" do
      raw = Protocol.build_subscribe_zones_frame("2", "zones")

      assert {:ok,
              %{
                verb: "REQUEST",
                target: "com.roonlabs.transport:2/subscribe_zones",
                headers: %{"request-id" => "2"},
                body: body
              }} = Codec.decode(raw)

      assert JSON.decode!(body) == %{"subscription_key" => "zones"}
    end
  end

  test "build_control_frame builds a control request" do
    raw = Protocol.build_control_frame("3", "z1", "pause")

    assert String.starts_with?(raw, "MOO/1 REQUEST com.roonlabs.transport:2/control\n")
    assert {:ok, %{headers: %{"request-id" => "3"}, body: body}} = Codec.decode(raw)
    assert JSON.decode!(body) == %{"zone_or_output_id" => "z1", "control" => "pause"}
  end

  test "build_control_frame rejects unknown controls" do
    assert_raise FunctionClauseError, fn -> Protocol.build_control_frame("3", "z1", "explode") end
  end

  describe "classify_frame/1" do
    test "a ping Request with a Request-Id is a ping" do
      raw = "MOO/1 REQUEST com.roonlabs.ping:1/ping\nRequest-Id: 7\n\n"

      assert {:ping, "7"} = Protocol.classify_frame(raw)
    end

    test "a ping Request with a lowercase request-id header is a ping" do
      raw = "MOO/1 REQUEST com.roonlabs.ping:1/ping\nrequest-id: 9\nContent-Length: 0\n\n"

      assert {:ping, "9"} = Protocol.classify_frame(raw)
    end

    test "a ping REQUEST with Request-Id 1 is a ping, not a registration" do
      raw = "MOO/1 REQUEST com.roonlabs.ping:1/ping\nRequest-Id: 1\n\n"

      assert {:ping, "1"} = Protocol.classify_frame(raw)
    end

    test "a ping REQUEST without a Request-Id is :other" do
      raw = "MOO/1 REQUEST com.roonlabs.ping:1/ping\n\n"

      assert {:other, %{target: "com.roonlabs.ping:1/ping"}} = Protocol.classify_frame(raw)
    end

    test "CONTINUE Registered frame with valid core_id and token sends back registration data" do
      body = JSON.encode!(%{"core_id" => "core-1", "token" => "secret-token"})

      raw =
        "MOO/1 CONTINUE Registered\nRequest-Id: 1\n\n" <> body

      assert {:registered, %{"core_id" => "core-1", "token" => "secret-token"}} =
               Protocol.classify_frame(raw)
    end

    test "CONTINUE Registered with invalid JSON body is a :json_decode_error" do
      raw = "MOO/1 CONTINUE Registered\nRequest-Id: 1\n\n{not-json"

      assert {:json_decode_error, _reason} = Protocol.classify_frame(raw)
    end

    test "CONTINUE Registered with valid JSON missing core_id or token is :other" do
      for payload <- [
            %{"core_id" => "core-1"},
            %{"token" => "secret-token"},
            %{"core_id" => "", "token" => "secret-token"},
            %{"core_id" => "core-1", "token" => ""},
            %{"core_id" => nil, "token" => "secret-token"},
            %{"core_id" => "core-1", "token" => nil}
          ] do
        body = JSON.encode!(payload)
        raw = "MOO/1 CONTINUE Registered\nRequest-Id: 1\n\n" <> body

        assert {:other, _other} = Protocol.classify_frame(raw)
      end
    end

    test "CONTINUE Registered with a non-object JSON body is :other" do
      raw = "MOO/1 CONTINUE Registered\nRequest-Id: 1\n\n[1,2,3]"

      assert {:other, %{target: "Registered"}} = Protocol.classify_frame(raw)
    end

    test "COMPLETE Success with Request-Id 1 is not treated as the registration" do
      raw = "MOO/1 COMPLETE Success\nRequest-Id: 1\n\n"

      assert {:other, %{target: "Success"}} = Protocol.classify_frame(raw)
    end

    test "classifies other valid MOO/1 frames as :other" do
      raw = "MOO/1 COMPLETE Success\nRequest-Id: 1\n\n"

      assert {:other, %{verb: "COMPLETE", target: "Success", body: ""}} =
               Protocol.classify_frame(raw)
    end

    test "returns :moo_decode_error when MOO/1 decoding fails" do
      assert {:moo_decode_error, {:invalid_start_line, "BAD"}} =
               Protocol.classify_frame("BAD\n\n")
    end

    test "classifies a real Registered frame captured from a Roon core" do
      raw =
        "MOO/1 CONTINUE Registered\nContent-Type: application/json\nRequest-Id: 1\nContent-Length: 294\n\n" <>
          ~s|{"core_id":"core-1","display_name":"bruce03","display_version":"2.76 (build 1734) production",| <>
          ~s|"token":"token-1","provided_services":["com.roonlabs.transport:2","com.roonlabs.browse:1"],| <>
          ~s|"http_port":9330,"extension_host":"192.168.2.102"}|

      assert {:registered, %{"core_id" => "core-1", "token" => "token-1", "http_port" => 9330}} =
               Protocol.classify_frame(raw)
    end

    test "a status subscribe REQUEST from the core is :other, even with Request-Id 1" do
      raw =
        "MOO/1 REQUEST com.roonlabs.status:1/subscribe_status\nContent-Type: application/json\n" <>
          "Request-Id: 1\nContent-Length: 26\n\n" <> ~s({"subscription_key":"113"})

      assert {:other, %{target: "com.roonlabs.status:1/subscribe_status"}} =
               Protocol.classify_frame(raw)
    end
  end

  describe "classify_frame/1 for responses" do
    test "CONTINUE Subscribed with a Request-Id other than 1 is a response" do
      raw = "MOO/1 CONTINUE Subscribed\nRequest-Id: 2\n\n" <> ~s|{"zones":[]}|

      assert {:response, "2", "CONTINUE", "Subscribed", %{"zones" => []}} =
               Protocol.classify_frame(raw)
    end

    test "CONTINUE Changed is a response" do
      raw = "MOO/1 CONTINUE Changed\nRequest-Id: 2\n\n" <> ~s|{"zones_removed":["z1"]}|

      assert {:response, "2", "CONTINUE", "Changed", %{"zones_removed" => ["z1"]}} =
               Protocol.classify_frame(raw)
    end

    test "a response without a body has a nil body" do
      raw = "MOO/1 COMPLETE Success\nRequest-Id: 5\n\n"

      assert {:response, "5", "COMPLETE", "Success", nil} = Protocol.classify_frame(raw)
    end

    test "CONTINUE Registered for a different Request-Id is :response" do
      body = JSON.encode!(%{"core_id" => "core-1", "token" => "token"})
      raw = "MOO/1 CONTINUE Registered\nRequest-Id: 2\n\n" <> body

      assert {:response, "2", "CONTINUE", "Registered",
              %{"core_id" => "core-1", "token" => "token"}} = Protocol.classify_frame(raw)
    end

    test "a response with invalid JSON is a :json_decode_error" do
      raw = "MOO/1 CONTINUE Changed\nRequest-Id: 2\n\n{nope"

      assert {:json_decode_error, _} = Protocol.classify_frame(raw)
    end
  end
end
