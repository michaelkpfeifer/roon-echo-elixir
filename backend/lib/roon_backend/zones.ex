defmodule RoonBackend.Zones do
  @moduledoc """
  The state of the Roon zones, built from `subscribe_zones` events.
  """

  @type zone_id :: String.t()
  @type t :: %{zone_id() => map()}

  @spec new() :: t()
  def new do
    %{}
  end

  @spec apply_event(t(), String.t(), map()) :: t()
  def apply_event(_zones, "Subscribed", %{"zones" => zones}) when is_list(zones) do
    Map.new(zones, &{&1["zone_id"], &1})
  end

  def apply_event(zones, "Changed", body) when is_map(body) do
    zones
    |> put_zones(body["zones_added"])
    |> put_zones(body["zones_changed"])
    |> remove_zones(body["zones_removed"])
    |> apply_seek(body["zones_seek_changed"])
  end

  defp put_zones(zones, nil) do
    zones
  end

  defp put_zones(zones, list) when is_list(list) do
    Enum.reduce(list, zones, &Map.put(&2, &1["zone_id"], &1))
  end

  defp remove_zones(zones, nil) do
    zones
  end

  defp remove_zones(zones, ids) when is_list(ids) do
    Map.drop(zones, ids)
  end

  defp apply_seek(zones, nil) do
    zones
  end

  defp apply_seek(zones, changes) when is_list(changes) do
    Enum.reduce(changes, zones, fn %{"zone_id" => id} = change, acc ->
      case acc do
        %{^id => zone} -> Map.put(acc, id, merge_seek(zone, change))
        _ -> acc
      end
    end)
  end

  defp merge_seek(zone, change) do
    zone = Map.put(zone, "queue_time_remaining", change["queue_time_remaining"])

    case zone do
      %{"now_playing" => np} ->
        Map.put(zone, "now_playing", Map.put(np, "seek_position", change["seek_position"]))

      _ ->
        zone
    end
  end
end
