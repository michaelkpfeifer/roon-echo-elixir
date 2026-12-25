defmodule RoonBackend.Application do
  use Application

  @impl true
  def start(_type, _args) do
    server =
      if Application.get_env(:roon_backend, :start_server, true) do
        [{RoonBackend.Server, Application.fetch_env!(:roon_backend, RoonBackend.Server)}]
      else
        []
      end

    children = [{Phoenix.PubSub, name: RoonBackend.PubSub}] ++ server

    Supervisor.start_link(children, strategy: :one_for_one, name: RoonBackend.Supervisor)
  end
end
