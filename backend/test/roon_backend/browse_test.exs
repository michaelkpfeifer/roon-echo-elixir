defmodule RoonBackend.BrowseTest do
  use ExUnit.Case, async: true

  alias RoonBackend.Browse

  defp item(title, subtitle \\ "Artist") do
    %{"hint" => "action_list", "title" => title, "subtitle" => subtitle, "image_key" => nil}
  end

  describe "album/1" do
    test "maps subtitle to album_artist" do
      item = %{
        "title" => "Surfer Rosa/Come on Pilgrim",
        "subtitle" => "Pixies",
        "image_key" => "0f8c",
        "item_key" => "18:1787",
        "hint" => "list"
      }

      assert Browse.album(item) ==
               %{title: "Surfer Rosa/Come on Pilgrim", album_artist: "Pixies", image_key: "0f8c"}
    end

    test "keeps a missing image_key as nil" do
      item = %{"title" => "0 REW", "subtitle" => "0 REW", "image_key" => nil}

      assert %{image_key: nil, album_artist: "0 REW"} = Browse.album(item)
    end
  end

  describe "parse_track_title/1" do
    test "single disc: number and dot" do
      assert Browse.parse_track_title("7. Hot Evening") ==
               %{disc: nil, number: 7, name: "Hot Evening"}
    end

    test "multi disc: disc-number, numbering continuing across discs" do
      assert Browse.parse_track_title("2-17 9 Samurai") ==
               %{disc: 2, number: 17, name: "9 Samurai"}
    end

    test "multi disc: numbering restarting on each disc" do
      assert Browse.parse_track_title("2-1 Where Boys Fear to Tread") ==
               %{disc: 2, number: 1, name: "Where Boys Fear to Tread"}
    end

    test "names that contain digits and punctuation are kept whole" do
      assert %{number: 5, name: "1979"} = Browse.parse_track_title("2-5 1979")

      assert %{number: 20, name: "Money Honey [feat. Warrior Queen] Remix"} =
               Browse.parse_track_title("2-20 Money Honey [feat. Warrior Queen] Remix")
    end

    test "an unnumbered title gives nils and keeps the title as the name" do
      assert Browse.parse_track_title("Hidden Track") ==
               %{disc: nil, number: nil, name: "Hidden Track"}
    end
  end

  describe "tracks/1" do
    test "drops the Play Album item and numbers the rest from 1" do
      items = [item("Play Album", nil), item("1. Bone Machine"), item("2. Break My Body")]

      assert [%{position: 1, number: 1}, %{position: 2, number: 2}] = Browse.tracks(items)
    end

    test "a song name that appears twice gets two different positions" do
      items = [
        item("Play Album", nil),
        item("12. Vamos"),
        item("13. I'm Amazed"),
        item("16. Vamos")
      ]

      vamos = Enum.filter(Browse.tracks(items), &(&1.name == "Vamos"))

      assert Enum.map(vamos, & &1.position) == [1, 3]
      assert Enum.map(vamos, & &1.number) == [12, 16]
    end

    test "keeps the track artist and the title as shown" do
      [track] = Browse.tracks([item("1. Bone Machine", "Pixies, Black Francis")])

      assert track.artist == "Pixies, Black Francis"
      assert track.title == "1. Bone Machine"
    end

    test "disc numbering across discs is preserved, position stays continuous" do
      items = [item("1-16 Stash"), item("2-17 9 Samurai")]

      assert [%{position: 1, disc: 1, number: 16}, %{position: 2, disc: 2, number: 17}] =
               Browse.tracks(items)
    end

    test "a single-disc album gets disc 1 on every track" do
      items = [item("1. Bone Machine"), item("2. Break My Body")]

      assert [%{disc: 1}, %{disc: 1}] = Browse.tracks(items)
    end

    test "a multi-disc album keeps its parsed discs" do
      items = [item("1-14 Take Me Down"), item("2-1 Where Boys Fear to Tread")]

      assert [%{disc: 1}, %{disc: 2}] = Browse.tracks(items)
    end

    test "a mixed album leaves unnumbered tracks without a disc" do
      items = [item("1-1 Intro"), item("Hidden Track")]

      assert [%{disc: 1}, %{disc: nil}] = Browse.tracks(items)
    end
  end
end
