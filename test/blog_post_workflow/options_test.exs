defmodule BlogPostWorkflow.OptionsTest do
  use ExUnit.Case, async: true

  alias BlogPostWorkflow.Options

  test "fills defaults from the minimal input" do
    assert {:ok, options} = Options.parse(%{"feed_list" => "https://example.com/feed.xml"})

    assert options.feed_list == ["https://example.com/feed.xml"]
    assert options.feed_names == []
    assert options.max_post_count == 5
    assert options.readme_path == ["./README.md"]
    assert options.comment_tag_name == "BLOG-POST-LIST"
    assert options.template == "default"
    assert options.categories_template == "default"
    assert options.date_format == "UTC:ddd mmm dd yyyy h:MM TT"
    assert options.user_agent == "rss-parser"
    assert options.accept_header == "application/rss+xml"
    assert options.git.token == ""
    assert options.git.commit_mode == :commit_with_keepalive
    assert options.sort_mode == :date_desc

    assert options.filter_comments == %{
             stackoverflow: "Comment by $author",
             stackexchange: "Comment by $author"
           }

    assert options.filter_dates == nil
    assert options.tag_post_pre_newline == false
    assert options.title_max_length == nil
    assert options.description_max_length == nil
    assert options.disable_html_encoding == false
    assert options.disable_item_validation == false
    assert options.remove_duplicates == false
    assert options.rand_seed == ""
    assert options.retry_count == 0
    assert options.retry_wait_time == 1
    assert options.output_only == false
    assert options.git.commit_message == "Updated with the latest blog posts"
    assert options.git.committer_username == "blog-post-bot"
    assert options.git.committer_email == "blog-post-bot@example.com"
    assert options.git.dummy_commit_message =~ "dummy commit"
  end

  test "accepts atom keys and string values" do
    assert {:ok, options} = Options.parse(%{feed_list: "https://example.com/feed.xml"})
    assert options.feed_list == ["https://example.com/feed.xml"]
  end

  test "parses feed_list and rejects invalid URLs" do
    assert {:ok, options} =
             Options.parse(%{"feed_list" => " https://a.example/feed , http://b.example/rss "})

    assert options.feed_list == ["https://a.example/feed", "http://b.example/rss"]

    assert {:error, message} = Options.parse(%{})
    assert message =~ "feed_list is required"

    assert {:error, message} = Options.parse(%{"feed_list" => ""})
    assert message =~ "feed_list is required"

    assert {:error, message} = Options.parse(%{"feed_list" => "https://a.example/feed,"})
    assert message =~ "empty entry"

    assert {:error, message} = Options.parse(%{"feed_list" => "ftp://example.com/feed"})
    assert message =~ "invalid URL"

    assert {:error, message} = Options.parse(%{"feed_list" => "not a url"})
    assert message =~ "invalid URL"
  end

  test "keeps feed_names aligned with feed_list" do
    assert {:ok, options} =
             Options.parse(%{
               "feed_list" => "https://a.example/feed,https://b.example/feed",
               "feed_names" => " Blog , ,Dev "
             })

    assert options.feed_names == ["Blog", "", "Dev"]
  end

  test "parses readme_path and rejects empty entries" do
    assert {:ok, options} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "readme_path" => " README.md , docs/README.md "
             })

    assert options.readme_path == ["README.md", "docs/README.md"]

    assert {:error, message} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "readme_path" => "README.md,"
             })

    assert message =~ "empty path"
  end

  test "validates booleans strictly" do
    assert {:ok, options} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "disable_sort" => "true",
               "enable_keepalive" => false
             })

    assert options.sort_mode == :input
    assert options.git.commit_mode == :commit_without_keepalive

    for value <- ["yes", "1", "", 1] do
      assert {:error, message} =
               Options.parse(%{
                 "feed_list" => "https://example.com/feed",
                 "output_only" => value
               })

      assert message =~ "output_only"
    end
  end

  test "validates non-negative integers" do
    assert {:ok, options} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "max_post_count" => "10",
               "retry_count" => 2,
               "title_max_length" => "40"
             })

    assert options.max_post_count == 10
    assert options.retry_count == 2
    assert options.title_max_length == 40

    for value <- ["-1", "abc", "1.5", ""] do
      assert {:error, message} =
               Options.parse(%{
                 "feed_list" => "https://example.com/feed",
                 "max_post_count" => value
               })

      assert message =~ "max_post_count"
    end

    assert {:ok, options} =
             Options.parse(%{"feed_list" => "https://example.com/feed", "title_max_length" => ""})

    assert options.title_max_length == nil
  end

  test "validates sort_order" do
    assert {:ok, options} =
             Options.parse(%{"feed_list" => "https://example.com/feed", "sort_order" => "asc"})

    assert options.sort_mode == :date_asc

    assert {:error, message} =
             Options.parse(%{"feed_list" => "https://example.com/feed", "sort_order" => "ASC"})

    assert message =~ "sort_order"
  end

  test "normalizes sort and commit flags into explicit modes" do
    for {extra, expected} <- [
          {%{}, :date_desc},
          {%{"sort_order" => "asc"}, :date_asc},
          {%{"sort_order" => "asc", "reverse_order" => "true"}, :date_asc},
          {%{"disable_sort" => "true"}, :input},
          {%{"disable_sort" => "true", "reverse_order" => "true"}, :input_reversed},
          {%{"disable_sort" => "true", "sort_order" => "asc"}, :input}
        ] do
      inputs = Map.put(extra, "feed_list", "https://example.com/feed")
      assert {:ok, %{sort_mode: ^expected}} = Options.parse(inputs)
    end

    for {extra, expected} <- [
          {%{}, :commit_with_keepalive},
          {%{"enable_keepalive" => "false"}, :commit_without_keepalive},
          {%{"skip_commit" => "true"}, :keepalive_only},
          {%{"skip_commit" => "true", "enable_keepalive" => "false"}, :skip_all}
        ] do
      inputs = Map.put(extra, "feed_list", "https://example.com/feed")
      assert {:ok, %{git: %{commit_mode: ^expected}}} = Options.parse(inputs)
    end
  end

  test "rejects item_exec when set" do
    assert {:error, message} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "item_exec" => "post.title = post.title.toUpperCase()"
             })

    assert message =~ "item_exec is not supported"

    assert {:ok, _options} =
             Options.parse(%{"feed_list" => "https://example.com/feed", "item_exec" => ""})
  end

  test "parses custom_tags and rejects malformed or reserved entries" do
    assert {:ok, options} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "custom_tags" => " poster/poster/ , rating/star-rating/ "
             })

    assert options.custom_tags == [{"poster", "poster"}, {"rating", "star-rating"}]

    for {value, expected} <- [
          {"poster/poster", "variableName/tagName/"},
          {"title/poster/", "reserved"},
          {"1poster/poster/", "invalid"},
          {"a/a/,a/b/", "duplicated"},
          {"a//", "invalid"}
        ] do
      assert {:error, message} =
               Options.parse(%{"feed_list" => "https://example.com/feed", "custom_tags" => value})

      assert message =~ expected
    end
  end

  test "parses filter_comments" do
    assert {:ok, options} =
             Options.parse(%{"feed_list" => "https://example.com/feed", "filter_comments" => ""})

    assert options.filter_comments == %{}

    assert {:ok, options} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "filter_comments" => "stackoverflow,stackexchange/Written by $author/"
             })

    assert options.filter_comments == %{
             stackoverflow: "Comment by $author",
             stackexchange: "Written by $author"
           }

    assert {:ok, options} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "filter_comments" => "stackoverflow/First $author/,stackoverflow/Second $author/"
             })

    assert options.filter_comments == %{stackoverflow: "Second $author"}

    for value <- [
          "stackexchange_extra",
          "stackoverflow//",
          "stackoverflow/Custom $author",
          "stackoverflow/unknown/x/",
          "unknown/x/"
        ] do
      assert {:error, message} =
               Options.parse(%{
                 "feed_list" => "https://example.com/feed",
                 "filter_comments" => value
               })

      assert message =~ "filter_comments entry is invalid"
    end
  end

  test "parses filter_dates" do
    parse = fn value ->
      Options.parse(%{"feed_list" => "https://example.com/feed", "filter_dates" => value})
    end

    assert {:ok, %{filter_dates: {:days_ago, 10}}} = parse.("daysAgo/10/")
    assert {:ok, %{filter_dates: {:days_ago, 0}}} = parse.("daysAgo/0")
    assert {:ok, %{filter_dates: :current_month}} = parse.("currentMonth")
    assert {:ok, %{filter_dates: :current_year}} = parse.("currentYear")
    assert {:ok, %{filter_dates: nil}} = parse.("")
    assert {:error, message} = parse.("yesterday")
    assert message =~ "filter_dates is invalid"
  end

  test "empty string falls back to default for display strings" do
    assert {:ok, options} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "template" => "",
               "date_format" => "",
               "comment_tag_name" => ""
             })

    assert options.template == "default"
    assert options.date_format == "UTC:ddd mmm dd yyyy h:MM TT"
    assert options.comment_tag_name == "BLOG-POST-LIST"
  end

  test "rejects comment_tag_name with whitespace" do
    assert {:error, message} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "comment_tag_name" => "BAD TAG"
             })

    assert message =~ "comment_tag_name"
  end

  test "bounds retry_count and retry_wait_time" do
    assert {:ok, options} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "retry_count" => "10",
               "retry_wait_time" => 60
             })

    assert options.retry_count == 10
    assert options.retry_wait_time == 60

    assert {:error, message} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "retry_count" => "11"
             })

    assert message =~ "retry_count must be at most 10"

    assert {:error, message} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "retry_wait_time" => "61"
             })

    assert message =~ "retry_wait_time must be at most 60"
  end

  test "rejects invalid UTF-8 and non-string input names" do
    assert {:error, message} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "template" => <<0xFF>>
             })

    assert message =~ "template must be valid UTF-8"

    assert {:error, message} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               <<0xFF>> => "x"
             })

    assert message =~ "input name must be valid UTF-8"

    assert {:error, message} = Options.parse(%{1 => "x"})
    assert message =~ "input names must be strings"
  end

  test "rejects newlines in HTTP header inputs" do
    for key <- ["user_agent", "accept_header"] do
      assert {:error, message} =
               Options.parse(%{
                 "feed_list" => "https://example.com/feed",
                 key => "value\r\nX-Injected: 1"
               })

      assert message =~ "#{key} must not contain newlines"
    end
  end

  test "bounds feed_list, readme_path, template, and date_format" do
    urls = Enum.map_join(1..51, ",", &"https://example.com/feed#{&1}")
    assert {:error, message} = Options.parse(%{"feed_list" => urls})
    assert message =~ "feed_list supports at most 50 URLs"

    paths = Enum.map_join(1..21, ",", &"README#{&1}.md")

    assert {:error, message} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "readme_path" => paths
             })

    assert message =~ "readme_path supports at most 20 paths"

    assert {:error, message} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "template" => String.duplicate("a", 10_001)
             })

    assert message =~ "template must be at most 10000 bytes"

    assert {:error, message} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "categories_template" => String.duplicate("a", 10_001)
             })

    assert message =~ "categories_template must be at most 10000 bytes"

    assert {:error, message} =
             Options.parse(%{
               "feed_list" => "https://example.com/feed",
               "date_format" => String.duplicate("d", 1_001)
             })

    assert message =~ "date_format must be at most 1000 bytes"
  end
end
