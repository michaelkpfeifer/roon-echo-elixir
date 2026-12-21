defmodule RoonBackend.Server.BackoffTest do
  use ExUnit.Case, async: true

  alias RoonBackend.Server.Backoff

  test "delay doubles with every attempt" do
    assert Enum.map(0..3, &Backoff.delay(&1, 500, 30_000)) == [500, 1_000, 2_000, 4_000]
  end

  test "delay is capped at the maximum" do
    assert Backoff.delay(10, 500, 30_000) == 30_000
    assert Backoff.delay(10_000, 500, 30_000) == 30_000
  end

  test "jitter stays between (1 - ratio) * delay and delay" do
    for _ <- 1..200 do
      assert Backoff.jitter(1_000, 0.2) in 800..1_000
    end
  end
end
