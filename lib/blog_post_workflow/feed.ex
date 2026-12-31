defmodule BlogPostWorkflow.Feed do
  @moduledoc """
  Fetches RSS/Atom feeds over HTTP and parses them into raw items.
  """

  alias BlogPostWorkflow.Feed.Parser
  alias BlogPostWorkflow.Options

  @receive_timeout 60_000
  @connect_timeout 10_000
  @max_redirects 5

  @doc """
  Fetches and parses a feed, retrying up to `retry_count` times.

  Options:

    * `:req_options` - extra options merged into the `Req.get/2` call
    * `:sleep` - function called with milliseconds between attempts
  """
  @spec fetch(String.t(), Options.t(), keyword()) ::
          {:ok, [Parser.raw_item()]} | {:error, String.t()}
  def fetch(url, %Options{} = options, opts \\ []) when is_binary(url) do
    req_options = Keyword.get(opts, :req_options, [])
    sleep = Keyword.get(opts, :sleep, &Process.sleep/1)
    wait_ms = options.retry_wait_time * 1000
    attempts = options.retry_count + 1

    do_fetch(url, options, req_options, sleep, wait_ms, attempts)
  end

  defp do_fetch(url, options, req_options, sleep, wait_ms, attempts_left) do
    case fetch_once(url, options, req_options) do
      {:ok, items} ->
        {:ok, items}

      {:error, reason} ->
        if attempts_left > 1 do
          sleep.(wait_ms)
          do_fetch(url, options, req_options, sleep, wait_ms, attempts_left - 1)
        else
          {:error, reason}
        end
    end
  end

  defp fetch_once(url, %Options{} = options, req_options) do
    headers = [
      {"user-agent", options.user_agent},
      {"accept", options.accept_header}
    ]

    request_options =
      Keyword.merge(
        [
          headers: headers,
          retry: false,
          redirect: true,
          max_redirects: @max_redirects,
          receive_timeout: @receive_timeout,
          connect_options: [timeout: @connect_timeout]
        ],
        req_options
      )

    case Req.get(url, request_options) do
      {:ok, %Req.Response{status: status, headers: resp_headers, body: body}}
      when status in 200..299 and is_binary(body) ->
        parse_response(body, resp_headers, options)

      {:ok, %Req.Response{status: status}} when status in 200..299 ->
        {:error, "Response body is not a binary"}

      {:ok, %Req.Response{status: status}} ->
        {:error, "Status code #{status}"}

      {:error, exception} ->
        {:error, "Request failed: " <> Exception.message(exception)}
    end
  end

  defp parse_response(body, resp_headers, options) do
    with {:ok, xml} <- decode_body(body, resp_headers) do
      tags = Enum.map(options.custom_tags, fn {_variable, tag} -> tag end)

      case Parser.parse(xml, tags) do
        {:ok, %{items: items}} -> {:ok, items}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp decode_body(body, resp_headers) do
    declared = charset_from_headers(resp_headers) || charset_from_xml(body)

    case normalize_charset(declared) do
      charset when charset in [:utf8, nil] -> ensure_utf8(body)
      :latin1 -> convert_latin1(body)
      {:unsupported, name} -> {:error, unsupported_charset_message(name)}
    end
  end

  defp ensure_utf8(body) do
    if String.valid?(body) do
      {:ok, body}
    else
      {:error, "Response body is not valid UTF-8"}
    end
  end

  defp convert_latin1(body) do
    case :unicode.characters_to_binary(body, :latin1, :utf8) do
      converted when is_binary(converted) -> {:ok, fix_xml_encoding(converted)}
      _ -> {:error, "Cannot convert response body from latin1 to UTF-8"}
    end
  end

  defp unsupported_charset_message(name) do
    "Unsupported charset #{inspect(name)}; supported: UTF-8, US-ASCII, ISO-8859-1"
  end

  defp charset_from_headers(headers) do
    content_type =
      case Req.Response.get_header(%Req.Response{headers: headers}, "content-type") do
        [value | _] when is_binary(value) -> value
        _ -> nil
      end

    if is_binary(content_type) do
      case Regex.run(~r/charset\s*=\s*["']?([^"';\s]+)/i, content_type) do
        [_, charset | _] -> charset
        _ -> nil
      end
    end
  end

  defp charset_from_xml(body) do
    head = binary_part(body, 0, min(byte_size(body), 256))

    case Regex.run(~r/<\?xml[^>]*encoding\s*=\s*["']([^"']+)["']/i, head) do
      [_, charset | _] -> charset
      _ -> nil
    end
  end

  defp normalize_charset(nil), do: nil

  defp normalize_charset(charset) when is_binary(charset) do
    normalized = charset |> String.trim() |> String.downcase()

    case normalized do
      value when value in ["utf-8", "utf8"] -> :utf8
      value when value in ["us-ascii", "ascii"] -> :utf8
      value when value in ["iso-8859-1", "iso8859-1", "latin1", "latin-1"] -> :latin1
      "" -> nil
      other -> {:unsupported, other}
    end
  end

  defp fix_xml_encoding(xml) do
    Regex.replace(
      ~r/^(<\?xml[^>]*?encoding\s*=\s*)(["'])[^"']+\2/,
      xml,
      fn _match, prefix, _quote -> prefix <> "\"UTF-8\"" end
    )
  end
end
