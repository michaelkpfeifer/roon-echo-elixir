defmodule RoonBackend.Moo.CodecTest do
  use ExUnit.Case, async: true

  alias RoonBackend.Moo.Codec

  describe "encode/5" do
    test "encodes MOO/1 frames with LF line endings and UTF-8 byte length" do
      body = JSON.encode!(%{title: "äöüß"})

      frame =
        Codec.encode("REQUEST", "com.roonlabs.registry:1/register", "1", "application/json", body)

      assert frame ==
               "MOO/1 REQUEST com.roonlabs.registry:1/register\n" <>
                 "Request-Id: 1\n" <>
                 "Content-Length: #{byte_size(body)}\n" <>
                 "Content-Type: application/json\n\n" <> body

      assert byte_size(body) > String.length(body)
    end

    test "without a body, still produces a complete frame" do
      assert Codec.encode("REQUEST", "com.roonlabs.ping:1/ping", "3", "application/json", "") ==
               "MOO/1 REQUEST com.roonlabs.ping:1/ping\n" <>
                 "Request-Id: 3\n" <>
                 "Content-Length: 0\n" <>
                 "Content-Type: application/json\n\n"
    end
  end

  describe "decode/1" do
    test "decodes ping REQUEST and preserves Request-Id" do
      raw = "MOO/1 REQUEST com.roonlabs.ping:1/ping\nLogging: quiet\nRequest-Id: 42\n\n"

      assert {:ok, frame} = Codec.decode(raw)
      assert frame.verb == "REQUEST"
      assert frame.target == "com.roonlabs.ping:1/ping"
      assert frame.headers["request-id"] == "42"
      assert frame.body == ""
    end

    test "decodes a COMPLETE response with a JSON body" do
      body = ~s({"name": "Roon", "version": "2"})

      raw =
        "MOO/1 COMPLETE Success\n" <>
          "Request-Id: 1\n" <>
          "Content-Length: #{byte_size(body)}\n" <>
          "Content-Type: application/json\n\n" <> body

      assert {:ok, frame} = Codec.decode(raw)
      assert frame.verb == "COMPLETE"
      assert frame.target == "Success"
      assert frame.body == body
    end

    test "keeps everything after the first blank line as the body" do
      body = <<0, 255, 254, 10, 10, 13, 10, 13, 10, 200>>
      raw = "MOO/1 COMPLETE Success\nRequest-Id: 1\n\n" <> body

      assert {:ok, %{body: ^body}} = Codec.decode(raw)
    end

    test "accepts CRLF line endings" do
      raw = "MOO/1 REQUEST x:1/y\r\nRequest-Id: 1\r\n\r\n"

      assert {:ok, %{target: "x:1/y", headers: %{"request-id" => "1"}}} = Codec.decode(raw)
    end

    test "splits header lines only at the first colon" do
      raw = "MOO/1 REQUEST x:1/y\nRequest-Id: 1\nHost: example.com:9330\n\n"

      assert {:ok, %{headers: %{"host" => "example.com:9330"}}} = Codec.decode(raw)
    end

    test "returns error on missing blank-line header separator" do
      assert {:error, :missing_body_separator} =
               Codec.decode("MOO/1 REQUEST com.roonlabs.ping:1/ping\nRequest-Id: 1")
    end

    test "returns error on invalid protocol version" do
      assert {:error, {:invalid_start_line, "MOO/2 REQUEST com.roonlabs.ping:1/ping"}} =
               Codec.decode("MOO/2 REQUEST com.roonlabs.ping:1/ping\n\n")
    end

    test "returns error on missing name" do
      assert {:error, {:invalid_start_line, "MOO/1 REQUEST"}} =
               Codec.decode("MOO/1 REQUEST\n\n")
    end

    test "ignores incomplete header pairs" do
      raw = "MOO/1 REQUEST com.roonlabs.ping:1/ping\nLogging: quiet\nrequest-id: 42\nType\n\n"

      assert {:ok, frame} = Codec.decode(raw)
      assert frame.headers == %{"logging" => "quiet", "request-id" => "42"}
    end

    test "returns :malformed_frame when header block has no non-empty lines" do
      assert {:error, :malformed_frame} = Codec.decode("\r\n\r\n")
    end
  end

  test "decode/1 reverses encode/5" do
    body = JSON.encode!(%{"a" => 1})
    frame = Codec.encode("REQUEST", "svc:1/method", "7", "application/json", body)

    assert {:ok, decoded} = Codec.decode(frame)
    assert decoded.verb == "REQUEST"
    assert decoded.target == "svc:1/method"
    assert decoded.body == body

    assert decoded.headers == %{
             "request-id" => "7",
             "content-length" => Integer.to_string(byte_size(body)),
             "content-type" => "application/json"
           }
  end
end
