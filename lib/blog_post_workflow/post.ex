defmodule BlogPostWorkflow.Post do
  @moduledoc """
  Normalizes a raw feed item into a post, applies item filters, and renders it
  for output and templates.
  """

  alias BlogPostWorkflow.Filter
  alias BlogPostWorkflow.Options

  @type t :: %__MODULE__{
          title: String.t(),
          url: String.t(),
          description: String.t(),
          categories: [String.t()],
          feed_name: String.t() | nil,
          date: DateTime.t() | nil,
          custom: %{optional(String.t()) => String.t()}
        }

  defstruct title: "",
            url: "",
            description: "",
            categories: [],
            feed_name: nil,
            date: nil,
            custom: %{}

  @months %{
    "jan" => 1,
    "feb" => 2,
    "mar" => 3,
    "apr" => 4,
    "may" => 5,
    "jun" => 6,
    "jul" => 7,
    "aug" => 8,
    "sep" => 9,
    "oct" => 10,
    "nov" => 11,
    "dec" => 12
  }

  @doc """
  Transforms a raw item into a post.

  Applies the comment filter, the date filter, item validation, trimming, and
  truncation. Duplicate removal and HTML encoding happen later on the full list.
  Returns:

    * `{:ok, post, warnings}` when the item is kept
    * `:filtered` when a comment or date filter drops it
    * `{:skip, warning}` when validation drops it (missing link)
  """
  @spec transform(map(), String.t() | nil, Options.t(), DateTime.t()) ::
          {:ok, t(), [String.t()]} | :filtered | {:skip, String.t()}
  def transform(raw, feed_name, %Options{} = options, %DateTime{} = now) when is_map(raw) do
    if Filter.comment?(raw, options) do
      :filtered
    else
      date = parse_date(Map.get(raw, :date))

      if Filter.date?(date, options, now) do
        build(raw, date, feed_name, options)
      else
        :filtered
      end
    end
  end

  defp build(raw, date, feed_name, options) do
    validation? = not options.disable_item_validation
    link = raw |> Map.get(:link) |> normalize_string() |> String.trim()

    if validation? and link == "" do
      {:skip, "Missing link for item" <> title_hint(Map.get(raw, :title))}
    else
      {title, warnings} = build_title(Map.get(raw, :title), link, validation?)
      description = raw |> Map.get(:description) |> normalize_string()
      categories = normalize_categories(Map.get(raw, :categories))
      custom = build_custom(Map.get(raw, :custom), options.custom_tags)

      post = %__MODULE__{
        title: truncate(title, options.title_max_length),
        url: link,
        description: truncate(description, options.description_max_length),
        categories: categories,
        feed_name: if(is_binary(feed_name) and feed_name != "", do: feed_name),
        date: date,
        custom: custom
      }

      {:ok, post, warnings}
    end
  end

  defp build_title(raw_title, link, validation?) do
    title = raw_title |> normalize_string() |> String.trim()

    cond do
      title != "" ->
        {title, []}

      validation? ->
        segment = link |> String.split("/") |> List.last()
        suffix = if segment in [nil, ""], do: "Post", else: segment
        {"[No Title] - " <> suffix, ["Missing title for item with link: #{link}"]}

      true ->
        {"", []}
    end
  end

  defp title_hint(raw_title) do
    title = raw_title |> normalize_string() |> String.trim()
    if title == "", do: "", else: " with title: #{title}"
  end

  defp normalize_string(value) when is_binary(value), do: value
  defp normalize_string(_value), do: ""

  defp normalize_categories(categories) when is_list(categories) do
    Enum.filter(categories, &is_binary/1)
  end

  defp normalize_categories(_categories), do: []

  defp build_custom(raw_custom, tags) when is_map(raw_custom) do
    Enum.reduce(tags, %{}, fn {variable, tag}, acc ->
      case trim_custom_value(Map.get(raw_custom, tag)) do
        nil -> acc
        value -> Map.put(acc, variable, value)
      end
    end)
  end

  defp build_custom(_raw_custom, _tags), do: %{}

  defp trim_custom_value(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp trim_custom_value(_value), do: nil

  @doc """
  HTML-escapes the title, description, and custom tag values of a post.

  Does nothing when `disable_html_encoding` is true. The URL, categories, and
  feed name are never escaped.
  """
  @spec encode_html(t(), Options.t()) :: t()
  def encode_html(%__MODULE__{} = post, %Options{disable_html_encoding: true}), do: post

  def encode_html(%__MODULE__{} = post, %Options{}) do
    %{
      post
      | title: escape_html(post.title),
        description: escape_html(post.description),
        custom: Map.new(post.custom, fn {key, value} -> {key, escape_html(value)} end)
    }
  end

  @doc """
  Escapes characters that conflict with markdown and HTML in feed content.
  """
  @spec escape_html(String.t()) :: String.t()
  def escape_html(value) when is_binary(value) do
    value
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("'", "&#39;")
    |> String.replace("\"", "&quot;")
    |> String.replace("(", "&lpar;")
    |> String.replace(")", "&rpar;")
  end

  @doc """
  Truncates a string to `max` graphemes and appends `...` when it is longer.

  A `nil` maximum leaves the string unchanged.
  """
  @spec truncate(String.t(), non_neg_integer() | nil) :: String.t()
  def truncate(value, nil) when is_binary(value), do: value

  def truncate(value, max) when is_binary(value) and is_integer(max) and max >= 0 do
    trimmed = String.trim(value)
    sliced = String.slice(trimmed, 0, max)

    if sliced == trimmed do
      trimmed
    else
      String.trim(sliced) <> "..."
    end
  end

  @doc """
  Returns the JSON-ready map for the `results` output.
  """
  @spec to_output(t(), Options.t()) :: map()
  def to_output(%__MODULE__{} = post, %Options{} = options) do
    base = %{
      "title" => post.title,
      "url" => post.url,
      "description" => post.description,
      "categories" => post.categories
    }

    base =
      if is_binary(post.feed_name) and post.feed_name != "" do
        Map.put(base, "feedName", post.feed_name)
      else
        base
      end

    base =
      Enum.reduce(post.custom, base, fn {key, value}, acc ->
        Map.put(acc, key, value)
      end)

    if options.sort_mode in [:date_asc, :date_desc] and match?(%DateTime{}, post.date) do
      Map.put(base, "date", DateTime.to_iso8601(post.date))
    else
      base
    end
  end

  @doc """
  Parses a feed date string into a UTC `DateTime`.

  Supports ISO 8601, RFC 2822/RFC 1123, and asctime. Returns `nil` when the
  value is missing or cannot be parsed.
  """
  @spec parse_date(String.t() | nil) :: DateTime.t() | nil
  def parse_date(value) when is_binary(value) do
    value = String.trim(value)

    if value == "" do
      nil
    else
      parse_iso8601(value) || parse_rfc2822(value) || parse_asctime(value) ||
        parse_http_date(value)
    end
  end

  def parse_date(_value), do: nil

  defp parse_iso8601(value) do
    case DateTime.from_iso8601(value) do
      {:ok, datetime, _offset} ->
        to_utc(datetime)

      {:error, _reason} ->
        case Date.from_iso8601(value) do
          {:ok, date} -> DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
          {:error, _reason} -> nil
        end
    end
  end

  defp to_utc(%DateTime{} = datetime) do
    {microseconds, _precision} = datetime.microsecond
    seconds = DateTime.to_unix(datetime)

    if microseconds == 0 do
      DateTime.from_unix!(seconds)
    else
      DateTime.from_unix!(seconds * 1_000_000 + microseconds, :microsecond)
    end
  end

  defp parse_rfc2822(value) do
    regex =
      ~r/^(?:[A-Za-z]{3,9},?\s*)?(?<day>\d{1,2})\s+(?<month>[A-Za-z]{3})\s+(?<year>\d{2,4})\s+(?<hour>\d{1,2}):(?<minute>\d{2})(?::(?<second>\d{2}))?\s*(?<zone>[+-]\d{4}|[A-Za-z]{1,5})?$/

    case Regex.named_captures(regex, value) do
      nil -> nil
      caps -> build_from_caps(caps)
    end
  end

  defp build_from_caps(caps) do
    month = Map.get(@months, String.downcase(caps["month"]))

    with month when is_integer(month) <- month,
         {:ok, offset} <- parse_zone(caps["zone"]) do
      year = parse_year(caps["year"])

      build_datetime(
        year,
        month,
        String.to_integer(caps["day"]),
        String.to_integer(caps["hour"]),
        String.to_integer(caps["minute"]),
        parse_optional_int(caps["second"]),
        offset
      )
    else
      nil -> nil
      :error -> nil
    end
  end

  defp parse_year(year_string) do
    year = String.to_integer(year_string)

    if byte_size(year_string) == 2 do
      if year >= 50, do: 1900 + year, else: 2000 + year
    else
      year
    end
  end

  defp parse_optional_int(""), do: 0
  defp parse_optional_int(nil), do: 0

  defp parse_optional_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} -> number
      _ -> 0
    end
  end

  defp parse_zone(nil), do: {:ok, 0}
  defp parse_zone(""), do: {:ok, 0}

  defp parse_zone(zone) when is_binary(zone) do
    upper = String.upcase(zone)

    cond do
      upper in ["GMT", "UT", "UTC", "Z"] ->
        {:ok, 0}

      Regex.match?(~r/^[+-]\d{4}$/, zone) ->
        sign = if String.starts_with?(zone, "-"), do: -1, else: 1
        <<_sign::binary-size(1), hh::binary-size(2), mm::binary-size(2)>> = zone
        {:ok, sign * (String.to_integer(hh) * 3600 + String.to_integer(mm) * 60)}

      true ->
        :error
    end
  end

  defp parse_asctime(value) do
    regex =
      ~r/^(?:[A-Za-z]{3}\s+)?(?<month>[A-Za-z]{3})\s+(?<day>\d{1,2})\s+(?<hour>\d{1,2}):(?<minute>\d{2}):(?<second>\d{2})\s+(?<year>\d{4})$/

    case Regex.named_captures(regex, value) do
      nil ->
        nil

      caps ->
        month = Map.get(@months, String.downcase(caps["month"]))

        if is_integer(month) do
          build_datetime(
            String.to_integer(caps["year"]),
            month,
            String.to_integer(caps["day"]),
            String.to_integer(caps["hour"]),
            String.to_integer(caps["minute"]),
            String.to_integer(caps["second"]),
            0
          )
        end
    end
  end

  defp parse_http_date(value) do
    case :httpd_util.convert_request_date(String.to_charlist(value)) do
      {{year, month, day}, {hour, minute, second}} ->
        build_datetime(year, month, day, hour, minute, second, 0)

      :bad_date ->
        nil
    end
  rescue
    # :httpd_util converts short, non-date strings with FunctionClauseError.
    FunctionClauseError -> nil
  end

  defp build_datetime(year, month, day, hour, minute, second, offset_seconds) do
    case NaiveDateTime.new(year, month, day, hour, minute, second) do
      {:ok, naive} ->
        epoch = naive |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix()
        DateTime.from_unix!(epoch - offset_seconds)

      {:error, _reason} ->
        nil
    end
  end
end
