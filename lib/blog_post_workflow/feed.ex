defmodule BlogPostWorkflow.Feed do
  @moduledoc """
  Fetches RSS/Atom feeds over HTTP and parses them into raw items.

  Response bodies are bounded, redirects are followed manually with each
  target validated, and hosts that resolve to private or reserved addresses
  are refused.
  """

  alias BlogPostWorkflow.Feed.Config
  alias BlogPostWorkflow.Feed.Parser
  alias BlogPostWorkflow.Options

  @receive_timeout 60_000
  @connect_timeout 10_000
  @max_redirects 5
  @attempt_timeout_ms 120_000
  @redirect_statuses [301, 302, 303, 307, 308]

  @type resolver :: (String.t() -> {:ok, [:inet.ip_address()]} | {:error, term()})

  @type request :: %{
          config: Config.t(),
          req_options: keyword(),
          sleep: (non_neg_integer() -> any()),
          resolver: resolver(),
          max_body_bytes: pos_integer(),
          wait_ms: non_neg_integer()
        }

  @doc """
  Extracts the feed fetch settings from the action options.
  """
  @spec config(Options.t()) :: Config.t()
  def config(%Options{} = options) do
    %Config{
      user_agent: options.user_agent,
      accept_header: options.accept_header,
      custom_tags: options.custom_tags,
      retry_count: options.retry_count,
      retry_wait_time: options.retry_wait_time
    }
  end

  @doc """
  Upper bound in milliseconds for fetching one feed, including retries and
  waits between them.
  """
  @spec timeout_ms(Config.t()) :: pos_integer()
  def timeout_ms(%Config{retry_count: retry_count, retry_wait_time: retry_wait_time})
      when is_integer(retry_count) and is_integer(retry_wait_time) do
    attempts = retry_count + 1
    attempts * (@attempt_timeout_ms + retry_wait_time * 1000) + 5_000
  end

  @doc """
  Fetches and parses a feed, retrying up to `retry_count` times.

  Options:

    * `:req_options` - extra options merged into the `Req.get/2` call
    * `:sleep` - function called with milliseconds between attempts
    * `:resolver` - function resolving a hostname to a list of IP addresses
    * `:max_body_bytes` - maximum response body size (defaults to
      `Parser.max_bytes/0`)

  Returns `{:error, message}` for network failures, non-2xx responses, refused
  hosts/redirects, oversized bodies, invalid XML, or unsupported charsets.
  """
  @spec fetch(String.t(), Config.t(), keyword()) ::
          {:ok, [Parser.raw_item()]} | {:error, String.t()}
  def fetch(url, %Config{} = config, opts \\ []) when is_binary(url) do
    request = %{
      config: config,
      req_options: Keyword.get(opts, :req_options, []),
      sleep: Keyword.get(opts, :sleep, &Process.sleep/1),
      resolver: Keyword.get(opts, :resolver, &default_resolver/1),
      max_body_bytes: Keyword.get(opts, :max_body_bytes, Parser.max_bytes()),
      wait_ms: config.retry_wait_time * 1000
    }

    with :ok <- validate_url(url, request.resolver) do
      do_fetch(url, request, config.retry_count + 1)
    end
  end

  defp do_fetch(url, request, attempts_left) do
    case fetch_once(url, request) do
      {:ok, items} ->
        {:ok, items}

      {:error, reason} ->
        if attempts_left > 1 do
          request.sleep.(request.wait_ms)
          do_fetch(url, request, attempts_left - 1)
        else
          {:error, reason}
        end
    end
  end

  defp fetch_once(url, request) do
    with {:ok, response} <- get(url, request) do
      follow(response, url, request, @max_redirects)
    end
  end

  defp get(url, request) do
    headers = [
      {"user-agent", request.config.user_agent},
      {"accept", request.config.accept_header}
    ]

    collector = fn {:data, chunk}, acc -> collect_body(chunk, acc, request.max_body_bytes) end

    request_options =
      [
        headers: headers,
        retry: false,
        redirect: false,
        receive_timeout: @receive_timeout,
        connect_options: [timeout: @connect_timeout]
      ]
      |> Keyword.merge(request.req_options)
      |> Keyword.put(:redirect, false)
      |> Keyword.put(:into, collector)

    case Req.get(url, request_options) do
      {:ok, %Req.Response{} = response} -> {:ok, response}
      {:error, exception} -> {:error, "Request failed: " <> Exception.message(exception)}
    end
  end

  defp collect_body(chunk, {request, response}, max_body_bytes) do
    case body_chunk(chunk) do
      {:ok, binary} ->
        store_chunk(binary, {request, response}, max_body_bytes)

      :error ->
        halt_body({request, response}, :body_error, "Response body chunk is not binary data")
    end
  end

  defp body_chunk(chunk) when is_binary(chunk), do: {:ok, chunk}

  defp body_chunk(chunk) when is_list(chunk) do
    {:ok, IO.iodata_to_binary(chunk)}
  rescue
    ArgumentError -> :error
  end

  defp body_chunk(_chunk), do: :error

  defp store_chunk(binary, {request, response}, max_body_bytes) do
    size = Req.Response.get_private(response, :body_size, 0) + byte_size(binary)

    if size > max_body_bytes do
      halt_body({request, response}, :body_too_large, true)
    else
      chunks = [binary | Req.Response.get_private(response, :body_chunks, [])]

      response =
        response
        |> Req.Response.put_private(:body_chunks, chunks)
        |> Req.Response.put_private(:body_size, size)

      {:cont, {request, response}}
    end
  end

  defp halt_body({request, response}, key, value) do
    {:halt, {request, Req.Response.put_private(response, key, value)}}
  end

  defp follow(%Req.Response{status: status} = response, url, request, redirects_left)
       when status in @redirect_statuses do
    if redirects_left == 0 do
      {:error, "Too many redirects (maximum #{@max_redirects})"}
    else
      follow_redirect(response, url, request, redirects_left)
    end
  end

  defp follow(%Req.Response{status: status} = response, _url, request, _redirects_left)
       when status in 200..299 do
    cond do
      error = Req.Response.get_private(response, :body_error) ->
        {:error, error}

      Req.Response.get_private(response, :body_too_large, false) ->
        {:error, "Response body exceeds #{request.max_body_bytes} bytes"}

      true ->
        parse_response(response_body(response), response.headers, request.config)
    end
  end

  defp follow(%Req.Response{status: status}, _url, _request, _redirects_left) do
    {:error, "Status code #{status}"}
  end

  defp follow_redirect(response, url, request, left) do
    with {:ok, next_url} <- redirect_url(url, response),
         :ok <- validate_url(next_url, request.resolver),
         {:ok, next_response} <- get(next_url, request) do
      follow(next_response, next_url, request, left - 1)
    end
  end

  defp redirect_url(current_url, response) do
    case Req.Response.get_header(response, "location") do
      [location | _] when is_binary(location) and location != "" ->
        merge_location(current_url, location)

      _ ->
        {:error, "Redirect response is missing a Location header"}
    end
  end

  defp merge_location(current_url, location) do
    with {:ok, current_uri} <- URI.new(current_url),
         {:ok, location_uri} <- URI.new(location) do
      {:ok, current_uri |> URI.merge(location_uri) |> URI.to_string()}
    else
      {:error, _reason} -> {:error, "Redirect response has an invalid Location header"}
    end
  end

  defp response_body(response) do
    response
    |> Req.Response.get_private(:body_chunks, [])
    |> Enum.reverse()
    |> IO.iodata_to_binary()
  end

  # Host validation

  defp validate_url(url, resolver) do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        validate_host(host, resolver)

      {:ok, _uri} ->
        {:error, "URL must use http or https with a host: #{inspect(url)}"}

      {:error, _reason} ->
        {:error, "URL is invalid: #{inspect(url)}"}
    end
  end

  defp validate_host(host, resolver) do
    normalized = host |> String.trim_trailing(".") |> String.downcase()

    if normalized == "localhost" or String.ends_with?(normalized, ".localhost") or
         String.ends_with?(normalized, ".local") do
      {:error, "URL host is not allowed: #{host}"}
    else
      validate_host_address(normalized, host, resolver)
    end
  end

  defp validate_host_address(normalized, original, resolver) do
    case parse_ip(normalized) do
      {:ok, ip} -> validate_ip(ip, original)
      :error -> validate_resolved_host(normalized, original, resolver)
    end
  end

  defp parse_ip(host) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, ip} -> {:ok, ip}
      {:error, _reason} -> :error
    end
  end

  defp validate_ip(ip, host) do
    if public_ip?(ip) do
      :ok
    else
      {:error, "URL host is a private or reserved address: #{host}"}
    end
  end

  defp validate_resolved_host(host, original, resolver) do
    case resolver.(host) do
      {:ok, [_ | _] = addresses} ->
        if Enum.all?(addresses, &public_ip?/1) do
          :ok
        else
          {:error, "URL host resolves to a private or reserved address: #{original}"}
        end

      {:ok, []} ->
        {:error, "URL host did not resolve: #{original}"}

      {:error, reason} ->
        {:error, "Cannot resolve URL host #{original}: #{inspect(reason)}"}

      other ->
        {:error, "Resolver returned unexpected result for #{original}: #{inspect(other)}"}
    end
  end

  defp default_resolver(host) do
    charlist = String.to_charlist(host)
    ipv4 = :inet.getaddrs(charlist, :inet)
    ipv6 = :inet.getaddrs(charlist, :inet6)

    case {ipv4, ipv6} do
      {{:ok, v4}, {:ok, v6}} -> {:ok, v4 ++ v6}
      {{:ok, v4}, {:error, _}} -> {:ok, v4}
      {{:error, _}, {:ok, v6}} -> {:ok, v6}
      {{:error, reason}, {:error, _}} -> {:error, reason}
    end
  end

  defp public_ip?({a, b, c, d} = ip)
       when is_integer(a) and is_integer(b) and is_integer(c) and is_integer(d) do
    not forbidden_ipv4?(ip)
  end

  defp public_ip?({0, 0, 0, 0, 0, 0xFFFF, hi, lo}) do
    public_ip?(embedded_ipv4(hi, lo))
  end

  defp public_ip?({0x2001, 0x0DB8, _, _, _, _, _, _}), do: false
  defp public_ip?({0x2001, 0x0000, _, _, _, _, _, _}), do: false

  defp public_ip?({0x2002, second, third, _, _, _, _, _}) do
    public_ip?(embedded_ipv4(second, third))
  end

  defp public_ip?({first, _, _, _, _, _, _, _}) when first in 0x2000..0x3FFF, do: true
  defp public_ip?(_), do: false

  defp forbidden_ipv4?({0, _, _, _}), do: true
  defp forbidden_ipv4?({10, _, _, _}), do: true
  defp forbidden_ipv4?({100, b, _, _}) when b in 64..127, do: true
  defp forbidden_ipv4?({127, _, _, _}), do: true
  defp forbidden_ipv4?({169, 254, _, _}), do: true
  defp forbidden_ipv4?({172, b, _, _}) when b in 16..31, do: true
  defp forbidden_ipv4?({192, 0, c, _}) when c in [0, 2], do: true
  defp forbidden_ipv4?({192, 88, 99, _}), do: true
  defp forbidden_ipv4?({192, 168, _, _}), do: true
  defp forbidden_ipv4?({198, b, _, _}) when b in 18..19, do: true
  defp forbidden_ipv4?({198, 51, 100, _}), do: true
  defp forbidden_ipv4?({203, 0, 113, _}), do: true
  defp forbidden_ipv4?({a, _, _, _}) when a >= 224, do: true
  defp forbidden_ipv4?(_), do: false

  defp embedded_ipv4(hi, lo) do
    {div(hi, 256), rem(hi, 256), div(lo, 256), rem(lo, 256)}
  end

  # Response parsing

  defp parse_response(body, resp_headers, %Config{} = config) do
    with {:ok, xml} <- decode_body(body, resp_headers) do
      tags = Enum.map(config.custom_tags, fn {_variable, tag} -> tag end)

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
      converted when is_binary(converted) ->
        {:ok, fix_xml_encoding(converted)}

      {kind, _converted, _rest} when kind in [:error, :incomplete] ->
        {:error, "Cannot convert response body from latin1 to UTF-8"}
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
        nil -> nil
      end
    end
  end

  defp charset_from_xml(body) do
    head = binary_part(body, 0, min(byte_size(body), 256))

    case Regex.run(~r/<\?xml[^>]*encoding\s*=\s*["']([^"']+)["']/i, head) do
      [_, charset | _] -> charset
      nil -> nil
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
