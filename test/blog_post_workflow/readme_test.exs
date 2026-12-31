defmodule BlogPostWorkflow.ReadmeTest do
  use ExUnit.Case, async: true

  alias BlogPostWorkflow.Readme

  @content """
  # Title

  <!-- BLOG-POST-LIST:START -->
  old content
  <!-- BLOG-POST-LIST:END -->

  footer
  """

  test "replaces the block between markers and keeps the rest" do
    block = "\n- [A](https://a.example)\n- [B](https://b.example)\n"

    assert {:ok, updated} = Readme.replace(@content, block, "BLOG-POST-LIST", false)

    assert updated == """
           # Title

           <!-- BLOG-POST-LIST:START -->
           - [A](https://a.example)
           - [B](https://b.example)
           <!-- BLOG-POST-LIST:END -->

           footer
           """
  end

  test "adds a newline after START and before END when pre_newline is true" do
    block = "- [A](https://a.example)"

    assert {:ok, updated} = Readme.replace(@content, block, "BLOG-POST-LIST", true)

    assert updated == """
           # Title

           <!-- BLOG-POST-LIST:START -->
           - [A](https://a.example)
           <!-- BLOG-POST-LIST:END -->

           footer
           """
  end

  test "uses the first marker pair and leaves later pairs alone" do
    content = """
    <!-- TAG:START -->old<!-- TAG:END -->
    <!-- TAG:START -->second<!-- TAG:END -->
    """

    assert {:ok, updated} = Readme.replace(content, "new", "TAG", false)

    assert updated ==
             "<!-- TAG:START -->new<!-- TAG:END -->\n<!-- TAG:START -->second<!-- TAG:END -->\n"
  end

  test "handles markers on a single line" do
    content = "before\n<!-- TAG:START --><!-- TAG:END -->\nafter\n"
    assert {:ok, updated} = Readme.replace(content, "block", "TAG", false)
    assert updated == "before\n<!-- TAG:START -->block<!-- TAG:END -->\nafter\n"
  end

  test "uses a custom tag name" do
    content = "<!-- STACKOVERFLOW:START -->\nold\n<!-- STACKOVERFLOW:END -->\n"

    assert {:ok, updated} = Readme.replace(content, "new", "STACKOVERFLOW", false)
    assert updated == "<!-- STACKOVERFLOW:START -->new<!-- STACKOVERFLOW:END -->\n"
  end

  test "returns an error when a marker is missing" do
    cases = [
      {"no markers here", "BLOG-POST-LIST"},
      {"<!-- TAG:START -->\nno end\n", "TAG"},
      {"no start\n<!-- TAG:END -->\n", "TAG"},
      {"<!-- TAG:START unclosed\n<!-- TAG:END -->\n", "TAG"}
    ]

    for {content, tag} <- cases do
      assert {:error, message} = Readme.replace(content, "block", tag, false)
      assert message =~ "Cannot find the comment tag"
      assert message =~ tag
    end
  end

  test "same block produces identical content" do
    block = "\n- [A](https://a.example)\n"
    {:ok, once} = Readme.replace(@content, block, "BLOG-POST-LIST", false)
    {:ok, twice} = Readme.replace(once, block, "BLOG-POST-LIST", false)
    assert once == twice
  end
end
