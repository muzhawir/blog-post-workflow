defmodule BlogPostWorkflow.Options do
  @moduledoc """
  Parsed and validated action inputs.

  Reads a map of string-keyed inputs (from `INPUTS_JSON`, `INPUT_*` environment
  variables, or CLI flags), applies defaults, and validates the values.
  """

  @type filter_date :: {:days_ago, non_neg_integer()} | :current_month | :current_year | nil

  @type t :: %__MODULE__{
          feed_list: [String.t()],
          feed_names: [String.t()],
          max_post_count: non_neg_integer(),
          readme_path: [String.t()],
          comment_tag_name: String.t(),
          template: String.t(),
          categories_template: String.t(),
          date_format: String.t(),
          custom_tags: [{String.t(), String.t()}],
          user_agent: String.t(),
          accept_header: String.t(),
          gh_token: String.t(),
          disable_sort: boolean(),
          sort_order: :asc | :desc,
          reverse_order: boolean(),
          filter_comments: %{optional(:stackoverflow | :stackexchange) => String.t()},
          filter_dates: filter_date(),
          tag_post_pre_newline: boolean(),
          title_max_length: non_neg_integer() | nil,
          description_max_length: non_neg_integer() | nil,
          disable_html_encoding: boolean(),
          disable_item_validation: boolean(),
          remove_duplicates: boolean(),
          rand_seed: String.t(),
          retry_count: non_neg_integer(),
          retry_wait_time: non_neg_integer(),
          output_only: boolean(),
          skip_commit: boolean(),
          enable_keepalive: boolean(),
          commit_message: String.t(),
          committer_username: String.t(),
          committer_email: String.t(),
          dummy_commit_message: String.t(),
          item_exec: String.t()
        }

  defstruct feed_list: [],
            feed_names: [],
            max_post_count: 5,
            readme_path: ["./README.md"],
            comment_tag_name: "BLOG-POST-LIST",
            template: "default",
            categories_template: "default",
            date_format: "UTC:ddd mmm dd yyyy h:MM TT",
            custom_tags: [],
            user_agent: "rss-parser",
            accept_header: "application/rss+xml",
            gh_token: "",
            disable_sort: false,
            sort_order: :desc,
            reverse_order: false,
            filter_comments: %{
              stackoverflow: "Comment by $author",
              stackexchange: "Comment by $author"
            },
            filter_dates: nil,
            tag_post_pre_newline: false,
            title_max_length: nil,
            description_max_length: nil,
            disable_html_encoding: false,
            disable_item_validation: false,
            remove_duplicates: false,
            rand_seed: "",
            retry_count: 0,
            retry_wait_time: 1,
            output_only: false,
            skip_commit: false,
            enable_keepalive: true,
            commit_message: "Updated with the latest blog posts",
            committer_username: "blog-post-bot",
            committer_email: "blog-post-bot@example.com",
            dummy_commit_message:
              "dummy commit to keep the repository active, see https://git.io/Jtm4V",
            item_exec: ""

  @reserved_vars ~w(title url description date counter feedName categories newline randomEmoji emojiKey)

  @input_names ~w(
    accept_header categories_template comment_tag_name commit_message committer_email
    committer_username custom_tags date_format description_max_length disable_html_encoding
    disable_item_validation disable_sort dummy_commit_message enable_keepalive feed_list
    feed_names filter_comments filter_dates gh_token item_exec max_post_count output_only
    rand_seed readme_path remove_duplicates retry_count retry_wait_time reverse_order
    skip_commit sort_order tag_post_pre_newline template title_max_length user_agent
  )

  @doc """
  Returns the accepted input names.
  """
  @spec known_inputs() :: [String.t()]
  def known_inputs, do: @input_names

  @spec parse(map()) :: {:ok, t()} | {:error, String.t()}
  def parse(inputs) when is_map(inputs) do
    inputs = normalize(inputs)

    with :ok <- check_item_exec(inputs),
         {:ok, feed_list} <- parse_feed_list(inputs),
         {:ok, feed_names} <- parse_feed_names(inputs),
         {:ok, max_post_count} <- non_neg_int(inputs, "max_post_count", 5),
         {:ok, readme_path} <- parse_readme_path(inputs),
         {:ok, comment_tag_name} <- parse_comment_tag_name(inputs),
         {:ok, template} <- string_default(inputs, "template", "default"),
         {:ok, categories_template} <- string_default(inputs, "categories_template", "default"),
         {:ok, date_format} <-
           string_default(inputs, "date_format", "UTC:ddd mmm dd yyyy h:MM TT"),
         {:ok, custom_tags} <- parse_custom_tags(inputs),
         {:ok, user_agent} <- string_default(inputs, "user_agent", "rss-parser"),
         {:ok, accept_header} <- string_default(inputs, "accept_header", "application/rss+xml"),
         {:ok, gh_token} <- string_raw(inputs, "gh_token", ""),
         {:ok, disable_sort} <- bool(inputs, "disable_sort", false),
         {:ok, sort_order} <- parse_sort_order(inputs),
         {:ok, reverse_order} <- bool(inputs, "reverse_order", false),
         {:ok, filter_comments} <- parse_filter_comments(inputs),
         {:ok, filter_dates} <- parse_filter_dates(inputs),
         {:ok, tag_post_pre_newline} <- bool(inputs, "tag_post_pre_newline", false),
         {:ok, title_max_length} <- optional_length(inputs, "title_max_length"),
         {:ok, description_max_length} <- optional_length(inputs, "description_max_length"),
         {:ok, disable_html_encoding} <- bool(inputs, "disable_html_encoding", false),
         {:ok, disable_item_validation} <- bool(inputs, "disable_item_validation", false),
         {:ok, remove_duplicates} <- bool(inputs, "remove_duplicates", false),
         {:ok, rand_seed} <- string_raw(inputs, "rand_seed", ""),
         {:ok, retry_count} <- non_neg_int(inputs, "retry_count", 0),
         {:ok, retry_wait_time} <- non_neg_int(inputs, "retry_wait_time", 1),
         {:ok, output_only} <- bool(inputs, "output_only", false),
         {:ok, skip_commit} <- bool(inputs, "skip_commit", false),
         {:ok, enable_keepalive} <- bool(inputs, "enable_keepalive", true),
         {:ok, commit_message} <-
           string_default(inputs, "commit_message", "Updated with the latest blog posts"),
         {:ok, committer_username} <-
           string_default(inputs, "committer_username", "blog-post-bot"),
         {:ok, committer_email} <-
           string_default(inputs, "committer_email", "blog-post-bot@example.com"),
         {:ok, dummy_commit_message} <-
           string_default(
             inputs,
             "dummy_commit_message",
             "dummy commit to keep the repository active, see https://git.io/Jtm4V"
           ) do
      {:ok,
       %__MODULE__{
         feed_list: feed_list,
         feed_names: feed_names,
         max_post_count: max_post_count,
         readme_path: readme_path,
         comment_tag_name: comment_tag_name,
         template: template,
         categories_template: categories_template,
         date_format: date_format,
         custom_tags: custom_tags,
         user_agent: user_agent,
         accept_header: accept_header,
         gh_token: gh_token,
         disable_sort: disable_sort,
         sort_order: sort_order,
         reverse_order: reverse_order,
         filter_comments: filter_comments,
         filter_dates: filter_dates,
         tag_post_pre_newline: tag_post_pre_newline,
         title_max_length: title_max_length,
         description_max_length: description_max_length,
         disable_html_encoding: disable_html_encoding,
         disable_item_validation: disable_item_validation,
         remove_duplicates: remove_duplicates,
         rand_seed: rand_seed,
         retry_count: retry_count,
         retry_wait_time: retry_wait_time,
         output_only: output_only,
         skip_commit: skip_commit,
         enable_keepalive: enable_keepalive,
         commit_message: commit_message,
         committer_username: committer_username,
         committer_email: committer_email,
         dummy_commit_message: dummy_commit_message
       }}
    end
  end

  defp normalize(inputs) do
    Map.new(inputs, fn {key, value} -> {to_string(key), value} end)
  end

  defp check_item_exec(inputs) do
    case string_raw(inputs, "item_exec", "") do
      {:ok, ""} ->
        :ok

      {:ok, _value} ->
        {:error, "item_exec is not supported in the Elixir version; remove it from the workflow"}

      {:error, _} = error ->
        error
    end
  end

  defp parse_feed_list(inputs) do
    case Map.fetch(inputs, "feed_list") do
      {:ok, value} when is_binary(value) -> validate_feed_list(value)
      {:ok, nil} -> {:error, "feed_list is required"}
      {:ok, other} -> {:error, "feed_list must be a string, got: #{inspect(other)}"}
      :error -> {:error, "feed_list is required"}
    end
  end

  defp validate_feed_list(value) do
    urls = value |> String.split(",") |> Enum.map(&String.trim/1)

    cond do
      Enum.all?(urls, &(&1 == "")) -> {:error, "feed_list is required"}
      Enum.any?(urls, &(&1 == "")) -> {:error, "feed_list contains an empty entry"}
      true -> validate_feed_urls(urls)
    end
  end

  defp validate_feed_urls(urls) do
    case Enum.find(urls, &(not valid_url?(&1))) do
      nil -> {:ok, urls}
      bad -> {:error, "feed_list contains an invalid URL: #{inspect(bad)}"}
    end
  end

  defp valid_url?(url) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host} when scheme in ["http", "https"] and is_binary(host) ->
        host != ""

      _ ->
        false
    end
  rescue
    _ -> false
  end

  defp parse_feed_names(inputs) do
    case string_raw(inputs, "feed_names", "") do
      {:ok, ""} ->
        {:ok, []}

      {:ok, value} ->
        {:ok, value |> String.split(",") |> Enum.map(&String.trim/1)}

      {:error, _} = error ->
        error
    end
  end

  defp parse_readme_path(inputs) do
    with {:ok, value} <- string_default(inputs, "readme_path", "./README.md") do
      paths = value |> String.split(",") |> Enum.map(&String.trim/1)

      if Enum.any?(paths, &(&1 == "")) do
        {:error, "readme_path contains an empty path"}
      else
        {:ok, paths}
      end
    end
  end

  defp parse_comment_tag_name(inputs) do
    with {:ok, value} <- string_default(inputs, "comment_tag_name", "BLOG-POST-LIST") do
      if String.contains?(value, ["\n", "\r", "\t", " "]) do
        {:error, "comment_tag_name must not contain whitespace"}
      else
        {:ok, value}
      end
    end
  end

  defp parse_sort_order(inputs) do
    case Map.fetch(inputs, "sort_order") do
      :error -> {:ok, :desc}
      {:ok, nil} -> {:ok, :desc}
      {:ok, "asc"} -> {:ok, :asc}
      {:ok, "desc"} -> {:ok, :desc}
      {:ok, other} -> {:error, "sort_order must be \"asc\" or \"desc\", got: #{inspect(other)}"}
    end
  end

  defp parse_custom_tags(inputs) do
    with {:ok, value} <- string_raw(inputs, "custom_tags", "") do
      entries = value |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
      collect_custom_tags(entries)
    end
  end

  defp collect_custom_tags(entries) do
    result =
      Enum.reduce_while(entries, {:ok, []}, fn entry, {:ok, acc} ->
        case parse_custom_tag(entry, acc) do
          {:ok, tag} -> {:cont, {:ok, [tag | acc]}}
          {:error, _} = error -> {:halt, error}
        end
      end)

    case result do
      {:ok, tags} -> {:ok, Enum.reverse(tags)}
      {:error, _} = error -> error
    end
  end

  defp parse_custom_tag(entry, acc) do
    parts = String.split(entry, "/")

    if length(parts) != 3 or List.last(parts) != "" do
      {:error, "custom_tags entry must look like variableName/tagName/: #{inspect(entry)}"}
    else
      [var, tag, _] = parts
      var = String.trim(var)
      tag = String.trim(tag)

      cond do
        not Regex.match?(~r/^[A-Za-z_][A-Za-z0-9_]*$/, var) ->
          {:error, "custom_tags variable name is invalid: #{inspect(var)}"}

        var in @reserved_vars ->
          {:error, "custom_tags variable name is reserved: #{inspect(var)}"}

        Enum.any?(acc, fn {existing, _} -> existing == var end) ->
          {:error, "custom_tags variable name is duplicated: #{inspect(var)}"}

        tag == "" or String.contains?(tag, [" ", "\t", "\n", "\r", "/", ","]) ->
          {:error, "custom_tags tag name is invalid: #{inspect(tag)}"}

        true ->
          {:ok, {var, tag}}
      end
    end
  end

  @comment_sources %{"stackoverflow" => :stackoverflow, "stackexchange" => :stackexchange}
  @default_comment_patterns %{
    stackoverflow: "Comment by $author",
    stackexchange: "Comment by $author"
  }

  defp parse_filter_comments(inputs) do
    with {:ok, raw} <-
           string_raw(
             inputs,
             "filter_comments",
             "stackoverflow/Comment by $author/,stackexchange/Comment by $author/"
           ) do
      entries = raw |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
      build_filter_comments(entries)
    end
  end

  defp build_filter_comments(entries) do
    {patterns, enabled} =
      Enum.reduce(entries, {@default_comment_patterns, MapSet.new()}, &comment_filter_step/2)

    {:ok, Map.take(patterns, MapSet.to_list(enabled))}
  end

  defp comment_filter_step(entry, {patterns, enabled}) do
    parts = String.split(entry, "/")
    source_name = List.first(parts)

    cond do
      length(parts) == 3 and List.last(parts) == "" and
          Map.has_key?(@comment_sources, source_name) ->
        source = Map.fetch!(@comment_sources, source_name)
        {Map.put(patterns, source, Enum.at(parts, 1)), MapSet.put(enabled, source)}

      Map.has_key?(@comment_sources, entry) ->
        source = Map.fetch!(@comment_sources, entry)
        {patterns, MapSet.put(enabled, source)}

      true ->
        {patterns, enabled}
    end
  end

  defp parse_filter_dates(inputs) do
    with {:ok, value} <- string_raw(inputs, "filter_dates", "") do
      parse_filter_date_value(value)
    end
  end

  defp parse_filter_date_value(value) do
    trimmed = String.trim(value)

    cond do
      trimmed == "" -> {:ok, nil}
      trimmed == "currentMonth" -> {:ok, :current_month}
      trimmed == "currentYear" -> {:ok, :current_year}
      true -> parse_days_ago(trimmed, value)
    end
  end

  defp parse_days_ago(trimmed, original) do
    case Regex.run(~r/^daysAgo\/(\d+)\/?$/, trimmed) do
      [_, days] ->
        {:ok, {:days_ago, String.to_integer(days)}}

      nil ->
        {:error,
         "filter_dates is invalid: #{inspect(original)} (use daysAgo/N/, currentMonth, or currentYear)"}
    end
  end

  defp optional_length(inputs, key) do
    case Map.fetch(inputs, key) do
      :error -> {:ok, nil}
      {:ok, nil} -> {:ok, nil}
      {:ok, ""} -> {:ok, nil}
      {:ok, value} when is_integer(value) and value >= 0 -> {:ok, value}
      {:ok, value} when is_binary(value) -> parse_non_neg_int(key, value)
      {:ok, other} -> {:error, "#{key} must be a non-negative integer, got: #{inspect(other)}"}
    end
  end

  defp non_neg_int(inputs, key, default) do
    case Map.fetch(inputs, key) do
      :error -> {:ok, default}
      {:ok, nil} -> {:ok, default}
      {:ok, value} when is_integer(value) and value >= 0 -> {:ok, value}
      {:ok, value} when is_binary(value) -> parse_non_neg_int(key, value)
      {:ok, other} -> {:error, "#{key} must be a non-negative integer, got: #{inspect(other)}"}
    end
  end

  defp parse_non_neg_int(key, value) do
    case Integer.parse(String.trim(value)) do
      {number, ""} when number >= 0 ->
        {:ok, number}

      _ ->
        {:error, "#{key} must be a non-negative integer, got: #{inspect(value)}"}
    end
  end

  defp bool(inputs, key, default) do
    case Map.fetch(inputs, key) do
      :error -> {:ok, default}
      {:ok, nil} -> {:ok, default}
      {:ok, true} -> {:ok, true}
      {:ok, false} -> {:ok, false}
      {:ok, "true"} -> {:ok, true}
      {:ok, "false"} -> {:ok, false}
      {:ok, other} -> {:error, "#{key} must be \"true\" or \"false\", got: #{inspect(other)}"}
    end
  end

  # An empty string falls back to the default.
  defp string_default(inputs, key, default) do
    case Map.fetch(inputs, key) do
      :error ->
        {:ok, default}

      {:ok, nil} ->
        {:ok, default}

      {:ok, ""} ->
        {:ok, default}

      {:ok, value} when is_binary(value) ->
        {:ok, value}

      {:ok, other} ->
        {:error, "#{key} must be a string, got: #{inspect(other)}"}
    end
  end

  # An empty string is kept as-is.
  defp string_raw(inputs, key, default) do
    case Map.fetch(inputs, key) do
      :error -> {:ok, default}
      {:ok, nil} -> {:ok, default}
      {:ok, value} when is_binary(value) -> {:ok, value}
      {:ok, other} -> {:error, "#{key} must be a string, got: #{inspect(other)}"}
    end
  end
end
