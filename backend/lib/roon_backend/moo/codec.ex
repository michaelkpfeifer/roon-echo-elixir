defmodule RoonBackend.Moo.Codec do
  @moduledoc """
  Encodes and decodes MOO/1 frames over Roon's binary WebSocket transport.
  """

  @type verb :: String.t()
  @type target :: String.t()
  @type request_id :: String.t()
  @type content_type :: String.t()
  @type body :: iodata()
  @type headers :: %{optional(String.t()) => String.t()}

  @type frame :: %{
          verb: verb(),
          target: target(),
          headers: headers(),
          body: binary()
        }

  @spec encode(verb(), target(), request_id(), content_type(), body()) :: binary()
  def encode(verb, target, request_id, content_type \\ "application/json", body \\ "") do
    body_bin = IO.iodata_to_binary(body)
    len = byte_size(body_bin)

    [
      "MOO/1 #{verb} #{target}\n",
      "Request-Id: #{request_id}\n",
      "Content-Length: #{len}\n",
      "Content-Type: #{content_type}\n",
      "\n",
      body_bin
    ]
    |> IO.iodata_to_binary()
  end

  @spec decode(binary()) :: {:ok, frame()} | {:error, term()}
  def decode(raw) when is_binary(raw) do
    with {:ok, header_block, body} <- split_header_and_body(raw),
         [start_line | header_lines] <- String.split(header_block, ["\r\n", "\n"], trim: true),
         {:ok, verb, target} <- parse_start_line(start_line) do
      headers = parse_headers(header_lines)
      {:ok, %{verb: verb, target: target, headers: headers, body: body}}
    else
      {:error, _} = err -> err
      _ -> {:error, :malformed_frame}
    end
  end

  defp split_header_and_body(raw) do
    case :binary.split(raw, ["\r\n\r\n", "\n\n"]) do
      [header_block, body] -> {:ok, header_block, body}
      [_only_headers] -> {:error, :missing_body_separator}
    end
  end

  defp parse_start_line(line) do
    case String.split(line, " ", parts: 3) do
      ["MOO/1", verb, target] when verb != "" and target != "" ->
        {:ok, verb, target}

      _ ->
        {:error, {:invalid_start_line, line}}
    end
  end

  defp parse_headers(lines) do
    Enum.reduce(lines, %{}, fn line, acc ->
      case String.split(line, ":", parts: 2) do
        [key, value] ->
          normalized_key = key |> String.trim() |> String.downcase()
          Map.put(acc, normalized_key, String.trim(value))

        _ ->
          acc
      end
    end)
  end
end
