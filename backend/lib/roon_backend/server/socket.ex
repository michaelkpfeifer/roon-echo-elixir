defmodule RoonBackend.Server.Socket do
  @moduledoc """
  Manages Mint HTTP/WebSocket connection, upgrade handshake, frame decoding,
  and outbound WebSocket frame transmission.
  """

  defstruct [:conn, :ref, :websocket, :status, upgrade_headers: []]

  @type t :: %__MODULE__{
          conn: Mint.HTTP.t() | nil,
          ref: Mint.Types.request_ref() | nil,
          websocket: Mint.WebSocket.t() | nil,
          status: non_neg_integer() | nil,
          upgrade_headers: Mint.Types.headers()
        }

  @spec connect(String.t(), :inet.port_number(), String.t()) ::
          {:ok, t()} | {:error, term()}
  def connect(host, port, path) do
    with {:ok, conn} <- Mint.HTTP.connect(:http, host, port, protocols: [:http1]),
         {:ok, conn, ref} <- Mint.WebSocket.upgrade(:ws, conn, path, []) do
      {:ok, %__MODULE__{conn: conn, ref: ref}}
    end
  end

  @spec handle_event(t(), term()) ::
          {:ok, t(), [Mint.WebSocket.frame()]}
          | {:closed, t()}
          | {:error, term(), t()}
          | :ignore
  def handle_event(%__MODULE__{conn: nil}, _msg), do: :ignore

  def handle_event(%__MODULE__{} = socket, msg) do
    case Mint.WebSocket.stream(socket.conn, msg) do
      {:ok, conn, responses} ->
        process_responses(%{socket | conn: conn}, responses, [])

      {:error, _conn, reason, _responses} ->
        {:error, reason, socket}

      :unknown ->
        :ignore
    end
  end

  @spec send_frame(t(), Mint.WebSocket.frame()) :: {:ok, t()} | {:error, term(), t()}
  def send_frame(%__MODULE__{websocket: nil} = socket, _frame) do
    {:error, :websocket_not_ready, socket}
  end

  def send_frame(%__MODULE__{} = socket, frame) do
    with {:ok, ws, data} <- Mint.WebSocket.encode(socket.websocket, frame),
         socket = %{socket | websocket: ws},
         {:ok, conn} <- Mint.WebSocket.stream_request_body(socket.conn, socket.ref, data) do
      {:ok, %{socket | conn: conn}}
    else
      {:error, %Mint.WebSocket{} = ws, reason} ->
        {:error, reason, %{socket | websocket: ws}}

      {:error, conn, reason} ->
        {:error, reason, %{socket | conn: conn}}
    end
  end

  defp process_responses(socket, [], acc_frames) do
    {:ok, socket, Enum.reverse(acc_frames)}
  end

  defp process_responses(socket, [{:status, ref, status} | rest], acc_frames)
       when socket.ref == ref do
    process_responses(%{socket | status: status}, rest, acc_frames)
  end

  defp process_responses(socket, [{:headers, ref, headers} | rest], acc_frames)
       when socket.ref == ref do
    process_responses(%{socket | upgrade_headers: headers}, rest, acc_frames)
  end

  defp process_responses(socket, [{:done, ref} | rest], acc_frames)
       when socket.ref == ref do
    status = socket.status || 101

    case Mint.WebSocket.new(socket.conn, ref, status, socket.upgrade_headers) do
      {:ok, conn, ws} ->
        process_responses(%{socket | conn: conn, websocket: ws}, rest, acc_frames)

      {:error, _conn, reason} ->
        {:error, {:upgrade_failed, reason}, socket}
    end
  end

  defp process_responses(%{websocket: nil} = socket, [{:data, ref, _data} | rest], acc_frames)
       when socket.ref == ref do
    process_responses(socket, rest, acc_frames)
  end

  defp process_responses(socket, [{:data, ref, data} | rest], acc_frames)
       when socket.ref == ref do
    case Mint.WebSocket.decode(socket.websocket, data) do
      {:ok, ws, frames} ->
        next_socket = %{socket | websocket: ws}
        process_responses(next_socket, rest, Enum.reverse(frames) ++ acc_frames)

      {:error, ws, reason} ->
        {:error, {:decode_failed, reason}, %{socket | websocket: ws}}
    end
  end

  defp process_responses(socket, [_other | rest], acc_frames) do
    process_responses(socket, rest, acc_frames)
  end
end
