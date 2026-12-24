defmodule RoonBackend.ZonesTest do
  use ExUnit.Case, async: true

  alias RoonBackend.Moo.Protocol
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

  describe "real event sequences" do
    test "grouping adds the combined zone and removes the member zones" do
      # contains z-node and z-wiim
      zones = subscribed()

      body = %{
        "zones_added" => [
          %{"zone_id" => "z-group", "display_name" => "WiiM + 1", "state" => "stopped"}
        ],
        "zones_removed" => ["z-node", "z-wiim"]
      }

      assert Map.keys(Zones.apply_event(zones, "Changed", body)) == ["z-group"]
    end

    test "ungrouping restores the member zones and removes the combined zone" do
      grouped =
        Zones.apply_event(Zones.new(), "Subscribed", %{
          "zones" => [%{"zone_id" => "z-group", "state" => "stopped"}]
        })

      body = %{
        "zones_added" => [
          %{"zone_id" => "z-node", "state" => "stopped"},
          %{"zone_id" => "z-wiim", "state" => "stopped"}
        ],
        "zones_removed" => ["z-group"]
      }

      assert Map.keys(Zones.apply_event(grouped, "Changed", body)) == ["z-node", "z-wiim"]
    end

    test "pausing replaces the zone, including the seek position in now_playing" do
      paused = %{
        @wiim
        | "state" => "paused",
          "now_playing" => %{"seek_position" => 65, "length" => 320}
      }

      zone = Zones.apply_event(subscribed(), "Changed", %{"zones_changed" => [paused]})["z-wiim"]

      assert zone["state"] == "paused"
      assert zone["now_playing"]["seek_position"] == 65
    end

    test "a zone without volume or now_playing is stored unchanged" do
      phone = %{
        "zone_id" => "z-phone",
        "outputs" => [%{"output_id" => "o1"}],
        "state" => "stopped"
      }

      zones = Zones.apply_event(Zones.new(), "Changed", %{"zones_added" => [phone]})

      assert zones["z-phone"] == phone
    end

    test "a captured zones_changed frame goes through Protocol and Zones" do
      raw = File.read!("test/support/fixtures/roon_backend/zones_changed_paused.moo")

      assert {:response, "2", "CONTINUE", "Changed", body} = Protocol.classify_frame(raw)
      zones = Zones.apply_event(Zones.new(), "Changed", body)

      assert %{"1601f4f798ff1773c83b77e489eaff98f7f4" => %{"state" => "paused"}} = zones
    end

    test "a frame with only zones_removed removes just that zone" do
      raw = File.read!("test/support/fixtures/roon_backend/zones_removed_only.moo")

      assert {:response, "2", "CONTINUE", "Changed", body} = Protocol.classify_frame(raw)

      phone = %{"zone_id" => "16017e5b0398784c20a965530ed583cbc594", "state" => "stopped"}
      zones = Zones.apply_event(subscribed(), "Changed", %{"zones_added" => [phone]})
      assert Map.has_key?(zones, "16017e5b0398784c20a965530ed583cbc594")

      zones = Zones.apply_event(zones, "Changed", body)
      refute Map.has_key?(zones, "16017e5b0398784c20a965530ed583cbc594")
      assert Map.keys(zones) |> Enum.sort() == ["z-node", "z-wiim"]
    end
  end
end
