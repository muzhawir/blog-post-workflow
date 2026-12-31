defmodule BlogPostWorkflow.DateFormatTest do
  use ExUnit.Case, async: true

  alias BlogPostWorkflow.DateFormat

  @datetime ~U[2026-12-31 07:05:09.123Z]
  @now ~U[2026-12-15 12:00:00Z]

  test "formats the default mask" do
    assert DateFormat.format(@datetime, "UTC:ddd mmm dd yyyy h:MM TT", @now) ==
             "Thu Dec 31 2026 7:05 AM"

    assert DateFormat.format(@datetime, "GMT:ddd mmm dd yyyy h:MM TT", @now) ==
             "Thu Dec 31 2026 7:05 AM"

    assert DateFormat.format(@datetime, "ddd mmm dd yyyy h:MM TT", @now) ==
             "Thu Dec 31 2026 7:05 AM"
  end

  test "formats every supported token" do
    mask = "d dd ddd dddd m mm mmm mmmm yy yyyy h hh H HH M MM s ss l L t tt T TT S N W WW o p Z"

    assert DateFormat.format(@datetime, mask, @now) ==
             "31 31 Thu Thursday 12 12 Dec December 26 2026 7 07 7 07 5 05 9 09 123 12 a am A AM st 4 53 53 +0000 +00:00 UTC"
  end

  test "handles 12-hour clock at midnight, noon, and afternoon" do
    midnight = ~U[2026-12-31 00:30:00Z]
    noon = ~U[2026-12-31 12:30:00Z]
    afternoon = ~U[2026-12-31 13:00:00Z]

    assert DateFormat.format(midnight, "h:MM tt", @now) == "12:30 am"
    assert DateFormat.format(noon, "h:MM tt", @now) == "12:30 pm"
    assert DateFormat.format(afternoon, "hh:MM tt", @now) == "01:00 pm"
    assert DateFormat.format(afternoon, "H:MM", @now) == "13:00"
  end

  test "formats relative days for DDD and DDDD" do
    yesterday = ~U[2026-12-14 08:00:00Z]
    today = ~U[2026-12-15 08:00:00Z]
    tomorrow = ~U[2026-12-16 08:00:00Z]
    far = ~U[2026-12-10 08:00:00Z]

    assert DateFormat.format(yesterday, "DDD DDDD", @now) == "Ysd Yesterday"
    assert DateFormat.format(today, "DDD DDDD", @now) == "Tdy Today"
    assert DateFormat.format(tomorrow, "DDD DDDD", @now) == "Tmw Tomorrow"
    assert DateFormat.format(far, "DDD DDDD", @now) == "Thu Thursday"
  end

  test "keeps quoted literals and unknown characters" do
    assert DateFormat.format(@datetime, "yyyy 'year' mm", @now) == "2026 year 12"
    assert DateFormat.format(@datetime, ~s(yyyy "Q" mm), @now) == "2026 Q 12"
    assert DateFormat.format(@datetime, "yyyy z", @now) == "2026 z"
    assert DateFormat.format(@datetime, "'abc", @now) == "'abc"
  end

  test "handles month names and weekday names at boundaries" do
    january = ~U[2026-01-04 00:00:00Z]
    assert DateFormat.format(january, "ddd mmmm d yyyy", @now) == "Sun January 4 2026"
    assert DateFormat.format(january, "N W WW", @now) == "7 1 01"
  end
end
