defmodule RoonBackend.Server.Backoff do
  @moduledoc """
  Exponential backoff delays for reconnecting to the Roon core.
  """

  @max_exponent 30

  @spec delay(non_neg_integer(), pos_integer(), pos_integer()) :: pos_integer()
  def delay(attempt, base, max) when attempt >= 0 do
    min(base * Integer.pow(2, min(attempt, @max_exponent)), max)
  end

  @spec jitter(pos_integer(), float()) :: pos_integer()
  def jitter(delay, ratio \\ 0.2) do
    low = round(delay * (1 - ratio))
    low + :rand.uniform(delay - low + 1) - 1
  end
end
