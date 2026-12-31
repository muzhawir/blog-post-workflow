defmodule BlogPostWorkflow.TemplateTest do
  use ExUnit.Case, async: true

  import BlogPostWorkflow.TestSupport

  alias BlogPostWorkflow.Post
  alias BlogPostWorkflow.Template

  @now ~U[2026-12-15 12:00:00Z]
  @ctx %{now: @now, repo: "", actions: false}

  defp post(overrides \\ %{}) do
    struct(
      %Post{
        title: "Title",
        url: "https://example.com/post",
        description: "Description",
        categories: ["Elixir"],
        feed_name: "Blog",
        date: ~U[2026-12-01 10:00:00Z]
      },
      overrides
    )
  end

  test "default template renders a leading and trailing newline" do
    posts = [
      post(%{title: "A", url: "https://a.example"}),
      post(%{title: "B", url: "https://b.example"})
    ]

    assert Template.render(posts, options(), @ctx) ==
             "\n- [A](https://a.example)\n- [B](https://b.example)\n"

    assert Template.render([post()], options(), @ctx) == "\n- [Title](https://example.com/post)\n"
    assert Template.render([], options(), @ctx) == ""
  end

  test "custom template supports every variable and concatenates posts without separator" do
    options =
      options(%{
        "template" => "[$counter] $title <$url> $description $date $feedName $categories$newline"
      })

    options = %{options | date_format: "UTC:yyyy-mm-dd"}

    first = post()

    second =
      post(%{
        title: "Second",
        url: "https://example.com/2",
        feed_name: nil,
        date: nil,
        categories: [],
        description: ""
      })

    assert Template.render([first, second], options, @ctx) ==
             "[1] Title <https://example.com/post> Description 2026-12-01 Blog Elixir\n" <>
               "[2] Second <https://example.com/2>    \n"
  end

  test "single pass does not re-interpret inserted values" do
    options = options(%{"template" => "$title | $url"})
    posts = [post(%{title: "$url", url: "https://real.example"})]
    assert Template.render(posts, options, @ctx) == "$url | https://real.example"
  end

  test "variable names need a word boundary and unknown variables stay literal" do
    options = options(%{"template" => "$titleX|$title.|$unknown|$"})
    assert Template.render([post(%{title: "T"})], options, @ctx) == "$titleX|T.|$unknown|$"
  end

  test "a dollar followed by a non-identifier stays literal" do
    options = options(%{"template" => "$ title $1 $$title"})
    assert Template.render([post(%{title: "T"})], options, @ctx) == "$ title $1 $T"
  end

  test "renders custom tags and empty values for missing ones" do
    options =
      options(%{
        "template" => "$poster|$missing",
        "custom_tags" => "poster/poster/,missing/missing/"
      })

    posts = [post(%{custom: %{"poster" => "https://example.com/p.png"}})]
    assert Template.render(posts, options, @ctx) == "https://example.com/p.png|"
  end

  test "categories_template default joins with commas" do
    options = options(%{"template" => "$categories"})
    posts = [post(%{categories: ["Elixir", "Blog"]})]
    assert Template.render(posts, options, @ctx) == "Elixir, Blog"

    assert Template.render([post(%{categories: []})], options, @ctx) == ""
  end

  test "custom categories_template replaces $category per item" do
    options =
      options(%{
        "template" => "$categories",
        "categories_template" => "<code>$category</code> "
      })

    posts = [post(%{categories: ["Elixir", "Blog"]})]
    assert Template.render(posts, options, @ctx) == "<code>Elixir</code> <code>Blog</code> "
  end

  test "categories_template respects word boundaries" do
    options =
      options(%{
        "template" => "$categories",
        "categories_template" => "$categoryX/$category"
      })

    posts = [post(%{categories: ["A", "B"]})]
    assert Template.render(posts, options, @ctx) == "$categoryX/A$categoryX/B"
  end

  test "emojiKey cycles through the choices by post index" do
    options = options(%{"template" => "$emojiKey(x,y,z)"})
    posts = Enum.map(1..4, fn index -> post(%{title: "P#{index}"}) end)
    assert Template.render(posts, options, @ctx) == "xyzx"
  end

  test "emojiKey replaces every occurrence in the template with the same choice" do
    options = options(%{"template" => "$emojiKey(a,b):$emojiKey(x,y)"})
    posts = [post(), post()]
    assert Template.render(posts, options, @ctx) == "a:ab:b"
  end

  test "randomEmoji is deterministic and follows the documented seed rule" do
    template = "$randomEmoji(alpha,beta,gamma)"
    options = options(%{"template" => template})
    posts = [post(), post(), post()]

    rendered = Template.render(posts, options, @ctx)
    assert rendered == Template.render(posts, options, @ctx)

    for_result =
      for index <- 0..2 do
        hash = :crypto.hash(:sha256, "blog-post-workflow:" <> "example#{index}")
        <<number::unsigned-big-integer-size(64), _rest::binary>> = hash
        Enum.at(["alpha", "beta", "gamma"], rem(number, 3))
      end

    expected = Enum.join(for_result)

    assert rendered == expected
  end

  test "randomEmoji uses GITHUB_REPOSITORY in Actions and rand_seed overrides it" do
    template = "$randomEmoji(alpha,beta,gamma)"
    posts = [post()]

    actions_ctx = %{now: @now, repo: "owner/repo", actions: true}
    options = options(%{"template" => template})

    expected_repo =
      Enum.at(["alpha", "beta", "gamma"], rem(hash_int("owner/repo" <> "0"), 3))

    assert Template.render(posts, options, actions_ctx) == expected_repo

    seeded = options(%{"template" => template, "rand_seed" => "my-seed"})
    expected_seed = Enum.at(["alpha", "beta", "gamma"], rem(hash_int("my-seed" <> "0"), 3))
    assert Template.render(posts, seeded, actions_ctx) == expected_seed
  end

  test "randomEmoji replaces all occurrences with the same choice" do
    options = options(%{"template" => "$randomEmoji(a,b)-$randomEmoji(c,d)"})
    rendered = Template.render([post()], options, @ctx)
    [first, second] = String.split(rendered, "-")
    assert first == second
  end

  test "keeps $randomEmoji literal when the closing parenthesis is missing" do
    options = options(%{"template" => "$randomEmoji(a,b"})
    assert Template.render([post()], options, @ctx) == "$randomEmoji(a,b"
  end

  defp hash_int(seed) do
    hash = :crypto.hash(:sha256, "blog-post-workflow:" <> seed)
    <<number::unsigned-big-integer-size(64), _rest::binary>> = hash
    number
  end
end
