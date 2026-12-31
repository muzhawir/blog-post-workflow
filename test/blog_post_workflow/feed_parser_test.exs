defmodule BlogPostWorkflow.Feed.ParserTest do
  use ExUnit.Case, async: true

  alias BlogPostWorkflow.Feed.Parser

  @rss2 ~S"""
  <?xml version="1.0" encoding="UTF-8"?>
  <rss version="2.0"
       xmlns:content="http://purl.org/rss/1.0/modules/content/"
       xmlns:dc="http://purl.org/dc/elements/1.1/"
       xmlns:media="http://search.yahoo.com/mrss/">
    <channel>
      <title>Example feed</title>
      <link>https://example.com</link>
      <item>
        <title>First &amp; Post</title>
        <link>https://example.com/first</link>
        <description><![CDATA[<p>Hello &amp; welcome</p>]]></description>
        <pubDate>Tue, 01 Dec 2026 10:00:00 GMT</pubDate>
        <category domain="x">Elixir</category>
        <category>Blog</category>
        <author>Alice</author>
        <media:title>Poster</media:title>
        <media:content url="https://example.com/p.png"/>
        <content:encoded><![CDATA[<p>full content</p>]]></content:encoded>
      </item>
      <item>
        <title>Second</title>
        <link>https://example.com/second</link>
        <description>plain</description>
        <dc:date>2026-12-02T00:00:00Z</dc:date>
        <dc:creator>Bob</dc:creator>
      </item>
      <item>
        <title>No date</title>
        <link>https://example.com/no-date</link>
      </item>
    </channel>
  </rss>
  """

  test "parses RSS 2.0 items and custom tags" do
    assert {:ok, %{format: :rss, items: [first, second, third]}} =
             Parser.parse(@rss2, ["media:title", "media:content", "unused:tag"])

    assert first.title == "First & Post"
    assert first.link == "https://example.com/first"
    assert first.description == "<p>Hello &amp; welcome</p>"
    assert first.date == "Tue, 01 Dec 2026 10:00:00 GMT"
    assert first.categories == ["Elixir", "Blog"]
    assert first.author == "Alice"
    assert first.custom == %{"media:title" => "Poster"}

    assert second.title == "Second"
    assert second.description == "plain"
    assert second.date == "2026-12-02T00:00:00Z"
    assert second.author == nil
    assert second.categories == []
    assert second.custom == %{}

    assert third.title == "No date"
    assert third.date == nil
    assert third.description == nil
  end

  test "does not expose custom tags that were not requested" do
    assert {:ok, %{items: [first | _]}} = Parser.parse(@rss2)
    assert first.custom == %{}
  end

  test "keeps the first occurrence of repeated scalar fields and custom tags" do
    xml = """
    <rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/">
      <channel>
        <item>
          <title>First</title>
          <title>Second</title>
          <link>https://example.com/1</link>
          <media:title>One</media:title>
          <media:title>Two</media:title>
        </item>
      </channel>
    </rss>
    """

    assert {:ok, %{items: [item]}} = Parser.parse(xml, ["media:title"])
    assert item.title == "First"
    assert item.custom == %{"media:title" => "One"}
  end

  test "parses Atom feeds with default namespace" do
    xml = """
    <?xml version="1.0" encoding="utf-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom">
      <title>Atom Feed</title>
      <entry>
        <title>Atom Post</title>
        <link rel="self" href="https://example.com/self"/>
        <link rel="alternate" href="https://example.com/atom-post"/>
        <published>2026-12-03T10:00:00Z</published>
        <updated>2026-12-04T10:00:00Z</updated>
        <content type="html">&lt;p&gt;Atom body&lt;/p&gt;</content>
        <category term="Elixir"/>
        <category term="Atom"/>
        <author>
          <name>Carol</name>
          <email>carol@example.com</email>
        </author>
      </entry>
      <entry>
        <title>Only Updated</title>
        <link href="https://example.com/only-updated"/>
        <updated>2026-12-05T00:00:00Z</updated>
        <summary>Ignored summary</summary>
      </entry>
    </feed>
    """

    assert {:ok, %{format: :atom, items: [first, second]}} = Parser.parse(xml)

    assert first.title == "Atom Post"
    assert first.link == "https://example.com/atom-post"
    assert first.date == "2026-12-03T10:00:00Z"
    assert first.description == "<p>Atom body</p>"
    assert first.categories == ["Elixir", "Atom"]
    assert first.author == "Carol"
    assert first.custom == %{}

    assert second.title == "Only Updated"
    assert second.link == "https://example.com/only-updated"
    assert second.date == "2026-12-05T00:00:00Z"
    assert second.description == nil
    assert second.categories == []
    assert second.author == nil
  end

  test "parses prefixed Atom feeds" do
    xml = """
    <atom:feed xmlns:atom="http://www.w3.org/2005/Atom">
      <atom:entry>
        <atom:title>Prefixed</atom:title>
        <atom:link rel="alternate" href="https://example.com/prefixed"/>
        <atom:published>2026-12-06T00:00:00Z</atom:published>
        <atom:content>Body</atom:content>
      </atom:entry>
    </atom:feed>
    """

    assert {:ok, %{format: :atom, items: [item]}} = Parser.parse(xml)
    assert item.title == "Prefixed"
    assert item.link == "https://example.com/prefixed"
    assert item.date == "2026-12-06T00:00:00Z"
    assert item.description == "Body"
  end

  test "ignores namespaced elements that only share a local name with standard fields" do
    xml = """
    <feed xmlns="http://www.w3.org/2005/Atom" xmlns:media="http://search.yahoo.com/mrss/">
      <entry>
        <title>Real title</title>
        <link rel="alternate" href="https://example.com/real"/>
        <media:title>Media title</media:title>
        <media:content>Media content</media:content>
      </entry>
    </feed>
    """

    assert {:ok, %{items: [item]}} = Parser.parse(xml)
    assert item.title == "Real title"
    assert item.description == nil
  end

  test "parses RSS 1.0 RDF feeds" do
    xml = """
    <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"
             xmlns="http://purl.org/rss/1.0/"
             xmlns:dc="http://purl.org/dc/elements/1.1/">
      <channel rdf:about="https://example.com">
        <title>RDF feed</title>
      </channel>
      <item rdf:about="https://example.com/rdf">
        <title>RDF Post</title>
        <link>https://example.com/rdf</link>
        <description>rdf desc</description>
        <dc:date>2026-12-06T00:00:00Z</dc:date>
        <category>RDF</category>
        <dc:title>Ignored dc title</dc:title>
      </item>
    </rdf:RDF>
    """

    assert {:ok, %{format: :rss1, items: [item]}} = Parser.parse(xml)
    assert item.title == "RDF Post"
    assert item.link == "https://example.com/rdf"
    assert item.description == "rdf desc"
    assert item.date == "2026-12-06T00:00:00Z"
    assert item.categories == ["RDF"]
  end

  test "parses RSS 0.9 feeds" do
    xml = """
    <rss version="0.91">
      <channel>
        <item>
          <title>Old</title>
          <link>https://example.com/old</link>
          <description>Old desc</description>
        </item>
      </channel>
    </rss>
    """

    assert {:ok, %{format: :rss, items: [item]}} = Parser.parse(xml)
    assert item.title == "Old"
    assert item.link == "https://example.com/old"
  end

  test "returns an empty item list for a valid feed without items" do
    xml = ~s(<rss version="2.0"><channel><title>Empty</title></channel></rss>)
    assert {:ok, %{format: :rss, items: []}} = Parser.parse(xml)
  end

  test "returns clear errors for malformed or unrecognized documents" do
    assert {:error, message} = Parser.parse("<rss><channel>")
    assert message =~ "Invalid XML"

    assert {:error, message} = Parser.parse("<html><body>not a feed</body></html>")
    assert message =~ "not recognized"

    assert {:error, message} = Parser.parse("")
    assert message =~ "Invalid XML"
  end

  test "rejects documents above the byte limit" do
    xml = String.duplicate("x", Parser.max_bytes() + 1)
    assert {:error, message} = Parser.parse(xml)
    assert message =~ "XML document exceeds"
  end

  test "rejects documents nested deeper than 256 elements" do
    open = String.duplicate("<a>", 260)
    close = String.duplicate("</a>", 260)
    xml = ~s(<rss version="2.0"><channel><item>#{open}#{close}</item></channel></rss>)

    assert {:error, message} = Parser.parse(xml)
    assert message =~ "nesting exceeds maximum depth of 256"
  end
end
