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
    {:ok, stub: stub, req_options: [plug: {Req.Test, stub}]}
  end

  defp feed_options(extra \\ %{}) do
    options(Map.merge(%{"feed_list" => "https://example.com/feed.xml"}, extra))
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
             Feed.fetch("https://example.com/feed.xml", options, req_options: ctx.req_options)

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
             Feed.fetch("https://example.com/redirect", feed_options(),
               req_options: ctx.req_options
             )

    assert item.title == "Hello"
  end

  test "returns the HTTP status as an error", ctx do
    counter = :counters.new(1, [])

    Req.Test.stub(ctx.stub, fn conn ->
      :counters.add(counter, 1, 1)
      Plug.Conn.send_resp(conn, 404, "not found")
    end)

    assert {:error, "Status code 404"} =
             Feed.fetch("https://example.com/feed.xml", feed_options(),
               req_options: ctx.req_options
             )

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
             Feed.fetch("https://example.com/feed.xml", options,
               req_options: ctx.req_options,
               sleep: sleep
             )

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
             Feed.fetch("https://example.com/feed.xml", options,
               req_options: ctx.req_options,
               sleep: fn _ -> :ok end
             )

    assert :counters.get(counter, 1) == 2
  end

  test "returns parse errors", ctx do
    Req.Test.stub(ctx.stub, fn conn -> send_xml(conn, "<rss><channel>") end)

    assert {:error, message} =
             Feed.fetch("https://example.com/feed.xml", feed_options(),
               req_options: ctx.req_options
             )

    assert message =~ "Invalid XML"
  end

  test "recognizes a non-feed XML document as an error", ctx do
    Req.Test.stub(ctx.stub, fn conn -> send_xml(conn, "<html><body/></html>") end)

    assert {:error, message} =
             Feed.fetch("https://example.com/feed.xml", feed_options(),
               req_options: ctx.req_options
             )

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
             Feed.fetch("https://example.com/feed.xml", feed_options(),
               req_options: ctx.req_options
             )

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
             Feed.fetch("https://example.com/feed.xml", feed_options(),
               req_options: ctx.req_options
             )

    assert item.title == "Café"
  end

  test "rejects unsupported charsets with a clear error", ctx do
    Req.Test.stub(ctx.stub, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/rss+xml", "charset=windows-1252")
      |> Plug.Conn.send_resp(200, @rss)
    end)

    assert {:error, message} =
             Feed.fetch("https://example.com/feed.xml", feed_options(),
               req_options: ctx.req_options
             )

    assert message =~ "Unsupported charset"
    assert message =~ "windows-1252"
  end

  test "rejects invalid UTF-8 without a declared charset", ctx do
    Req.Test.stub(ctx.stub, fn conn -> send_xml(conn, <<0xFF, 0xFE, 0x00>>) end)

    assert {:error, message} =
             Feed.fetch("https://example.com/feed.xml", feed_options(),
               req_options: ctx.req_options
             )

    assert message =~ "not valid UTF-8"
  end

  defp header(headers, name) do
    case List.keyfind(headers, name, 0) do
      {^name, value} -> value
      nil -> nil
    end
  end
end
