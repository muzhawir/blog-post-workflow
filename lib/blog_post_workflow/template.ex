defmodule BlogPostWorkflow.Template do
  @moduledoc """
  Renders posts into the README block with the default or a custom template.
  """

  alias BlogPostWorkflow.DateFormat
  alias BlogPostWorkflow.Options
  alias BlogPostWorkflow.Post

  @doc """
  Renders the post list block.

  `ctx` is a map with `:now` (`DateTime`), `:repo` (`GITHUB_REPOSITORY`), and
  `:actions` (boolean, whether running in GitHub Actions).
  """
  @spec render([Post.t()], Options.t(), map()) :: String.t()
  def render(posts, %Options{} = options, ctx) when is_list(posts) and is_map(ctx) do
    if options.template == "default" do
      render_default(posts)
    else
      params = %{
        random: extract_params(options.template, "randomEmoji"),
        key: extract_params(options.template, "emojiKey")
      }

      posts
      |> Enum.with_index()
      |> Enum.map_join(fn {post, index} ->
        render_post(post, index, options, params, ctx)
      end)
    end
  end

  defp render_default([]), do: ""

  defp render_default(posts) do
    lines = Enum.map_join(posts, "\n", fn post -> "- [#{post.title}](#{post.url})" end)
    "\n" <> lines <> "\n"
  end

  defp render_post(post, index, options, params, ctx) do
    emoji = emoji_state(index, params, options, ctx)

    vars = %{
      "title" => post.title,
      "url" => post.url,
      "description" => post.description,
      "date" => format_date(post.date, options.date_format, ctx.now),
      "counter" => Integer.to_string(index + 1),
      "feedName" => post.feed_name || "",
      "categories" => render_categories(post.categories, options.categories_template),
      "newline" => "\n"
    }

    vars =
      Enum.reduce(options.custom_tags, vars, fn {variable, _tag}, acc ->
        Map.put(acc, variable, "")
      end)

    vars = Enum.reduce(post.custom, vars, fn {key, value}, acc -> Map.put(acc, key, value) end)

    scan(options.template, vars, emoji, [])
  end

  defp format_date(nil, _mask, _now), do: ""

  # Emoji parameters and selection
  defp format_date(%DateTime{} = date, mask, now) do
    DateFormat.format(date, mask, now)
  end

  defp render_categories(categories, "default") do
    Enum.join(categories, ", ")
  end

  defp render_categories(categories, template) when is_binary(template) do
    Enum.map_join(categories, fn category ->
      Regex.replace(~r/\$category\b/, template, fn _match -> category end)
    end)
  end

  defp extract_params(template, key) do
    prefix = "$" <> key <> "("

    case :binary.match(template, prefix) do
      :nomatch ->
        nil

      {pos, len} ->
        tail = binary_part(template, pos + len, byte_size(template) - pos - len)

        case :binary.match(tail, ")") do
          :nomatch ->
            nil

          {close, 1} ->
            inner = binary_part(tail, 0, close)
            inner |> String.split(",") |> Enum.map(&String.trim/1)
        end
    end
  end

  defp emoji_state(index, params, options, ctx) do
    random =
      if is_list(params.random) do
        choose_random(index, params.random, options, ctx)
      end

    key =
      if is_list(params.key) and params.key != [] do
        Enum.at(params.key, rem(index, length(params.key)))
      end

    %{random: random, key: key}
  end

  defp choose_random(index, choices, %Options{} = options, ctx) do
    # Single-pass template scanner
    seed = seed_base(options, ctx) <> Integer.to_string(index)
    hash = :crypto.hash(:sha256, "blog-post-workflow:" <> seed)
    <<number::unsigned-big-integer-size(64), _rest::binary>> = hash
    Enum.at(choices, rem(number, length(choices)))
  end

  defp seed_base(%Options{rand_seed: rand_seed}, ctx) do
    cond do
      is_binary(rand_seed) and rand_seed != "" ->
        rand_seed

      Map.get(ctx, :actions) == true and is_binary(Map.get(ctx, :repo)) and
          Map.get(ctx, :repo) != "" ->
        Map.get(ctx, :repo)

      true ->
        "example"
    end
  end

  defp scan(<<>>, _vars, _emoji, acc) do
    acc |> Enum.reverse() |> IO.iodata_to_binary()
  end

  defp scan(binary, vars, emoji, acc) do
    case :binary.match(binary, "$") do
      :nomatch ->
        acc |> Enum.reverse([binary]) |> IO.iodata_to_binary()

      {0, 1} ->
        <<_dollar, rest::binary>> = binary

        {value, remaining} = scan_token(rest, vars, emoji)
        scan(remaining, vars, emoji, [value | acc])

      {pos, 1} ->
        chunk = binary_part(binary, 0, pos)
        rest = binary_part(binary, pos, byte_size(binary) - pos)
        scan(rest, vars, emoji, [chunk | acc])
    end
  end

  defp scan_token(rest, vars, emoji) do
    case emoji_token(rest, emoji) do
      nil -> generic_token(rest, vars)
      result -> result
    end
  end

  defp emoji_token(rest, emoji) do
    cond do
      is_binary(emoji.random) and String.starts_with?(rest, "randomEmoji(") ->
        emoji_match(rest, "randomEmoji(", emoji.random)

      is_binary(emoji.key) and String.starts_with?(rest, "emojiKey(") ->
        emoji_match(rest, "emojiKey(", emoji.key)

      true ->
        nil
    end
  end

  defp emoji_match(rest, prefix, chosen) do
    case drop_emoji_args(rest, prefix) do
      {:ok, remaining} -> {chosen, remaining}
      :nomatch -> nil
    end
  end

  defp generic_token(rest, vars) do
    {identifier, remaining} = take_identifier(rest)

    cond do
      identifier == "" ->
        {"$", rest}

      Map.has_key?(vars, identifier) ->
        {Map.fetch!(vars, identifier), remaining}

      true ->
        {"$" <> identifier, remaining}
    end
  end

  defp take_identifier(<<char, _rest::binary>> = binary)
       when char in ?a..?z or char in ?A..?Z or char == ?_ do
    take_word(binary, [])
  end

  defp take_identifier(rest), do: {"", rest}

  defp take_word(<<char, rest::binary>>, acc)
       when char in ?a..?z or char in ?A..?Z or char in ?0..?9 or char == ?_ do
    take_word(rest, [char | acc])
  end

  defp take_word(rest, acc) do
    {acc |> Enum.reverse() |> List.to_string(), rest}
  end

  defp drop_emoji_args(rest, prefix) do
    prefix_len = byte_size(prefix)
    tail = binary_part(rest, prefix_len, byte_size(rest) - prefix_len)

    case :binary.match(tail, ")") do
      {pos, 1} ->
        {:ok, binary_part(tail, pos + 1, byte_size(tail) - pos - 1)}

      :nomatch ->
        :nomatch
    end
  end
end
