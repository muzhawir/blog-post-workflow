defmodule BlogPostWorkflow.PostTest do
  use ExUnit.Case, async: true

  import BlogPostWorkflow.TestSupport

  alias BlogPostWorkflow.Post

  @now ~U[2026-12-15 12:00:00Z]

  defp raw(overrides) do
    Map.merge(
      %{
        title: "Hello",
        link: "https://example.com/hello",
        description: "Desc",
        date: "2026-12-10T10:00:00Z",
        categories: ["Elixir"],
        author: "alice",
        custom: %{}
      },
      overrides
    )
  end

  describe "parse_date/1" do
    test "parses ISO 8601 with and without offsets" do
      assert Post.parse_date("2026-12-01T10:00:00Z") == ~U[2026-12-01 10:00:00Z]
      assert Post.parse_date("2026-12-01T10:00:00+02:00") == ~U[2026-12-01 08:00:00Z]
      assert Post.parse_date("2026-12-01") == ~U[2026-12-01 00:00:00Z]
      assert Post.parse_date("2026-12-01T10:00:00.5Z") == ~U[2026-12-01 10:00:00.500000Z]
    end

    test "parses RFC 2822 dates with zones" do
      assert Post.parse_date("Tue, 01 Dec 2026 10:00:00 GMT") == ~U[2026-12-01 10:00:00Z]
      assert Post.parse_date("Tue, 01 Dec 2026 10:00:00 +0700") == ~U[2026-12-01 03:00:00Z]
      assert Post.parse_date("01 Dec 2026 10:00:00 +0000") == ~U[2026-12-01 10:00:00Z]
      assert Post.parse_date("Tue, 01 Dec 26 10:00:00 GMT") == ~U[2026-12-01 10:00:00Z]
    end

    test "parses asctime dates" do
      assert Post.parse_date("Tue Dec  1 10:00:00 2026") == ~U[2026-12-01 10:00:00Z]
      assert Post.parse_date("Dec 1 10:00:00 2026") == ~U[2026-12-01 10:00:00Z]
    end

    test "returns nil for invalid or missing dates" do
      assert Post.parse_date(nil) == nil
      assert Post.parse_date("") == nil
      assert Post.parse_date("   ") == nil
      assert Post.parse_date("not a date") == nil
      assert Post.parse_date("2026-99-99T99:99:99Z") == nil
      assert Post.parse_date("x") == nil
      assert Post.parse_date("today") == nil
    end
  end

  describe "transform/4" do
    test "normalizes a raw item" do
      options = options()

      raw =
        raw(%{
          title: "  Hello  ",
          link: " https://example.com/hello ",
          description: "  Desc  ",
          categories: ["Elixir", "Blog"]
        })

      assert {:ok, post, []} = Post.transform(raw, "Blog", options, @now)
      assert post.title == "Hello"
      assert post.url == "https://example.com/hello"
      assert post.description == "  Desc  "
      assert post.categories == ["Elixir", "Blog"]
      assert post.feed_name == "Blog"
      assert post.date == ~U[2026-12-10 10:00:00Z]
    end

    test "treats empty feed name as nil and missing fields as empty strings" do
      options = options()

      assert {:ok, post, []} =
               Post.transform(
                 %{title: "T", link: "https://example.com/t"},
                 "",
                 options,
                 @now
               )

      assert post.feed_name == nil
      assert post.description == ""
      assert post.categories == []
      assert post.date == nil
    end

    test "drops StackOverflow comments when the host, pattern, and author match" do
      options = options()

      comment =
        raw(%{
          title: "Comment by alice on question",
          link: "https://stackoverflow.com/questions/1#comment-1",
          author: "alice"
        })

      assert Post.transform(comment, nil, options, @now) == :filtered

      other_host = %{comment | link: "https://meta.stackoverflow.com/questions/1"}
      assert {:ok, _post, _warnings} = Post.transform(other_host, nil, options, @now)

      other_author = %{comment | author: "bob"}
      assert {:ok, _post, _warnings} = Post.transform(other_author, nil, options, @now)

      other_title = %{comment | title: "Answer by alice"}
      assert {:ok, _post, _warnings} = Post.transform(other_title, nil, options, @now)

      upper_host = %{comment | link: "https://STACKOVERFLOW.com/questions/1"}
      assert Post.transform(upper_host, nil, options, @now) == :filtered
    end

    test "uses custom comment patterns and stackexchange host" do
      options =
        options(%{"filter_comments" => "stackoverflow/Written by $author/"})

      matching =
        raw(%{
          title: "Written by alice: hi",
          link: "https://stackoverflow.com/q/1",
          author: "alice"
        })

      assert Post.transform(matching, nil, options, @now) == :filtered

      default_pattern =
        raw(%{title: "Comment by alice", link: "https://stackoverflow.com/q/1", author: "alice"})

      assert {:ok, _post, _warnings} = Post.transform(default_pattern, nil, options, @now)

      exchange =
        raw(%{title: "Comment by alice", link: "https://stackexchange.com/q/1", author: "alice"})

      assert {:ok, _post, _warnings} = Post.transform(exchange, nil, options, @now)

      disabled = options(%{"filter_comments" => ""})
      assert {:ok, _post, _warnings} = Post.transform(exchange, nil, disabled, @now)
    end

    test "filters by daysAgo" do
      options = options(%{"filter_dates" => "daysAgo/10/"})

      recent = raw(%{date: "2026-12-10T12:00:00Z"})
      assert {:ok, _post, _warnings} = Post.transform(recent, nil, options, @now)

      boundary = raw(%{date: "2026-12-05T12:00:00Z"})
      assert {:ok, _post, _warnings} = Post.transform(boundary, nil, options, @now)

      old = raw(%{date: "2026-12-05T11:59:59Z"})
      assert Post.transform(old, nil, options, @now) == :filtered
    end

    test "filters by currentMonth and currentYear" do
      month_options = options(%{"filter_dates" => "currentMonth"})

      assert {:ok, _, _} =
               Post.transform(raw(%{date: "2026-12-01T00:00:00Z"}), nil, month_options, @now)

      assert Post.transform(raw(%{date: "2026-11-30T23:59:59Z"}), nil, month_options, @now) ==
               :filtered

      assert Post.transform(raw(%{date: "2025-12-01T00:00:00Z"}), nil, month_options, @now) ==
               :filtered

      year_options = options(%{"filter_dates" => "currentYear"})

      assert {:ok, _, _} =
               Post.transform(raw(%{date: "2026-01-01T00:00:00Z"}), nil, year_options, @now)

      assert Post.transform(raw(%{date: "2025-12-31T23:59:59Z"}), nil, year_options, @now) ==
               :filtered
    end

    test "items without a date always pass date filters" do
      options = options(%{"filter_dates" => "daysAgo/1/"})
      assert {:ok, _post, _warnings} = Post.transform(raw(%{date: nil}), nil, options, @now)
      assert {:ok, _post, _warnings} = Post.transform(raw(%{date: "invalid"}), nil, options, @now)
    end

    test "skips items without a link when validation is enabled" do
      options = options()

      assert {:skip, warning} =
               Post.transform(raw(%{link: nil, title: "No link"}), nil, options, @now)

      assert warning =~ "Missing link"
      assert warning =~ "No link"

      no_validation = options(%{"disable_item_validation" => "true"})
      assert {:ok, post, []} = Post.transform(raw(%{link: nil}), nil, no_validation, @now)
      assert post.url == ""
    end

    test "uses a fallback title when validation is enabled" do
      options = options()

      assert {:ok, post, [warning]} =
               Post.transform(
                 raw(%{title: nil, link: "https://example.com/my-post"}),
                 nil,
                 options,
                 @now
               )

      assert post.title == "[No Title] - my-post"
      assert warning =~ "Missing title"
      assert warning =~ "https://example.com/my-post"

      assert {:ok, post, [_warning]} =
               Post.transform(
                 raw(%{title: "  ", link: "https://example.com/"}),
                 nil,
                 options,
                 @now
               )

      assert post.title == "[No Title] - Post"

      no_validation = options(%{"disable_item_validation" => "true"})
      assert {:ok, post, []} = Post.transform(raw(%{title: nil}), nil, no_validation, @now)
      assert post.title == ""
    end

    test "truncates title and description after trimming" do
      options = options(%{"title_max_length" => "4", "description_max_length" => "5"})

      raw = raw(%{title: "  Hello World  ", description: "  Description here  "})
      assert {:ok, post, []} = Post.transform(raw, nil, options, @now)
      assert post.title == "Hell..."
      assert post.description == "Descr..."
    end

    test "keeps custom tags that exist and drops empty ones" do
      options = options(%{"custom_tags" => "poster/poster/,missing/missing/"})

      raw =
        raw(%{
          custom: %{"poster" => "  https://example.com/p.png  ", "missing" => "   "}
        })

      assert {:ok, post, []} = Post.transform(raw, nil, options, @now)
      assert post.custom == %{"poster" => "https://example.com/p.png"}
    end
  end

  describe "truncate/2" do
    test "returns the string unchanged up to the limit" do
      assert Post.truncate("Hello", 5) == "Hello"
      assert Post.truncate("Hello", 10) == "Hello"
      assert Post.truncate("  Hello  ", 5) == "Hello"
      assert Post.truncate("Hello", nil) == "Hello"
    end

    test "truncates and appends an ellipsis" do
      assert Post.truncate("Hello World", 5) == "Hello..."
      assert Post.truncate("Hello", 1) == "H..."
      assert Post.truncate("  Hello", 1) == "H..."
      assert Post.truncate("Hello", 0) == "..."
      assert Post.truncate("", 0) == ""
    end

    test "counts graphemes instead of bytes" do
      assert Post.truncate("🎉🎉🎉", 2) == "🎉🎉..."
      assert Post.truncate("éééé", 2) == "éé..."
      assert Post.truncate("a b c", 3) == "a b..."
    end
  end

  describe "escape_html/1 and encode_html/2" do
    test "escapes all markdown-conflicting characters" do
      assert Post.escape_html("a & <b> 'c' \"d\" (e)") ==
               "a &amp; &lt;b&gt; &#39;c&#39; &quot;d&quot; &lpar;e&rpar;"
    end

    test "escapes title, description, and custom tags but not url, categories, feed name" do
      options = options()

      post = %Post{
        title: "A & B",
        url: "https://example.com/?a=1&b=2",
        description: "<p>hi</p>",
        categories: ["C&D"],
        feed_name: "Feed & Co",
        custom: %{"poster" => "a&b"}
      }

      encoded = Post.encode_html(post, options)
      assert encoded.title == "A &amp; B"
      assert encoded.description == "&lt;p&gt;hi&lt;/p&gt;"
      assert encoded.custom == %{"poster" => "a&amp;b"}
      assert encoded.url == post.url
      assert encoded.categories == ["C&D"]
      assert encoded.feed_name == "Feed & Co"
    end

    test "does nothing when disable_html_encoding is true" do
      options = options(%{"disable_html_encoding" => "true"})
      post = %Post{title: "<b>&</b>"}
      assert Post.encode_html(post, options).title == "<b>&</b>"
    end
  end

  describe "to_output/2" do
    test "includes feedName, custom tags, and date when present" do
      options = options()

      post = %Post{
        title: "T",
        url: "https://example.com/t",
        description: "D",
        categories: ["A"],
        feed_name: "Blog",
        date: ~U[2026-12-01 10:00:00Z],
        custom: %{"poster" => "p"}
      }

      assert Post.to_output(post, options) == %{
               "title" => "T",
               "url" => "https://example.com/t",
               "description" => "D",
               "categories" => ["A"],
               "feedName" => "Blog",
               "date" => "2026-12-01T10:00:00Z",
               "poster" => "p"
             }
    end

    test "omits date when sorting is disabled or date is missing" do
      post = %Post{title: "T", url: "https://example.com/t", date: ~U[2026-12-01 10:00:00Z]}
      disabled = options(%{"disable_sort" => "true"})
      refute Map.has_key?(Post.to_output(post, disabled), "date")

      undated = %Post{title: "T", url: "https://example.com/t", date: nil}
      refute Map.has_key?(Post.to_output(undated, options()), "date")
    end

    test "omits empty feed name" do
      post = %Post{title: "T", url: "https://example.com/t", feed_name: ""}
      refute Map.has_key?(Post.to_output(post, options()), "feedName")
    end
  end
end
