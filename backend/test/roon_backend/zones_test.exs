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

    @paused_body "{\"zones_changed\":[{\"zone_id\":\"1601f4f798ff1773c83b77e489eaff98f7f4\",\"display_name\":\"WiiM\",\"outputs\":[{\"output_id\":\"1701f4f798ff1773c83b77e489eaff98f7f4\",\"zone_id\":\"1601f4f798ff1773c83b77e489eaff98f7f4\",\"can_group_with_output_ids\":[\"17010e19bbbbedb74142ab9fcf4ec83f2dbb\",\"17013b5837d2ba31dfcaaf0795cbf6a08681\",\"1701f4f798ff1773c83b77e489eaff98f7f4\"],\"display_name\":\"WiiM\",\"volume\":{\"type\":\"number\",\"min\":0,\"max\":100,\"value\":70,\"step\":1,\"is_muted\":false,\"hard_limit_min\":0,\"hard_limit_max\":100,\"soft_limit\":100},\"source_controls\":[{\"control_key\":\"1\",\"display_name\":\"Linkplay Technology Inc. WiiM Ultra\",\"supports_standby\":true,\"status\":\"selected\"}]}],\"state\":\"paused\",\"is_next_allowed\":true,\"is_previous_allowed\":true,\"is_pause_allowed\":false,\"is_play_allowed\":true,\"is_seek_allowed\":true,\"queue_items_remaining\":5,\"queue_time_remaining\":2017,\"settings\":{\"loop\":\"disabled\",\"shuffle\":false,\"auto_radio\":false},\"now_playing\":{\"seek_position\":65,\"length\":320,\"one_line\":{\"line1\":\"Whisper Dub - K Wata\"},\"two_line\":{\"line1\":\"Whisper Dub\",\"line2\":\"K Wata\"},\"three_line\":{\"line1\":\"Whisper Dub\",\"line2\":\"K Wata\",\"line3\":\"Give U Space\"},\"image_key\":\"2d0b888b92ab72a34e6294b9f381da39\",\"artist_image_keys\":[\"2639a2609f16577fbea335f98084fca9\"]}}]}"

    test "a captured zones_changed frame goes through Protocol and Zones" do
      raw =
        "MOO/1 CONTINUE Changed\nContent-Type: application/json\nRequest-Id: 2\n\n" <>
          @paused_body

      assert {:response, "2", "CONTINUE", "Changed", body} = Protocol.classify_frame(raw)
      zones = Zones.apply_event(Zones.new(), "Changed", body)

      assert %{"1601f4f798ff1773c83b77e489eaff98f7f4" => %{"state" => "paused"}} = zones
    end
  end

  test "a frame with only zones_removed removes just that zone" do
    raw =
      "MOO/1 CONTINUE Changed\nContent-Type: application/json\nRequest-Id: 2\nContent-Length: 58\n\n" <>
        ~s|{"zones_removed":["16017e5b0398784c20a965530ed583cbc594"]}|

    assert {:response, "2", "CONTINUE", "Changed", body} = Protocol.classify_frame(raw)

    phone = %{"zone_id" => "16017e5b0398784c20a965530ed583cbc594", "state" => "stopped"}
    zones = Zones.apply_event(subscribed(), "Changed", %{"zones_added" => [phone]})
    assert Map.has_key?(zones, "16017e5b0398784c20a965530ed583cbc594")

    zones = Zones.apply_event(zones, "Changed", body)
    refute Map.has_key?(zones, "16017e5b0398784c20a965530ed583cbc594")
    assert Map.keys(zones) |> Enum.sort() == ["z-node", "z-wiim"]
  end
end
