defmodule RoonBackend.Moo.Protocol do
  @moduledoc """
  Build Roon MOO/1 messages and classifies frames
  """

  alias RoonBackend.Moo.Codec

  @register_request_id "1"
  @register_target "com.roonlabs.registry:1/register"
  @ping_target "com.roonlabs.ping:1/ping"

  @spec register_request_id() :: String.t()
  def register_request_id do
    @register_request_id
  end

  @spec register_frame(String.t() | nil) :: binary()
  def register_frame(token) do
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

  defp maybe_put_token(map, token) when is_binary(token) and token != "" do
    Map.put(map, :token, token)
  end

  defp maybe_put_token(map, _token) do
    map
  end
end
