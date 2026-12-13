defmodule RoonBackend.Moo.CodecTest do
  use ExUnit.Case, async: true

  alias RoonBackend.Moo.Codec

  test "encodes MOO/1 frames with LF line endings and UTF-8 byte length" do
    body = JSON.encode!(%{title: "äöüß"})

    frame =
      Codec.encode("REQUEST", "com.roonlabs.registry:1/register", 1, "application/json", body)

    assert String.starts_with?(
             frame,
             "MOO/1 REQUEST com.roonlabs.registry:1/register\n" <>
               "Request-Id: 1\n" <>
               "Content-Length: #{byte_size(body)}\n" <>
               "Content-Type: application/json\n\n"
           )

    refute String.contains?(frame, "\r\n")
    assert String.ends_with?(frame, body)
  end

  test "decodes ping REQUEST and preserves Request-Id" do
    raw = "MOO/1 REQUEST com.roonlabs.ping:1/ping\nLogging: quiet\nRequest-Id: 42\n\n"

    assert {:ok, frame} = Codec.decode(raw)
    assert frame.verb == "REQUEST"
    assert frame.target == "com.roonlabs.ping:1/ping"
    assert frame.headers["request-id"] == "42"
    assert frame.body == ""
  end

  test "returns error on missing blank-line header separator" do
    assert {:error, :missing_body_separator} =
             Codec.decode("MOO/1 REQUEST com.roonlabs.ping:1/ping\nRequest-Id: 1")
  end

  test "returns error on invalid start line" do
    assert {:error, {:invalid_start_line, "MOO/2 REQUEST"}} =
             Codec.decode("MOO/2 REQUEST\n\n")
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
