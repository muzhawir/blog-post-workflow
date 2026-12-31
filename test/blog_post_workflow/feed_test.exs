defmodule BlogPostWorkflow.FeedTest do
  use ExUnit.Case, async: true

  import BlogPostWorkflow.TestSupport

  alias BlogPostWorkflow.Feed

  @rss """
  <?xml version="1.0" encoding="UTF-8"?>
  <rss version="2.0">
    <channel>
      <title>Test</title>
      <item>
        <title>Hello</title>
        <link>https://example.com/hello</link>
        <description>Desc</description>
        <pubDate>Tue, 01 Dec 2026 10:00:00 GMT</pubDate>
      </item>
    </channel>
  </rss>
  """

  setup do
    stub = :"bpw_stub_#{System.unique_integer([:positive, :monotonic])}"

    resolver = fn
      "example.com" -> {:ok, [{93, 184, 216, 34}]}
      _host -> {:error, :nxdomain}
    end

    {:ok, stub: stub, req_options: [plug: {Req.Test, stub}], resolver: resolver}
  end

  defp feed_options(extra \\ %{}) do
    extra
    |> Map.put_new("feed_list", "https://example.com/feed.xml")
    |> options()
    |> Feed.config()
  end

  defp feed_opts(ctx, extra \\ []) do
    Keyword.merge([req_options: ctx.req_options, resolver: ctx.resolver], extra)
  end

  defp send_xml(conn, xml, content_type \\ "application/rss+xml") do
    conn
    |> Plug.Conn.put_resp_content_type(content_type)
    |> Plug.Conn.send_resp(200, xml)
  end

  test "fetches a feed and sends the configured headers", ctx do
    test_pid = self()

    Req.Test.stub(ctx.stub, fn conn ->
      send(test_pid, {:conn, conn})
      send_xml(conn, @rss)
    end)

    options =
      feed_options(%{"user_agent" => "MyAgent/1.0", "accept_header" => "application/atom+xml"})

    assert {:ok, [item]} =
             Feed.fetch("https://example.com/feed.xml", options, feed_opts(ctx))

    assert item.title == "Hello"
    assert item.link == "https://example.com/hello"
    assert item.description == "Desc"
    assert item.date == "Tue, 01 Dec 2026 10:00:00 GMT"

    assert_receive {:conn, conn}
    assert header(conn.req_headers, "user-agent") == "MyAgent/1.0"
    assert header(conn.req_headers, "accept") == "application/atom+xml"
  end

  test "follows redirects up to the limit", ctx do
    Req.Test.stub(ctx.stub, fn conn ->
      if conn.request_path == "/redirect" do
        conn
        |> Plug.Conn.put_resp_header("location", "/feed.xml")
        |> Plug.Conn.send_resp(302, "")
      else
        send_xml(conn, @rss)
      end
    end)

    assert {:ok, [item]} =
             Feed.fetch("https://example.com/redirect", feed_options(), feed_opts(ctx))

    assert item.title == "Hello"
  end

  test "returns the HTTP status as an error", ctx do
    counter = :counters.new(1, [])

    Req.Test.stub(ctx.stub, fn conn ->
      :counters.add(counter, 1, 1)
      Plug.Conn.send_resp(conn, 404, "not found")
    end)

    assert {:error, "Status code 404"} =
             Feed.fetch("https://example.com/feed.xml", feed_options(), feed_opts(ctx))

    assert :counters.get(counter, 1) == 1
  end

  test "retries 5xx responses up to retry_count with retry_wait_time between attempts", ctx do
    counter = :counters.new(1, [])
    test_pid = self()

    Req.Test.stub(ctx.stub, fn conn ->
      count = :counters.get(counter, 1) + 1
      :counters.add(counter, 1, 1)

      if count < 3 do
        Plug.Conn.send_resp(conn, 500, "boom")
      else
        send_xml(conn, @rss)
      end
    end)

    sleep = fn ms ->
      send(test_pid, {:sleep, ms})
      :ok
    end

    options = feed_options(%{"retry_count" => "2", "retry_wait_time" => "2"})

    assert {:ok, [item]} =
             Feed.fetch("https://example.com/feed.xml", options, feed_opts(ctx, sleep: sleep))

    assert item.title == "Hello"
    assert :counters.get(counter, 1) == 3
    assert_receive {:sleep, 2000}
    assert_receive {:sleep, 2000}
    refute_receive {:sleep, _}
  end

  test "returns the last error after retries are exhausted", ctx do
    counter = :counters.new(1, [])

    Req.Test.stub(ctx.stub, fn conn ->
      :counters.add(counter, 1, 1)
      Plug.Conn.send_resp(conn, 503, "unavailable")
    end)

    options = feed_options(%{"retry_count" => "1"})

    assert {:error, "Status code 503"} =
             Feed.fetch(
               "https://example.com/feed.xml",
               options,
               feed_opts(ctx, sleep: fn _ -> :ok end)
             )

    assert :counters.get(counter, 1) == 2
  end

  test "returns parse errors", ctx do
    Req.Test.stub(ctx.stub, fn conn -> send_xml(conn, "<rss><channel>") end)

    assert {:error, message} =
             Feed.fetch("https://example.com/feed.xml", feed_options(), feed_opts(ctx))

    assert message =~ "Invalid XML"
  end

  test "recognizes a non-feed XML document as an error", ctx do
    Req.Test.stub(ctx.stub, fn conn -> send_xml(conn, "<html><body/></html>") end)

    assert {:error, message} =
             Feed.fetch("https://example.com/feed.xml", feed_options(), feed_opts(ctx))

    assert message =~ "not recognized"
  end

  test "converts latin1 declared in the content type to UTF-8", ctx do
    body =
      ~s(<?xml version="1.0" encoding="ISO-8859-1"?><rss version="2.0"><channel><item>) <>
        "<title>Caf" <>
        <<0xE9>> <>
        "</title><link>https://example.com/cafe</link>" <>
        "</item></channel></rss>"

    Req.Test.stub(ctx.stub, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/rss+xml", "iso-8859-1")
      |> Plug.Conn.send_resp(200, body)
    end)

    assert {:ok, [item]} =
             Feed.fetch("https://example.com/feed.xml", feed_options(), feed_opts(ctx))

    assert item.title == "Café"
  end

  test "converts latin1 declared in the XML prolog to UTF-8", ctx do
    body =
      ~s(<?xml version="1.0" encoding="ISO-8859-1"?><rss version="2.0"><channel><item>) <>
        "<title>Caf" <>
        <<0xE9>> <>
        "</title><link>https://example.com/cafe</link>" <>
        "</item></channel></rss>"

    Req.Test.stub(ctx.stub, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("content-type", "application/rss+xml")
      |> Plug.Conn.send_resp(200, body)
    end)

    assert {:ok, [item]} =
             Feed.fetch("https://example.com/feed.xml", feed_options(), feed_opts(ctx))

    assert item.title == "Café"
  end

  test "rejects unsupported charsets with a clear error", ctx do
    Req.Test.stub(ctx.stub, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/rss+xml", "charset=windows-1252")
      |> Plug.Conn.send_resp(200, @rss)
    end)

    assert {:error, message} =
             Feed.fetch("https://example.com/feed.xml", feed_options(), feed_opts(ctx))

    assert message =~ "Unsupported charset"
    assert message =~ "windows-1252"
  end

  test "rejects invalid UTF-8 without a declared charset", ctx do
    Req.Test.stub(ctx.stub, fn conn -> send_xml(conn, <<0xFF, 0xFE, 0x00>>) end)

    assert {:error, message} =
             Feed.fetch("https://example.com/feed.xml", feed_options(), feed_opts(ctx))

    assert message =~ "not valid UTF-8"
  end

  test "rejects literal private, loopback, link-local, and multicast hosts", ctx do
    for url <- [
          "http://127.0.0.1/feed",
          "http://10.0.0.1/feed",
          "http://172.16.0.1/feed",
          "http://192.168.1.1/feed",
          "http://169.254.169.254/latest/meta-data",
          "http://100.64.0.1/feed",
          "http://224.0.0.1/feed",
          "http://[::1]/feed",
          "http://[fc00::1]/feed",
          "http://[fe80::1]/feed",
          "http://[::ffff:127.0.0.1]/feed"
        ] do
      assert {:error, message} = Feed.fetch(url, feed_options(), feed_opts(ctx))
      assert message =~ "private or reserved address"
    end
  end

  test "rejects localhost names and hosts resolving to private addresses", ctx do
    for url <- ["http://localhost/feed", "http://foo.localhost/feed", "http://printer.local/feed"] do
      assert {:error, message} = Feed.fetch(url, feed_options(), feed_opts(ctx))
      assert message =~ "not allowed"
    end

    resolver = fn
      "internal.example" -> {:ok, [{10, 0, 0, 5}]}
      "mixed.example" -> {:ok, [{93, 184, 216, 34}, {10, 0, 0, 5}]}
    end

    for host <- ["internal.example", "mixed.example"] do
      assert {:error, message} =
               Feed.fetch(
                 "https://#{host}/feed",
                 feed_options(),
                 feed_opts(ctx, resolver: resolver)
               )

      assert message =~ "resolves to a private or reserved address"
    end

    assert {:error, message} =
             Feed.fetch(
               "https://missing.example/feed",
               feed_options(),
               feed_opts(ctx, resolver: fn _ -> {:error, :nxdomain} end)
             )

    assert message =~ "Cannot resolve URL host missing.example"
  end

  test "accepts hosts resolving only to public IPv6 addresses", ctx do
    resolver = fn
      "v6.example" -> {:ok, [{0x2606, 0x2800, 0x0220, 1, 0x0248, 0x1893, 0x25C8, 0x1946}]}
    end

    Req.Test.stub(ctx.stub, fn conn -> send_xml(conn, @rss) end)

    assert {:ok, [item]} =
             Feed.fetch(
               "https://v6.example/feed.xml",
               feed_options(),
               feed_opts(ctx, resolver: resolver)
             )

    assert item.title == "Hello"
  end

  test "does not follow redirects to internal addresses", ctx do
    counter = :counters.new(1, [])

    Req.Test.stub(ctx.stub, fn conn ->
      :counters.add(counter, 1, 1)

      conn
      |> Plug.Conn.put_resp_header("location", "http://169.254.169.254/latest/meta-data/")
      |> Plug.Conn.send_resp(302, "")
    end)

    assert {:error, message} =
             Feed.fetch("https://example.com/redirect", feed_options(), feed_opts(ctx))

    assert message =~ "private or reserved address"
    assert :counters.get(counter, 1) == 1
  end

  test "stops after the maximum redirect count", ctx do
    counter = :counters.new(1, [])

    Req.Test.stub(ctx.stub, fn conn ->
      :counters.add(counter, 1, 1)

      conn
      |> Plug.Conn.put_resp_header("location", "/loop")
      |> Plug.Conn.send_resp(302, "")
    end)

    assert {:error, message} =
             Feed.fetch("https://example.com/loop", feed_options(), feed_opts(ctx))

    assert message =~ "Too many redirects (maximum 5)"
    assert :counters.get(counter, 1) == 6
  end

  test "reports redirects without a Location header", ctx do
    Req.Test.stub(ctx.stub, fn conn -> Plug.Conn.send_resp(conn, 302, "") end)

    assert {:error, message} =
             Feed.fetch("https://example.com/redirect", feed_options(), feed_opts(ctx))

    assert message =~ "missing a Location header"
  end

  test "rejects response bodies larger than max_body_bytes", ctx do
    Req.Test.stub(ctx.stub, fn conn -> send_xml(conn, String.duplicate("a", 101)) end)

    assert {:error, message} =
             Feed.fetch(
               "https://example.com/feed.xml",
               feed_options(),
               feed_opts(ctx, max_body_bytes: 100)
             )

    assert message =~ "Response body exceeds 100 bytes"
  end

  test "timeout_ms is finite and grows with retries and wait time" do
    base = Feed.timeout_ms(feed_options())
    more_retries = Feed.timeout_ms(feed_options(%{"retry_count" => "2"}))
    longer_wait = Feed.timeout_ms(feed_options(%{"retry_wait_time" => "5"}))

    assert base > 0
    assert more_retries > base
    assert longer_wait > base
  end

  defp header(headers, name) do
    case List.keyfind(headers, name, 0) do
      {^name, value} -> value
      nil -> nil
    end
  end
end
