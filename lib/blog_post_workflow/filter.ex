defmodule BlogPostWorkflow.Filter do
  @moduledoc """
  Comment filters, date filters, and duplicate removal.
  """

  alias BlogPostWorkflow.Options
  alias BlogPostWorkflow.Post

  @doc """
  Returns true when the raw item should be dropped by a comment filter.

  `raw` has atom keys `:link`, `:title`, `:author`.
  """
  @spec comment?(map(), Options.t()) :: boolean()
  def comment?(raw, %Options{filter_comments: filters}) when map_size(filters) > 0 do
    link = string_field(raw, :link)
    title = string_field(raw, :title)
    author = string_field(raw, :author)

    Enum.any?(filters, fn {source, pattern} ->
      host_matches?(link, source) and
        String.starts_with?(title, String.replace(pattern, "$author", author))
    end)
  end

  def comment?(_raw, %Options{}), do: false

  @doc """
  Returns true when a post with the given date passes `filter_dates`.

  A missing date always passes.
  """
  @spec date?(DateTime.t() | nil, Options.t(), DateTime.t()) :: boolean()
  def date?(nil, %Options{}, %DateTime{}), do: true
  def date?(_date, %Options{filter_dates: nil}, %DateTime{}), do: true

  def date?(%DateTime{} = date, %Options{filter_dates: {:days_ago, days}}, %DateTime{} = now) do
    cutoff = DateTime.shift(now, day: -days)
    DateTime.compare(date, cutoff) != :lt
  end

  def date?(%DateTime{} = date, %Options{filter_dates: :current_month}, %DateTime{} = now) do
    date.month == now.month and date.year == now.year
  end

  def date?(%DateTime{} = date, %Options{filter_dates: :current_year}, %DateTime{} = now) do
    date.year == now.year
  end

  @doc """
  Removes duplicate posts across the whole list, keeping the first one.

  Two posts are duplicates when their trimmed title or trimmed description was
  already seen. Empty titles and descriptions are never treated as duplicates.
  """
  @spec remove_duplicates([Post.t()]) :: [Post.t()]
  def remove_duplicates(posts) when is_list(posts) do
    {kept, _seen} =
      Enum.reduce(posts, {[], %{titles: MapSet.new(), descriptions: MapSet.new()}}, fn post,
                                                                                       {kept,
                                                                                        seen} ->
        title = String.trim(post.title)
        description = String.trim(post.description)

        duplicate? =
          (title != "" and MapSet.member?(seen.titles, title)) or
            (description != "" and MapSet.member?(seen.descriptions, description))

        if duplicate? do
          {kept, seen}
        else
          seen = %{
            titles: add_if_present(seen.titles, title),
            descriptions: add_if_present(seen.descriptions, description)
          }

          {[post | kept], seen}
        end
      end)

    Enum.reverse(kept)
  end

  defp add_if_present(set, ""), do: set
  defp add_if_present(set, value), do: MapSet.put(set, value)

  defp host_matches?(link, :stackoverflow), do: host(link) == "stackoverflow.com"
  defp host_matches?(link, :stackexchange), do: host(link) == "stackexchange.com"

  defp host(link) do
    case URI.new(link) do
      {:ok, %URI{host: host}} when is_binary(host) and host != "" -> String.downcase(host)
      _ -> nil
    end
  end

  defp string_field(raw, key) do
    case Map.get(raw, key) do
      value when is_binary(value) -> value
      _ -> ""
    end
  end
end
