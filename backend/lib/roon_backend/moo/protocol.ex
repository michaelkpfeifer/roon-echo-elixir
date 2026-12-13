defmodule RoonBackend.Moo.Protocol do
  @moduledoc """
  Builds Roon MOO/1 messages and classifies frames
  """

  alias RoonBackend.Moo.Codec

  @register_request_id "1"
  @register_target "com.roonlabs.registry:1/register"
  @ping_target "com.roonlabs.ping:1/ping"

  @spec build_register_frame(String.t() | nil) :: binary()
  def build_register_frame(token) do
    payload =
      %{
        extension_id: "org.roon-echo-elixir",
        display_name: "Roon Echo Elixir",
        display_version: "0.0.0",
        publisher: "Michael Pfeifer",
        email: "michael.k.pfeifer@googlemail.com",
        required_services: ["com.roonlabs.transport:2", "com.roonlabs.browse:1"],
        optional_services: [],
        provided_services: [
          "com.roonlabs.ping:1",
          "com.roonlabs.status:1"
        ]
      }
      |> maybe_put_token(token)
      |> JSON.encode!()

    Codec.encode(
      "REQUEST",
      @register_target,
      @register_request_id,
      "application/json",
      payload
    )
  end

  @spec build_ping_reply_frame(String.t()) :: binary()
  def build_ping_reply_frame(request_id) when is_binary(request_id) do
    Codec.encode("COMPLETE", "Success", request_id, "application/json", "")
  end

  @spec classify_frame(binary()) ::
          {:ping, String.t()}
          | {:registration_data, map()}
          | :registered
          | {:other, map()}
          | {:moo_decode_error, term()}
          | {:json_decode_error, term()}
  def classify_frame(payload) when is_binary(payload) do
    case Codec.decode(payload) do
      {:ok, %{verb: "REQUEST", target: @ping_target, headers: headers}} ->
        req_id = Map.get(headers, "Request-Id") || Map.get(headers, "request-id") || "0"
        {:ping, req_id}

      {:ok,
       %{
         verb: "CONTINUE",
         target: "Registered",
         headers: %{"Request-Id" => @register_request_id},
         body: body
       }} ->
        case JSON.decode(body) do
          {:ok, %{"core_id" => core_id, "token" => token} = info}
          when is_binary(core_id) and core_id != "" and is_binary(token) and token != "" ->
            {:registration_data, info}

          {:error, reason} ->
            {:json_decode_error, reason}

          other ->
            {:other, %{verb: "CONTINUE", target: "Registered", decoded_body: other}}
        end

      {:ok, %{verb: "COMPLETE", headers: %{"Request-Id" => @register_request_id}}} ->
        :registered

      {:ok, decoded} ->
        {:other, decoded}

      {:error, reason} ->
        {:moo_decode_error, reason}
    end
  end

  defp maybe_put_token(map, token) when is_binary(token) and token != "" do
    Map.put(map, :token, token)
  end

  defp maybe_put_token(map, _token) do
    map
  end
end
