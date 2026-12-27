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

    web =
      if Application.get_env(:roon_backend, :start_web, true) do
        opts = Application.get_env(:roon_backend, :web, [])

        [
          {Bandit,
           plug: RoonBackend.Web.Router,
           port: Keyword.get(opts, :port, 4000),
           ip: Keyword.get(opts, :ip, :loopback)}
        ]
      else
        []
      end

    children = [{Phoenix.PubSub, name: RoonBackend.PubSub}] ++ server ++ web

    Supervisor.start_link(children, strategy: :one_for_one, name: RoonBackend.Supervisor)
  end
end
