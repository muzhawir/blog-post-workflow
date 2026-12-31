defmodule BlogPostWorkflow.Feed.Parser do
  @moduledoc """
  Parses Atom, RSS 0.9/1.0, and RSS 2.0 feeds into raw items using Saxy.

  Namespaces are resolved so Atom feeds work with or without a prefix, and
  custom tags match the qualified element name written in `custom_tags`.
  """

  @behaviour Saxy.Handler

  @atom_ns "http://www.w3.org/2005/Atom"
  @rss1_ns "http://purl.org/rss/1.0/"
  @dc_ns "http://purl.org/dc/elements/1.1/"
  @max_depth 256
  @max_bytes 10 * 1024 * 1024

  @type raw_item :: %{
          title: String.t() | nil,
          link: String.t() | nil,
          description: String.t() | nil,
          date: String.t() | nil,
          categories: [String.t()],
          author: String.t() | nil,
          custom: %{optional(String.t()) => String.t()}
        }

  @type result :: %{format: :atom | :rss | :rss1, items: [raw_item()]}

  @doc """
  Returns the maximum accepted XML document size in bytes.
  """
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc """
  Parses `xml` into a feed result.

  `custom_tag_names` is the list of element names (as written, with prefixes)
  to collect from each item. Returns `{:error, message}` when `xml` exceeds
  `max_bytes/0`, nests deeper than #{@max_depth} elements, is malformed, or is
  not a recognized feed.
  """
  @spec parse(String.t(), [String.t()]) :: {:ok, result()} | {:error, String.t()}
  def parse(xml, custom_tag_names \\ []) when is_binary(xml) and is_list(custom_tag_names) do
    if byte_size(xml) > @max_bytes do
      {:error, "XML document exceeds #{@max_bytes} bytes"}
    else
      parse_document(xml, custom_tag_names)
    end
  end

  defp parse_document(xml, custom_tag_names) do
    initial = %{
      format: nil,
      custom_tags: MapSet.new(custom_tag_names),
      depth: 0,
      ns_stack: [%{}],
      path: [],
      items: [],
      item: nil,
      item_depth: nil,
      child: nil,
      error: nil
    }

    case Saxy.parse_string(xml, __MODULE__, initial) do
      {:ok, state} ->
        finish(state)

      {:error, %Saxy.ParseError{} = error} ->
        {:error, "Invalid XML: " <> Exception.message(error)}
    end
  end

  defp finish(%{error: error}) when is_binary(error), do: {:error, error}
  defp finish(%{format: nil}), do: {:error, "Feed is not recognized as RSS 1.0, RSS 2.0, or Atom"}

  defp finish(state) do
    {:ok, %{format: state.format, items: Enum.reverse(state.items)}}
  end

  @impl Saxy.Handler
  def handle_event(:start_document, _prolog, state), do: {:ok, state}
  def handle_event(:end_document, _data, state), do: {:ok, state}
  def handle_event(:cdata, chars, state), do: handle_event(:characters, chars, state)

  def handle_event(:characters, chars, state) do
    case state.child do
      nil ->
        {:ok, state}

      child ->
        if collect_chars?(child, state) do
          {:ok, %{state | child: %{child | buffer: [chars | child.buffer]}}}
        else
          {:ok, state}
        end
    end
  end

  def handle_event(:start_element, _element, %{depth: depth} = state) when depth >= @max_depth do
    {:stop, %{state | error: "XML nesting exceeds maximum depth of #{@max_depth}"}}
  end

  def handle_event(:start_element, {qname, attributes}, state) do
    depth = state.depth + 1
    ns = extend_ns(hd(state.ns_stack), attributes)
    local = local_name(qname)
    uri = resolve_uri(qname, ns)

    state = %{
      state
      | depth: depth,
        ns_stack: [ns | state.ns_stack],
        path: [qname | state.path]
    }

    cond do
      depth == 1 ->
        {:ok, %{state | format: detect_format(local, uri)}}

      state.item == nil ->
        maybe_start_item(state, local, uri, depth)

      depth == state.item_depth + 1 ->
        role = field_role(state.format, local, uri, qname, state.custom_tags)

        child =
          if role do
            %{role: role, qname: qname, depth: depth, buffer: [], attrs: attributes}
          end

        {:ok, %{state | child: child}}

      true ->
        {:ok, state}
    end
  end

  def handle_event(:end_element, _qname, state) do
    depth = state.depth

    state = %{
      state
      | depth: depth - 1,
        ns_stack: tl(state.ns_stack),
        path: tl(state.path)
    }

    state =
      case state.child do
        %{depth: ^depth} -> finalize_child(state)
        _ -> state
      end

    state =
      if state.item != nil and state.item_depth == depth do
        item = finalize_item(state.item, state.format)
        %{state | items: [item | state.items], item: nil, item_depth: nil, child: nil}
      else
        state
      end

    {:ok, state}
  end

  # Namespace helpers

  defp extend_ns(current, attributes) do
    Enum.reduce(attributes, current, fn {name, value}, acc ->
      cond do
        name == "xmlns" ->
          Map.put(acc, "", value)

        String.starts_with?(name, "xmlns:") ->
          Map.put(acc, String.replace_prefix(name, "xmlns:", ""), value)

        true ->
          acc
      end
    end)
  end

  defp resolve_uri(qname, ns) do
    case String.split(qname, ":", parts: 2) do
      [prefix, _local] -> Map.get(ns, prefix)
      [_local] -> Map.get(ns, "", nil)
    end
  end

  defp local_name(qname) do
    case String.split(qname, ":", parts: 2) do
      [_prefix, local] -> local
      [local] -> local
    end
  end

  # Format and item detection

  defp detect_format("feed", uri) when uri in [nil, "", @atom_ns], do: :atom
  defp detect_format("rss", _uri), do: :rss
  defp detect_format("RDF", _uri), do: :rss1
  defp detect_format(_local, _uri), do: nil

  defp maybe_start_item(%{format: :atom} = state, "entry", uri, depth)
       when uri in [nil, "", @atom_ns] do
    {:ok, %{state | item: empty_item(), item_depth: depth}}
  end

  defp maybe_start_item(%{format: format} = state, "item", _uri, depth)
       when format in [:rss, :rss1] do
    {:ok, %{state | item: empty_item(), item_depth: depth}}
  end

  defp maybe_start_item(state, _local, _uri, _depth), do: {:ok, state}

  defp empty_item do
    %{
      title: nil,
      link: nil,
      links: [],
      description: nil,
      pub_date: nil,
      dc_date: nil,
      published: nil,
      updated: nil,
      categories: [],
      author: nil,
      custom: %{}
    }
  end

  # Field roles

  defp field_role(:atom, local, uri, qname, custom_tags) do
    role = if standard_ns?(:atom, uri), do: atom_role(local)
    role || custom_role(qname, custom_tags)
  end

  defp field_role(format, local, uri, qname, custom_tags) when format in [:rss, :rss1] do
    role =
      cond do
        uri == @dc_ns and local == "date" -> :dc_date
        uri == @dc_ns and local == "title" -> :title
        standard_ns?(format, uri) -> rss_role(local)
        true -> nil
      end

    role || custom_role(qname, custom_tags)
  end

  defp standard_ns?(:atom, uri), do: uri in [nil, "", @atom_ns]

  defp standard_ns?(format, uri) when format in [:rss, :rss1] do
    uri in [
      nil,
      "",
      @rss1_ns,
      "http://backend.userland.com/rss2",
      "http://blogs.law.harvard.edu/tech/rss"
    ]
  end

  defp atom_role("title"), do: :title
  defp atom_role("link"), do: :atom_link
  defp atom_role("content"), do: :description
  defp atom_role("published"), do: :published
  defp atom_role("updated"), do: :updated
  defp atom_role("category"), do: :category
  defp atom_role("author"), do: :author
  defp atom_role(_local), do: nil

  defp rss_role("title"), do: :title
  defp rss_role("link"), do: :link
  defp rss_role("description"), do: :description
  defp rss_role("pubDate"), do: :pub_date
  defp rss_role("category"), do: :category
  defp rss_role("author"), do: :author
  defp rss_role(_local), do: nil

  defp custom_role(qname, custom_tags) do
    if MapSet.member?(custom_tags, qname), do: {:custom, qname}
  end

  defp collect_chars?(%{role: :author} = child, %{format: :atom} = state) do
    state.depth == child.depth + 1 and local_name(hd(state.path)) == "name"
  end

  defp collect_chars?(_child, _state), do: true

  # Child finalization

  defp finalize_child(%{child: child, item: item} = state) when item != nil do
    text = child.buffer |> Enum.reverse() |> IO.iodata_to_binary()
    item = apply_field(item, child, text, state.format)
    %{state | child: nil, item: item}
  end

  defp apply_field(item, %{role: :title}, text, _format), do: put_first(item, :title, text)
  defp apply_field(item, %{role: :link}, text, _format), do: put_first(item, :link, text)

  defp apply_field(item, %{role: :description}, text, _format),
    do: put_first(item, :description, text)

  defp apply_field(item, %{role: :pub_date}, text, _format), do: put_first(item, :pub_date, text)

  defp apply_field(item, %{role: :dc_date}, text, _format), do: put_first(item, :dc_date, text)

  defp apply_field(item, %{role: :published}, text, _format),
    do: put_first(item, :published, text)

  defp apply_field(item, %{role: :updated}, text, _format), do: put_first(item, :updated, text)

  defp apply_field(item, %{role: :atom_link, attrs: attrs}, _text, _format) do
    case attribute(attrs, "href") do
      nil ->
        item

      href ->
        %{item | links: [%{href: href, rel: attribute(attrs, "rel")} | item.links]}
    end
  end

  defp apply_field(item, %{role: :category, attrs: attrs}, _text, :atom) do
    value = attribute(attrs, "term") || ""
    if value == "", do: item, else: %{item | categories: [value | item.categories]}
  end

  defp apply_field(item, %{role: :category}, text, _format) do
    if text == "", do: item, else: %{item | categories: [text | item.categories]}
  end

  defp apply_field(item, %{role: :author}, text, _format) do
    trimmed = String.trim(text)
    if trimmed == "", do: item, else: put_first_value(item, :author, trimmed)
  end

  defp apply_field(item, %{role: {:custom, tag}}, text, _format) do
    trimmed = String.trim(text)

    if trimmed == "" or Map.has_key?(item.custom, tag) do
      item
    else
      %{item | custom: Map.put(item.custom, tag, trimmed)}
    end
  end

  defp put_first(item, key, value) do
    if Map.fetch!(item, key) == nil do
      Map.put(item, key, value)
    else
      item
    end
  end

  defp put_first_value(item, key, value), do: put_first(item, key, value)

  defp attribute(attrs, name) do
    case List.keyfind(attrs, name, 0) do
      {^name, value} -> value
      nil -> nil
    end
  end

  # Item finalization

  defp finalize_item(item, format) do
    date =
      case format do
        :atom -> first_non_empty([item.published, item.updated])
        _ -> first_non_empty([item.pub_date, item.dc_date])
      end

    link =
      case format do
        :atom -> item.links |> Enum.reverse() |> choose_atom_link()
        _ -> item.link
      end

    %{
      title: item.title,
      link: link,
      description: item.description,
      date: date,
      categories: Enum.reverse(item.categories),
      author: item.author,
      custom: item.custom
    }
  end

  defp first_non_empty(values) do
    Enum.find(values, fn value ->
      is_binary(value) and String.trim(value) != ""
    end)
  end

  defp choose_atom_link(links) do
    alternate =
      Enum.find(links, fn link ->
        link.rel == "alternate" and is_binary(link.href) and link.href != ""
      end)

    chosen =
      alternate ||
        Enum.find(links, fn link -> is_binary(link.href) and link.href != "" end)

    if chosen, do: chosen.href
  end
end
