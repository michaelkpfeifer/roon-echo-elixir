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

  def connect(host, port, path) do
    with {:ok, conn} <-
           Mint.HTTP.connect(:http, host, port,
             protocols: [:http1],
             transport_opts: [timeout: 5_000]
           ),
         {:ok, conn, ref} <- Mint.WebSocket.upgrade(:ws, conn, path, []) do
      {:ok, %__MODULE__{conn: conn, ref: ref}}
    else
      {:error, conn, reason} ->
        Mint.HTTP.close(conn)
        {:error, reason}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec close(t()) :: :ok
  def close(%__MODULE__{conn: nil}), do: :ok

  def close(%__MODULE__{conn: conn}) do
    Mint.HTTP.close(conn)
    :ok
  end

  @spec handle_event(t(), term()) ::
          {:ok, t(), [Mint.WebSocket.frame()]}
          | {:closed, t(), [Mint.WebSocket.frame()]}
          | {:error, term(), t(), [Mint.WebSocket.frame()]}
          | :ignore
  def handle_event(%__MODULE__{conn: nil}, _msg), do: :ignore

  def handle_event(%__MODULE__{} = socket, msg) do
    case Mint.WebSocket.stream(socket.conn, msg) do
      {:ok, conn, responses} ->
        process_responses(%{socket | conn: conn}, responses, [])

      {:error, conn, reason, responses} ->
        socket = %{socket | conn: conn}

        case process_responses(socket, responses, []) do
          {:ok, socket, frames} -> transport_failure(socket, reason, frames)
          problem -> problem
        end

      :unknown ->
        :ignore
    end
  end

  defp transport_failure(socket, %Mint.TransportError{reason: :closed}, frames),
    do: {:closed, socket, frames}

  defp transport_failure(socket, reason, frames),
    do: {:error, reason, socket, frames}

  defp process_responses(socket, [], acc),
    do: {:ok, socket, Enum.reverse(acc)}

  defp process_responses(%{ref: ref} = socket, [{:status, ref, status} | rest], acc),
    do: process_responses(%{socket | status: status}, rest, acc)

  defp process_responses(%{ref: ref} = socket, [{:headers, ref, headers} | rest], acc),
    do: process_responses(%{socket | upgrade_headers: headers}, rest, acc)

  defp process_responses(%{ref: ref, status: nil} = socket, [{:done, ref} | _], acc),
    do: {:error, {:upgrade_failed, :no_status}, socket, Enum.reverse(acc)}

  defp process_responses(%{ref: ref} = socket, [{:done, ref} | rest], acc) do
    case Mint.WebSocket.new(socket.conn, ref, socket.status, socket.upgrade_headers) do
      {:ok, conn, ws} ->
        process_responses(%{socket | conn: conn, websocket: ws}, rest, acc)

      {:error, conn, reason} ->
        {:error, {:upgrade_failed, reason}, %{socket | conn: conn}, Enum.reverse(acc)}
    end
  end

  defp process_responses(%{ref: ref, websocket: nil} = socket, [{:data, ref, _data} | rest], acc),
    do: process_responses(socket, rest, acc)

  defp process_responses(%{ref: ref} = socket, [{:data, ref, data} | rest], acc) do
    case Mint.WebSocket.decode(socket.websocket, data) do
      {:ok, ws, frames} ->
        socket = %{socket | websocket: ws}
        acc = Enum.reverse(frames) ++ acc

        if Enum.any?(frames, &match?({:close, _, _}, &1)),
          do: {:closed, socket, Enum.reverse(acc)},
          else: process_responses(socket, rest, acc)

      {:error, ws, reason} ->
        {:error, {:decode_failed, reason}, %{socket | websocket: ws}, Enum.reverse(acc)}
    end
  end

  defp process_responses(%{ref: ref} = socket, [{:error, ref, reason} | _], acc),
    do: {:error, reason, socket, Enum.reverse(acc)}

  defp process_responses(socket, [unexpected | _], acc),
    do: {:error, {:unexpected_response, unexpected}, socket, Enum.reverse(acc)}

  def send_frame(%__MODULE__{websocket: nil} = socket, _frame) do
    {:error, :websocket_not_ready, socket}
  end

  def send_frame(%__MODULE__{} = socket, frame) do
    case Mint.WebSocket.encode(socket.websocket, frame) do
      {:ok, ws, data} ->
        socket = %{socket | websocket: ws}

        case Mint.WebSocket.stream_request_body(socket.conn, socket.ref, data) do
          {:ok, conn} -> {:ok, %{socket | conn: conn}}
          {:error, conn, reason} -> {:error, reason, %{socket | conn: conn}}
        end

      {:error, ws, reason} ->
        {:error, reason, %{socket | websocket: ws}}
    end
  end
end
