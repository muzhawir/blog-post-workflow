defmodule BlogPostWorkflow.DateFormat do
  @moduledoc """
  Formats a UTC datetime with the `dateformat` npm token set.

  All times are UTC. A leading `UTC:` or `GMT:` is stripped, matching
  `dateformat`. Named masks are not supported.
  """

  @weekdays_short ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
  @weekdays_long ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
  @months_short [
    "Jan",
    "Feb",
    "Mar",
    "Apr",
    "May",
    "Jun",
    "Jul",
    "Aug",
    "Sep",
    "Oct",
    "Nov",
    "Dec"
  ]
  @months_long [
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December"
  ]

  @tokens ~w(dddd ddd dd d DDDD DDD mmmm mmm mm m yyyy yy HH H hh h MM M ss s tt t TT T WW W l L S N o p Z)

  @doc """
  Formats `datetime` (UTC) using `mask`, relative to `now` for `DDD`/`DDDD`.
  """
  @spec format(DateTime.t(), String.t(), DateTime.t()) :: String.t()
  def format(%DateTime{} = datetime, mask, %DateTime{} = now) when is_binary(mask) do
    mask = strip_zone_prefix(mask)
    scan(mask, datetime, now, [])
  end

  defp strip_zone_prefix("UTC:" <> rest), do: rest
  defp strip_zone_prefix("GMT:" <> rest), do: rest
  defp strip_zone_prefix(mask), do: mask

  defp scan(<<>>, _datetime, _now, acc) do
    acc |> Enum.reverse() |> IO.iodata_to_binary()
  end

  defp scan(<<quote::utf8, rest::binary>>, datetime, now, acc) when quote in [?', ?"] do
    quote_binary = <<quote::utf8>>

    case :binary.match(rest, quote_binary) do
      {pos, len} ->
        literal = binary_part(rest, 0, pos)
        remaining = binary_part(rest, pos + len, byte_size(rest) - pos - len)
        scan(remaining, datetime, now, [literal | acc])

      :nomatch ->
        scan(rest, datetime, now, [quote_binary | acc])
    end
  end

  defp scan(binary, datetime, now, acc) do
    case match_token(binary) do
      {token, rest} ->
        value = render_token(token, datetime, now)
        scan(rest, datetime, now, [value | acc])

      nil ->
        <<char::utf8, rest::binary>> = binary
        scan(rest, datetime, now, [<<char::utf8>> | acc])
    end
  end

  defp match_token(binary) do
    Enum.find_value(@tokens, fn token ->
      if String.starts_with?(binary, token) do
        rest = binary_part(binary, byte_size(token), byte_size(binary) - byte_size(token))
        {token, rest}
      end
    end)
  end

  defp render_token("d", datetime, _now), do: Integer.to_string(datetime.day)
  defp render_token("dd", datetime, _now), do: pad(datetime.day, 2)

  defp render_token("ddd", datetime, _now) do
    datetime |> DateTime.to_date() |> Date.day_of_week() |> weekday_short()
  end

  defp render_token("dddd", datetime, _now) do
    datetime |> DateTime.to_date() |> Date.day_of_week() |> weekday_long()
  end

  defp render_token("DDD", datetime, now), do: relative_day(datetime, now, :short)
  defp render_token("DDDD", datetime, now), do: relative_day(datetime, now, :long)
  defp render_token("m", datetime, _now), do: Integer.to_string(datetime.month)
  defp render_token("mm", datetime, _now), do: pad(datetime.month, 2)
  defp render_token("mmm", datetime, _now), do: Enum.at(@months_short, datetime.month - 1)
  defp render_token("mmmm", datetime, _now), do: Enum.at(@months_long, datetime.month - 1)
  defp render_token("yy", datetime, _now), do: datetime.year |> rem(100) |> pad(2)
  defp render_token("yyyy", datetime, _now), do: pad(datetime.year, 4)
  defp render_token("h", datetime, _now), do: datetime.hour |> hour12() |> Integer.to_string()
  defp render_token("hh", datetime, _now), do: datetime.hour |> hour12() |> pad(2)
  defp render_token("H", datetime, _now), do: Integer.to_string(datetime.hour)
  defp render_token("HH", datetime, _now), do: pad(datetime.hour, 2)
  defp render_token("M", datetime, _now), do: Integer.to_string(datetime.minute)
  defp render_token("MM", datetime, _now), do: pad(datetime.minute, 2)
  defp render_token("s", datetime, _now), do: Integer.to_string(datetime.second)
  defp render_token("ss", datetime, _now), do: pad(datetime.second, 2)
  defp render_token("l", datetime, _now), do: datetime |> milliseconds() |> pad(3)
  defp render_token("L", datetime, _now), do: datetime |> milliseconds() |> div(10) |> pad(2)
  defp render_token("t", datetime, _now), do: if(datetime.hour < 12, do: "a", else: "p")
  defp render_token("tt", datetime, _now), do: if(datetime.hour < 12, do: "am", else: "pm")
  defp render_token("T", datetime, _now), do: if(datetime.hour < 12, do: "A", else: "P")
  defp render_token("TT", datetime, _now), do: if(datetime.hour < 12, do: "AM", else: "PM")
  defp render_token("S", datetime, _now), do: ordinal_suffix(datetime.day)

  defp render_token("N", datetime, _now) do
    datetime |> DateTime.to_date() |> Date.day_of_week() |> Integer.to_string()
  end

  defp render_token("W", datetime, _now), do: datetime |> iso_week() |> Integer.to_string()
  defp render_token("WW", datetime, _now), do: datetime |> iso_week() |> pad(2)
  defp render_token("o", _datetime, _now), do: "+0000"
  defp render_token("p", _datetime, _now), do: "+00:00"
  defp render_token("Z", _datetime, _now), do: "UTC"

  defp relative_day(datetime, now, style) do
    date = DateTime.to_date(datetime)
    today = DateTime.to_date(now)

    case Date.diff(date, today) do
      -1 -> if style == :short, do: "Ysd", else: "Yesterday"
      0 -> if style == :short, do: "Tdy", else: "Today"
      1 -> if style == :short, do: "Tmw", else: "Tomorrow"
      _ -> render_token(if(style == :short, do: "ddd", else: "dddd"), datetime, now)
    end
  end

  defp weekday_short(1), do: Enum.at(@weekdays_short, 0)
  defp weekday_short(2), do: Enum.at(@weekdays_short, 1)
  defp weekday_short(3), do: Enum.at(@weekdays_short, 2)
  defp weekday_short(4), do: Enum.at(@weekdays_short, 3)
  defp weekday_short(5), do: Enum.at(@weekdays_short, 4)
  defp weekday_short(6), do: Enum.at(@weekdays_short, 5)
  defp weekday_short(7), do: Enum.at(@weekdays_short, 6)

  defp weekday_long(1), do: Enum.at(@weekdays_long, 0)
  defp weekday_long(2), do: Enum.at(@weekdays_long, 1)
  defp weekday_long(3), do: Enum.at(@weekdays_long, 2)
  defp weekday_long(4), do: Enum.at(@weekdays_long, 3)
  defp weekday_long(5), do: Enum.at(@weekdays_long, 4)
  defp weekday_long(6), do: Enum.at(@weekdays_long, 5)
  defp weekday_long(7), do: Enum.at(@weekdays_long, 6)

  defp hour12(hour) do
    case rem(hour, 12) do
      0 -> 12
      value -> value
    end
  end

  defp milliseconds(datetime) do
    {microseconds, _precision} = datetime.microsecond
    div(microseconds, 1000)
  end

  defp iso_week(datetime) do
    date = DateTime.to_date(datetime)
    {_year, week} = :calendar.iso_week_number({date.year, date.month, date.day})
    week
  end

  defp ordinal_suffix(day) do
    cond do
      rem(day, 100) in 11..13 -> "th"
      rem(day, 10) == 1 -> "st"
      rem(day, 10) == 2 -> "nd"
      rem(day, 10) == 3 -> "rd"
      true -> "th"
    end
  end

  defp pad(number, width) do
    number |> Integer.to_string() |> String.pad_leading(width, "0")
  end
end
