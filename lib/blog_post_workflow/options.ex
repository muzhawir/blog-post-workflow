defmodule BlogPostWorkflow.Options do
  @moduledoc """
  Parsed and validated action inputs.

  Reads a map of string-keyed inputs (from `INPUTS_JSON`, `INPUT_*` environment
  variables, or CLI flags), applies defaults, and validates the values.
  """

  alias BlogPostWorkflow.Options.Git

  @type filter_date :: {:days_ago, non_neg_integer()} | :current_month | :current_year | nil
  @type sort_mode :: :date_asc | :date_desc | :input | :input_reversed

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
          disable_html_encoding: boolean(),
          disable_item_validation: boolean(),
          remove_duplicates: boolean(),
          sort_mode: sort_mode(),
          filter_comments: %{optional(:stackoverflow | :stackexchange) => String.t()},
          filter_dates: filter_date(),
          tag_post_pre_newline: boolean(),
          title_max_length: non_neg_integer() | nil,
          description_max_length: non_neg_integer() | nil,
          rand_seed: String.t(),
          retry_count: non_neg_integer(),
          retry_wait_time: non_neg_integer(),
          output_only: boolean(),
          git: Git.t(),
          item_exec: String.t()
        }

  @default_git %Git{
    token: "",
    commit_mode: :commit_with_keepalive,
    commit_message: "Updated with the latest blog posts",
    committer_username: "blog-post-bot",
    committer_email: "blog-post-bot@example.com",
    dummy_commit_message: "dummy commit to keep the repository active, see https://git.io/Jtm4V"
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
            disable_html_encoding: false,
            disable_item_validation: false,
            remove_duplicates: false,
            sort_mode: :date_desc,
            filter_comments: %{
              stackoverflow: "Comment by $author",
              stackexchange: "Comment by $author"
            },
            filter_dates: nil,
            tag_post_pre_newline: false,
            title_max_length: nil,
            description_max_length: nil,
            rand_seed: "",
            retry_count: 0,
            retry_wait_time: 1,
            output_only: false,
            git: @default_git,
            item_exec: ""

  @known_inputs ~w(
    accept_header
    categories_template
    comment_tag_name
    commit_message
    committer_email
    committer_username
    custom_tags
    date_format
    description_max_length
    disable_html_encoding
    disable_item_validation
    disable_sort
    dummy_commit_message
    enable_keepalive
    feed_list
    feed_names
    filter_comments
    filter_dates
    gh_token
    item_exec
    max_post_count
    output_only
    rand_seed
    readme_path
    remove_duplicates
    retry_count
    retry_wait_time
    reverse_order
    skip_commit
    sort_order
    tag_post_pre_newline
    template
    title_max_length
    user_agent
  )

  @reserved_vars ~w(title url description date counter feedName categories newline randomEmoji emojiKey)

  @max_retry_count 10
  @max_retry_wait_time 60
  @max_feed_count 50
  @max_readme_path_count 20
  @max_template_bytes 10_000
  @max_date_format_bytes 1_000

  @doc """
  Returns the accepted input names.
  """
  @spec known_inputs() :: [String.t()]
  def known_inputs, do: @known_inputs

  @doc """
  Parses and validates raw inputs into `t:0`.

  Accepts string-keyed maps (atom keys are converted to strings). Returns
  `{:error, message}` for invalid types, invalid UTF-8, missing required
  values, or values outside their allowed range.
  """
  @spec parse(map()) :: {:ok, t()} | {:error, String.t()}
  def parse(inputs) when is_map(inputs) do
    defaults = %__MODULE__{}

    with {:ok, inputs} <- normalize(inputs),
         :ok <- check_item_exec(inputs, defaults.item_exec),
         {:ok, feed_list} <- parse_feed_list(inputs),
         {:ok, feed_names} <- parse_feed_names(inputs, defaults.feed_names),
         {:ok, max_post_count} <- non_neg_int(inputs, "max_post_count", defaults.max_post_count),
         {:ok, readme_path} <- parse_readme_path(inputs, defaults.readme_path),
         {:ok, comment_tag_name} <- parse_comment_tag_name(inputs, defaults.comment_tag_name),
         {:ok, template} <- string_default(inputs, "template", defaults.template),
         :ok <- check_max_bytes("template", template, @max_template_bytes),
         {:ok, categories_template} <-
           string_default(inputs, "categories_template", defaults.categories_template),
         :ok <- check_max_bytes("categories_template", categories_template, @max_template_bytes),
         {:ok, date_format} <- string_default(inputs, "date_format", defaults.date_format),
         :ok <- check_max_bytes("date_format", date_format, @max_date_format_bytes),
         {:ok, custom_tags} <- parse_custom_tags(inputs, defaults.custom_tags),
         {:ok, user_agent} <- header_string(inputs, "user_agent", defaults.user_agent),
         {:ok, accept_header} <- header_string(inputs, "accept_header", defaults.accept_header),
         {:ok, gh_token} <- string_raw(inputs, "gh_token", defaults.git.token),
         {:ok, sort_mode} <- parse_sort_mode(inputs),
         {:ok, filter_comments} <- parse_filter_comments(inputs, defaults.filter_comments),
         {:ok, filter_dates} <- parse_filter_dates(inputs),
         {:ok, tag_post_pre_newline} <-
           bool(inputs, "tag_post_pre_newline", defaults.tag_post_pre_newline),
         {:ok, title_max_length} <- optional_length(inputs, "title_max_length"),
         {:ok, description_max_length} <- optional_length(inputs, "description_max_length"),
         {:ok, disable_html_encoding} <-
           bool(inputs, "disable_html_encoding", defaults.disable_html_encoding),
         {:ok, disable_item_validation} <-
           bool(inputs, "disable_item_validation", defaults.disable_item_validation),
         {:ok, remove_duplicates} <-
           bool(inputs, "remove_duplicates", defaults.remove_duplicates),
         {:ok, rand_seed} <- string_raw(inputs, "rand_seed", defaults.rand_seed),
         {:ok, retry_count} <-
           bounded_int(inputs, "retry_count", defaults.retry_count, @max_retry_count),
         {:ok, retry_wait_time} <-
           bounded_int(
             inputs,
             "retry_wait_time",
             defaults.retry_wait_time,
             @max_retry_wait_time
           ),
         {:ok, output_only} <- bool(inputs, "output_only", defaults.output_only),
         {:ok, commit_mode} <- parse_commit_mode(inputs),
         {:ok, commit_message} <-
           string_default(inputs, "commit_message", defaults.git.commit_message),
         {:ok, committer_username} <-
           string_default(inputs, "committer_username", defaults.git.committer_username),
         {:ok, committer_email} <-
           string_default(inputs, "committer_email", defaults.git.committer_email),
         {:ok, dummy_commit_message} <-
           string_default(inputs, "dummy_commit_message", defaults.git.dummy_commit_message) do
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
         sort_mode: sort_mode,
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
         git: %Git{
           token: gh_token,
           commit_mode: commit_mode,
           commit_message: commit_message,
           committer_username: committer_username,
           committer_email: committer_email,
           dummy_commit_message: dummy_commit_message
         }
       }}
    end
  end

  defp normalize(inputs) do
    Enum.reduce_while(inputs, {:ok, %{}}, fn {key, value}, {:ok, acc} ->
      with {:ok, key} <- normalize_key(key),
           :ok <- validate_utf8(key, value) do
        {:cont, {:ok, Map.put(acc, key, value)}}
      else
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp normalize_key(key) when is_binary(key) do
    if String.valid?(key) do
      {:ok, key}
    else
      {:error, "input name must be valid UTF-8: #{inspect(key)}"}
    end
  end

  defp normalize_key(key) when is_atom(key), do: {:ok, Atom.to_string(key)}

  defp normalize_key(key) do
    {:error, "input names must be strings, got: #{inspect(key)}"}
  end

  defp validate_utf8(_key, value) when not is_binary(value), do: :ok

  defp validate_utf8(key, value) do
    if String.valid?(value), do: :ok, else: {:error, "#{key} must be valid UTF-8"}
  end

  defp check_item_exec(inputs, default) do
    case string_raw(inputs, "item_exec", default) do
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
      Enum.all?(urls, &(&1 == "")) ->
        {:error, "feed_list is required"}

      Enum.any?(urls, &(&1 == "")) ->
        {:error, "feed_list contains an empty entry"}

      length(urls) > @max_feed_count ->
        {:error, "feed_list supports at most #{@max_feed_count} URLs, got #{length(urls)}"}

      true ->
        validate_feed_urls(urls)
    end
  end

  defp validate_feed_urls(urls) do
    case Enum.find(urls, &(not valid_url?(&1))) do
      nil -> {:ok, urls}
      bad -> {:error, "feed_list contains an invalid URL: #{inspect(bad)}"}
    end
  end

  defp valid_url?(url) do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        true

      _ ->
        false
    end
  end

  defp parse_feed_names(inputs, default) do
    case string_raw(inputs, "feed_names", "") do
      {:ok, ""} ->
        {:ok, default}

      {:ok, value} ->
        {:ok, value |> String.split(",") |> Enum.map(&String.trim/1)}

      {:error, _} = error ->
        error
    end
  end

  defp parse_readme_path(inputs, default) do
    with {:ok, value} <- string_default(inputs, "readme_path", Enum.join(default, ",")) do
      paths = value |> String.split(",") |> Enum.map(&String.trim/1)
      validate_readme_paths(paths)
    end
  end

  defp validate_readme_paths(paths) do
    cond do
      Enum.any?(paths, &(&1 == "")) ->
        {:error, "readme_path contains an empty path"}

      length(paths) > @max_readme_path_count ->
        {:error,
         "readme_path supports at most #{@max_readme_path_count} paths, got #{length(paths)}"}

      true ->
        {:ok, paths}
    end
  end

  defp parse_comment_tag_name(inputs, default) do
    with {:ok, value} <- string_default(inputs, "comment_tag_name", default) do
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

  defp parse_sort_mode(inputs) do
    with {:ok, disable_sort} <- bool(inputs, "disable_sort", false),
         {:ok, sort_order} <- parse_sort_order(inputs),
         {:ok, reverse_order} <- bool(inputs, "reverse_order", false) do
      {:ok, sort_mode(disable_sort, sort_order, reverse_order)}
    end
  end

  defp sort_mode(true, _sort_order, true), do: :input_reversed
  defp sort_mode(true, _sort_order, false), do: :input
  defp sort_mode(false, :asc, _reverse_order), do: :date_asc
  defp sort_mode(false, :desc, _reverse_order), do: :date_desc

  defp parse_commit_mode(inputs) do
    with {:ok, skip_commit} <- bool(inputs, "skip_commit", false),
         {:ok, enable_keepalive} <- bool(inputs, "enable_keepalive", true) do
      {:ok, commit_mode(skip_commit, enable_keepalive)}
    end
  end

  defp commit_mode(true, false), do: :skip_all
  defp commit_mode(true, true), do: :keepalive_only
  defp commit_mode(false, false), do: :commit_without_keepalive
  defp commit_mode(false, true), do: :commit_with_keepalive

  defp parse_custom_tags(inputs, default) do
    case Map.fetch(inputs, "custom_tags") do
      :error ->
        {:ok, default}

      {:ok, nil} ->
        {:ok, default}

      {:ok, value} when is_binary(value) ->
        entries =
          value |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

        collect_custom_tags(entries)

      {:ok, other} ->
        {:error, "custom_tags must be a string, got: #{inspect(other)}"}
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

  defp parse_filter_comments(inputs, defaults) do
    case Map.fetch(inputs, "filter_comments") do
      :error ->
        {:ok, defaults}

      {:ok, nil} ->
        {:ok, defaults}

      {:ok, ""} ->
        {:ok, %{}}

      {:ok, raw} when is_binary(raw) ->
        entries = raw |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
        build_filter_comments(entries, defaults)

      {:ok, other} ->
        {:error, "filter_comments must be a string, got: #{inspect(other)}"}
    end
  end

  defp build_filter_comments(entries, defaults) do
    result =
      Enum.reduce_while(entries, {:ok, {defaults, MapSet.new()}}, fn entry, {:ok, acc} ->
        case comment_filter_step(entry, acc) do
          {:ok, acc} -> {:cont, {:ok, acc}}
          {:error, _} = error -> {:halt, error}
        end
      end)

    case result do
      {:ok, {patterns, enabled}} -> {:ok, Map.take(patterns, MapSet.to_list(enabled))}
      {:error, _} = error -> error
    end
  end

  defp comment_filter_step(entry, {patterns, enabled}) do
    case Map.fetch(@comment_sources, entry) do
      {:ok, source} -> {:ok, {patterns, MapSet.put(enabled, source)}}
      :error -> parse_comment_override(entry, patterns, enabled)
    end
  end

  defp parse_comment_override(entry, patterns, enabled) do
    case String.split(entry, "/") do
      [source_name, pattern, ""] when pattern != "" ->
        add_comment_override(source_name, pattern, patterns, enabled, entry)

      _ ->
        invalid_comment_entry(entry)
    end
  end

  defp add_comment_override(source_name, pattern, patterns, enabled, entry) do
    case Map.fetch(@comment_sources, source_name) do
      {:ok, source} ->
        {:ok, {Map.put(patterns, source, pattern), MapSet.put(enabled, source)}}

      :error ->
        invalid_comment_entry(entry)
    end
  end

  defp invalid_comment_entry(entry) do
    {:error,
     "filter_comments entry is invalid: #{inspect(entry)} " <>
       "(use stackoverflow, stackexchange, or source/pattern/)"}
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

  defp bounded_int(inputs, key, default, max) do
    case non_neg_int(inputs, key, default) do
      {:ok, value} when value <= max ->
        {:ok, value}

      {:ok, value} ->
        {:error, "#{key} must be at most #{max}, got: #{inspect(value)}"}

      {:error, _} = error ->
        error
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

  defp header_string(inputs, key, default) do
    with {:ok, value} <- string_default(inputs, key, default) do
      if String.contains?(value, ["\r", "\n"]) do
        {:error, "#{key} must not contain newlines"}
      else
        {:ok, value}
      end
    end
  end

  defp check_max_bytes(key, value, max) do
    if byte_size(value) <= max do
      :ok
    else
      {:error, "#{key} must be at most #{max} bytes, got: #{byte_size(value)}"}
    end
  end
end
