defmodule RoonBackend.Browse do
  @moduledoc "Pure functions for interpreting browse results."

  @track_title ~r/^(?:(?<disc>\d+)-)?(?<number>\d+)\.?\s+(?<name>.*)$/s

  def album(item) do
    %{title: item["title"], album_artist: item["subtitle"], image_key: item["image_key"]}
  end

  def tracks(items) do
    items
    |> Enum.reject(&(&1["title"] == "Play Album"))
    |> Enum.with_index(1)
    |> Enum.map(fn {item, position} ->
      Map.merge(
        %{position: position, title: item["title"], artist: item["subtitle"]},
        parse_track_title(item["title"])
      )
    end)
    |> default_disc()
  end

  defp default_disc(tracks) do
    if Enum.all?(tracks, &is_nil(&1.disc)),
      do: Enum.map(tracks, &%{&1 | disc: 1}),
      else: tracks
  end

  def parse_track_title(title) do
    case Regex.named_captures(@track_title, title) do
      %{"disc" => disc, "number" => number, "name" => name} ->
        %{disc: to_int(disc), number: String.to_integer(number), name: name}

      nil ->
        %{disc: nil, number: nil, name: title}
    end
  end

  defp to_int("") do
    nil
  end

  defp to_int(string) do
    String.to_integer(string)
  end
end
