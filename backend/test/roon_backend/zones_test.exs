defmodule RoonBackend.ZonesTest do
  use ExUnit.Case, async: true

  alias RoonBackend.Zones

  @node %{"zone_id" => "z-node", "display_name" => "NODE", "state" => "stopped"}

  @wiim %{
    "zone_id" => "z-wiim",
    "display_name" => "WiiM",
    "state" => "playing",
    "queue_time_remaining" => 3312,
    "now_playing" => %{"seek_position" => 12, "length" => 433}
  }

  defp subscribed do
    Zones.apply_event(Zones.new(), "Subscribed", %{"zones" => [@node, @wiim]})
  end

  describe "Subscribed" do
    test "indexes the zones by zone_id" do
      assert %{"z-node" => @node, "z-wiim" => @wiim} == subscribed()
    end

    test "replaces earlier state" do
      zones = Zones.apply_event(subscribed(), "Subscribed", %{"zones" => [@node]})

      assert Map.keys(zones) == ["z-node"]
    end
  end

  describe "Changed" do
    test "zones_added adds a zone" do
      new = %{"zone_id" => "z-new", "state" => "stopped"}
      zones = Zones.apply_event(subscribed(), "Changed", %{"zones_added" => [new]})

      assert zones["z-new"] == new
    end

    test "zones_changed replaces a zone" do
      changed = %{@wiim | "state" => "paused"}
      zones = Zones.apply_event(subscribed(), "Changed", %{"zones_changed" => [changed]})

      assert zones["z-wiim"]["state"] == "paused"
    end

    test "zones_removed removes a zone" do
      zones = Zones.apply_event(subscribed(), "Changed", %{"zones_removed" => ["z-node"]})

      assert Map.keys(zones) == ["z-wiim"]
    end

    test "zones_seek_changed updates seek position and remaining queue time" do
      body = %{
        "zones_seek_changed" => [
          %{"zone_id" => "z-wiim", "queue_time_remaining" => 3311, "seek_position" => 13}
        ]
      }

      zone = Zones.apply_event(subscribed(), "Changed", body)["z-wiim"]

      assert zone["queue_time_remaining"] == 3311
      assert zone["now_playing"]["seek_position"] == 13
      assert zone["now_playing"]["length"] == 433
      assert zone["state"] == "playing"
    end

    test "zones_seek_changed for an unknown zone is ignored" do
      body = %{"zones_seek_changed" => [%{"zone_id" => "nope", "seek_position" => 1}]}

      assert Zones.apply_event(subscribed(), "Changed", body) == subscribed()
    end

    test "zones_seek_changed for a zone that is not playing is ignored" do
      body = %{
        "zones_seek_changed" => [
          %{"zone_id" => "z-node", "queue_time_remaining" => 3311, "seek_position" => 13}
        ]
      }

      zone = Zones.apply_event(subscribed(), "Changed", body)["z-node"]

      assert zone["now_playing"] == nil
    end

    test "a Changed body with none of the known keys changes nothing" do
      assert Zones.apply_event(subscribed(), "Changed", %{}) == subscribed()
    end
  end
end
