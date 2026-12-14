defmodule RoonBackend.Application do
  use Application

  @impl true
  def start(_type, _args) do
    roon_opts = Application.get_env(:roon_backend, RoonBackend.Server, [])

    children =
      [{RoonBackend.Server, roon_opts}]

    opts = [strategy: :one_for_one, name: RoonBackend.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
