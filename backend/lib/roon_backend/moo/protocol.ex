defmodule RoonBackend.Moo.Protocol do
  @moduledoc """
  Builds Roon MOO/1 messages and classifies frames
  """

  alias RoonBackend.Moo.Codec

  @register_request_id "1"
  @register_target "com.roonlabs.registry:1/register"
  @ping_target "com.roonlabs.ping:1/ping"
  @transport "com.roonlabs.transport:2"
  @controls ~w(play pause playpause stop previous next)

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
        provided_services: ["com.roonlabs.ping:1"]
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

  @spec build_request_frame(Codec.request_id(), String.t(), map() | nil) :: binary()
  def build_request_frame(request_id, target, body \\ nil) do
    payload =
      if body do
        JSON.encode!(body)
      else
        ""
      end

    Codec.encode("REQUEST", target, request_id, "application/json", payload)
  end

  @spec build_subscribe_zones_frame(Codec.request_id(), String.t()) :: binary()
  def build_subscribe_zones_frame(request_id, subscription_key) do
    build_request_frame(request_id, @transport <> "/subscribe_zones", %{
      subscription_key: subscription_key
    })
  end

  @spec valid_control?(term()) :: boolean()
  def valid_control?(control) do
    control in @controls
  end

  @spec build_control_frame(Codec.request_id(), String.t(), String.t()) :: binary()
  def build_control_frame(request_id, zone_id, control) when control in @controls do
    build_request_frame(request_id, @transport <> "/control", %{
      zone_or_output_id: zone_id,
      control: control
    })
  end

  @spec classify_frame(binary()) ::
          {:ping, binary()}
          | {:registered, map()}
          | {:response, Codec.request_id(), String.t(), String.t(), term()}
          | {:other, Codec.frame()}
          | {:moo_decode_error, term()}
          | {:json_decode_error, term()}
  def classify_frame(payload) when is_binary(payload) do
    case Codec.decode(payload) do
      {:ok, frame} -> classify(frame, Map.get(frame.headers, "request-id"))
      {:error, reason} -> {:moo_decode_error, reason}
    end
  end

  defp classify(%{verb: "REQUEST", target: @ping_target}, id) when is_binary(id),
    do: {:ping, id}

  defp classify(%{verb: "CONTINUE", target: "Registered"} = frame, @register_request_id),
    do: classify_registered(frame)

  defp classify(%{verb: verb} = frame, id)
       when verb in ["CONTINUE", "COMPLETE"] and is_binary(id) and id != @register_request_id do
    classify_response(frame, id)
  end

  defp classify(frame, _id) do
    {:other, frame}
  end

  defp classify_registered(%{body: body} = frame) do
    case JSON.decode(body) do
      {:ok, %{"core_id" => core_id, "token" => token} = info}
      when is_binary(core_id) and core_id != "" and is_binary(token) and token != "" ->
        {:registered, info}

      {:ok, _other} ->
        {:other, frame}

      {:error, reason} ->
        {:json_decode_error, reason}
    end
  end

  defp classify_response(%{body: ""} = frame, id) do
    {:response, id, frame.verb, frame.target, nil}
  end

  defp classify_response(%{body: body} = frame, id) do
    case JSON.decode(body) do
      {:ok, decoded} -> {:response, id, frame.verb, frame.target, decoded}
      {:error, reason} -> {:json_decode_error, reason}
    end
  end

  defp maybe_put_token(map, token) when is_binary(token) and token != "" do
    Map.put(map, :token, token)
  end

  defp maybe_put_token(map, _token) do
    map
  end
end
