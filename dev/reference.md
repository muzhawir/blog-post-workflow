# Behavior Reference

Blog Post Workflow is an Elixir implementation of [gautamkrishnar/blog-post-workflow](https://github.com/gautamkrishnar/blog-post-workflow). It fetches posts from RSS/Atom feeds and writes them into a marked section of one or more README files.

This document describes the implemented behavior of the action, CLI, and output formats. It is a reference for the current implementation, not a roadmap.

## Execution flow

1. **Read and validate inputs.** Defaults are applied, then values from `INPUTS_JSON` or `INPUT_*` are merged, then CLI flags override them. Boolean values must be `"true"` or `"false"`; numbers must be non-negative integers; strings must be valid UTF-8 and within their documented limits. Invalid input exits with code 1 before any network request or file write.
2. **Fetch feeds.** All feed URLs are fetched concurrently, up to 8 at a time. Each request validates the target host, follows redirects manually with validation on every hop, and enforces timeouts, response-size limits, and retry limits. One failed feed does not cancel the other feeds.
3. **Parse and transform.** Successful feeds are parsed into raw items. Each item is filtered, validated, normalized, truncated, and given its `feedName`. After all feeds are collected, HTML escaping, duplicate removal, sorting, and `max_post_count` selection are applied.
4. **Render.** The selected posts are rendered into the README block using the default or custom template.
5. **Finish.** If nothing was fetched, the README and git are left untouched. With `output_only=true`, results are written as JSON and the README is untouched. Otherwise the README files are updated and, when git is enabled, committed and pushed (or handled by keepalive).
6. **Exit.** Exit code is 0 on success and 1 when validation, a feed, README handling, output handling, or git fails.

## Inputs

Input names match the original action. Boolean inputs accept `"true"` or `"false"`. Empty values for inputs with defaults generally fall back to the default; `filter_comments=""` is the explicit way to disable all comment filters.

### Feed sources and fetching

| Input | Default | Behavior |
|---|---|---|
| `feed_list` | *(required)* | Comma-separated RSS/Atom URLs, trimmed. Maximum 50 URLs. Each URL must be `http` or `https` with a host. |
| `feed_names` | `""` | Comma-separated names paired with `feed_list` by index. An empty entry leaves `feedName` out of that feed's posts. |
| `user_agent` | `rss-parser` | `User-Agent` header for feed requests. Must not contain newlines. |
| `accept_header` | `application/rss+xml` | `Accept` header for feed requests. Must not contain newlines. |
| `retry_count` | `0` | Extra attempts after a failed fetch or parse. Total attempts = `retry_count + 1`. Maximum 10. |
| `retry_wait_time` | `1` | Fixed delay in seconds between attempts. Maximum 60. |

### README and rendering

| Input | Default | Behavior |
|---|---|---|
| `readme_path` | `./README.md` | Comma-separated README paths (maximum 20). Every path must resolve inside the workspace; absolute paths, escaping `..`, and symlinks resolving outside the workspace are rejected. |
| `max_post_count` | `5` | Maximum number of posts kept across all feeds. Non-negative integer. |
| `comment_tag_name` | `BLOG-POST-LIST` | Marker name: `<!-- NAME:START -->` through `<!-- NAME:END -->`. Must not contain whitespace. |
| `template` | `default` | `default` renders the built-in Markdown list; any other value is a custom template. Maximum 10,000 bytes. |
| `categories_template` | `default` | `default` joins categories with `, `. Any other value is applied per category using `$category`. Maximum 10,000 bytes. |
| `date_format` | `UTC:ddd mmm dd yyyy h:MM TT` | Format for `$date`. Maximum 1,000 bytes. |
| `custom_tags` | `""` | Comma-separated `variableName/tagName/` entries for reading extra item elements. Variable names must be unique, valid identifiers, and not reserved. |
| `title_max_length` | `""` | Empty disables truncation. Integer truncates titles after N graphemes and appends `...`. |
| `description_max_length` | `""` | Same as `title_max_length` for descriptions. |
| `tag_post_pre_newline` | `"false"` | Inserts one newline after the START marker and before the END marker. |
| `disable_html_encoding` | `"false"` | By default, `title`, `description`, and custom tag values are HTML-escaped. `"true"` disables escaping. |
| `rand_seed` | `""` | Seed for `$randomEmoji`. |

### Ordering and filtering

| Input | Default | Behavior |
|---|---|---|
| `disable_sort` | `"false"` | `"true"` disables date sorting and preserves feed/item order. |
| `sort_order` | `desc` | `asc` (oldest first) or `desc` (newest first). Only applies when sorting is enabled. |
| `reverse_order` | `"false"` | Reverses the combined order when `disable_sort` is `"true"`. |
| `filter_comments` | `stackoverflow/Comment by $author/,stackexchange/Comment by $author/` | Comment filters. `""` disables all filters. Entries are `stackoverflow`, `stackexchange`, or `source/pattern/`; unknown entries and empty patterns are rejected. |
| `filter_dates` | `""` | Empty disables date filtering. Accepts `daysAgo/N/`, `currentMonth`, or `currentYear`. |
| `remove_duplicates` | `"false"` | Removes later posts whose title or description was already seen. |
| `disable_item_validation` | `"false"` | Disables missing-link dropping and missing-title fallback. |
| `item_exec` | `""` | Not supported. Any non-empty value is rejected with a validation error. |

### Git and output

| Input | Default | Behavior |
|---|---|---|
| `output_only` | `"false"` | Writes JSON results and skips README and git. |
| `skip_commit` | `"false"` | Writes the README without committing it. Keepalive still runs when enabled. |
| `enable_keepalive` | `"true"` | Creates an empty commit when the last commit is more than 50 days old. |
| `gh_token` | `${{ github.token }}` | Token used for push. Never written to logs or `.git/config`. Empty locally unless supplied. |
| `commit_message` | `Updated with the latest blog posts` | Commit message for README updates. |
| `committer_username` | `blog-post-bot` | Git `user.name` for commits. |
| `committer_email` | `blog-post-bot@example.com` | Git `user.email` for commits. |
| `dummy_commit_message` | `dummy commit to keep the repository active, see https://git.io/Jtm4V` | Commit message for keepalive commits. |

### Input limits

`feed_list` accepts at most 50 URLs; `readme_path` at most 20 paths; `template` and `categories_template` at most 10,000 bytes; `date_format` at most 1,000 bytes; `retry_count` at most 10; `retry_wait_time` at most 60 seconds. String inputs must be valid UTF-8. `user_agent`, `accept_header`, and `comment_tag_name` must not contain newlines (and `comment_tag_name` must not contain whitespace).

### Normalized modes

Internally, related flags are combined into one explicit mode:

| Inputs | Effective mode |
|---|---|
| `sort_order=desc` (default) | Sort by date, newest first |
| `sort_order=asc` | Sort by date, oldest first |
| `disable_sort=true`, `reverse_order=false` | Keep input order |
| `disable_sort=true`, `reverse_order=true` | Keep reversed input order |
| `skip_commit=false`, `enable_keepalive=true` | Commit README changes and allow keepalive |
| `skip_commit=false`, `enable_keepalive=false` | Commit README changes without keepalive |
| `skip_commit=true`, `enable_keepalive=true` | Write README only; allow keepalive |
| `skip_commit=true`, `enable_keepalive=false` | Write README only; no git commits or pushes |

When sorting is enabled, `reverse_order` has no effect. When sorting is disabled, `sort_order` has no effect.

## HTTP fetching and security

- **Host validation.** Requests are rejected when the host is `localhost`, ends in `.localhost` or `.local`, is a literal private/reserved IP address, or resolves to any non-public address. DNS resolution must return only public addresses. Blocked address classes include private, loopback, link-local, shared/CGNAT, documentation, benchmark, reserved, multicast, IPv6 loopback/ULA/link-local/documentation, IPv4-mapped IPv6, and non-public embedded 6to4 addresses.
- **Redirects.** Redirects are followed manually up to 5 times. Each redirect target is resolved against the current URL and validated with the same host rules. Missing or invalid `Location` headers and redirect loops fail the feed.
- **Limits.** Response bodies are capped at 10 MiB. XML documents are capped at 10 MiB and a nesting depth of 256 elements. Connection timeout is 10 seconds and receive timeout is 60 seconds for each request. A feed worker task has an overall deadline of `(retry_count + 1) * (120 seconds + retry_wait_time) + 5 seconds`.
- **Retries.** Network failures, non-2xx statuses, invalid redirects, disallowed hosts, oversized bodies, malformed XML, unsupported feeds, and charset failures are retried up to `retry_count` times with a fixed `retry_wait_time` delay.
- **Charsets.** UTF-8 is the default. `us-ascii` and `iso-8859-1`/`latin1` are converted to UTF-8 based on the `Content-Type` charset or XML declaration. Other charsets fail the feed with a clear error. Invalid UTF-8 fails the feed.

## Feed formats and field mapping

The feed format is detected from the root element and namespace, not from the prefix:

- **Atom:** `<feed>` in the Atom namespace (or no namespace).
- **RSS 2.0 / 0.9:** `<rss>`.
- **RSS 1.0 / RDF:** `<rdf:RDF>`.

RSS 0.9 and RSS 1.0 use the same field mapping as RSS 2.0 where fields overlap.

| Post field | RSS | Atom | Notes |
|---|---|---|---|
| `title` | `<title>` | `<title>` | Trimmed. RSS 1.0 also accepts `<dc:title>`. |
| `url` | `<link>` | `<link rel="alternate">`, otherwise the first `<link>` | Trimmed. |
| `description` | `<description>` | `<content>` | Does not use `content:encoded` or `<summary>`, matching upstream. Default `""`. |
| Internal date | `<pubDate>`, fallback `<dc:date>` | `<published>`, fallback `<updated>` | Optional. |
| `categories` | All `<category>` elements | All `<category term="…">` elements | RSS category text; Atom `term` attribute. |
| Internal author | `<author>` | `<author><name>` | Used only by comment filters. |
| Custom tags | Child element matching `custom_tags` | Same | Value is trimmed element text. Empty values are omitted. |
| `feedName` | From `feed_names` by feed index | Same | Not HTML-escaped. |

Dates are parsed into UTC from ISO 8601, RFC 2822/RFC 1123 (for example `Tue, 01 Dec 2026 10:00:00 GMT`), or asctime (`Tue Dec  1 10:00:00 2026`). Unparseable or missing dates are treated as absent and never fail a feed. When sorting is disabled, dates are still parsed for `$date` and `filter_dates`, but are omitted from the JSON `results` output.

## Filtering and validation

### Comment filters

`filter_comments` is comma-separated. Valid entries are `stackoverflow`, `stackexchange`, or `source/pattern/`.

- `stackoverflow`: drops a post when the URL host is exactly `stackoverflow.com` and the title starts with the pattern after replacing `$author` with the item author.
- `stackexchange`: same rule with host `stackexchange.com`.
- A `source/pattern/` entry overrides the pattern for that source. If the same source appears more than once, the last pattern wins.
- Missing authors are replaced with an empty string.
- Unknown sources, malformed entries, and empty patterns are validation errors.

### Date filters

`filter_dates` accepts:

- `daysAgo/N/`: keep posts whose date is greater than or equal to now minus N days (`N` is a non-negative integer).
- `currentMonth`: keep posts in the current UTC month and year.
- `currentYear`: keep posts in the current UTC year.
- Empty string: keep all posts.

Posts without a date always pass date filters.

### Duplicate removal

When `remove_duplicates=true`, a post is dropped if its trimmed title or trimmed description was already seen in an earlier post. Empty titles and descriptions are ignored. Deduplication applies across all feeds, preserves the first occurrence, and runs after truncation and HTML escaping and before sorting/selection.

### Item validation

With `disable_item_validation=false` (default):

- Missing or empty `url`: the post is dropped with a warning; the feed still succeeds.
- Missing or empty `title`: a warning is emitted and the title becomes `[No Title] - <last URL segment>`, or `[No Title] - Post` when the URL has no usable segment.
- Missing date: kept; it sorts after dated posts when sorting is enabled.

With `disable_item_validation=true`, missing fields remain empty and no warnings are emitted.

### Truncation and HTML escaping

- Truncation trims the value, slices at most N graphemes, trims the slice again, and appends `...` only when the value was actually longer. For a non-empty value, N=0 produces `...`.
- HTML escaping runs after truncation unless `disable_html_encoding=true`. It replaces `&` → `&amp;`, `<` → `&lt;`, `>` → `&gt;`, `'` → `&#39;`, `"` → `&quot;`, `(` → `&lpar;`, `)` → `&rpar;` (`&` first).
- Escaping applies only to `title`, `description`, and custom tag values. `url`, `categories`, and `feedName` are never escaped.

## Templates

A custom template is evaluated once per selected post, and the rendered results are concatenated without an implicit separator.

| Variable | Value |
|---|---|
| `$title` | Post title after truncation and HTML escaping. |
| `$url` | Post URL. |
| `$description` | Post description after truncation and HTML escaping. |
| `$date` | Date formatted according to `date_format`; empty when the post has no date. |
| `$counter` | 1-based index in the final list. |
| `$feedName` | Feed name; empty if not set. |
| `$categories` | Categories rendered according to `categories_template`. |
| `$newline` | One newline character. |
| `$randomEmoji(a,b,c)` | Deterministic emoji chosen per post. |
| `$emojiKey(a,b,c)` | Emoji chosen by post index. |
| `$variableName` | Value of a matching `custom_tags` variable; empty if absent. |

- Substitution is single-pass: text inserted for one variable is not scanned again for variables.
- Variable names are replaced only when followed by a character other than a letter, digit, or `_`.
- Unknown `$` sequences are left unchanged.
- Custom tag variable names cannot collide with built-in variable names.
- If a `$randomEmoji(` or `$emojiKey(` call is missing a closing `)`, it is left unchanged.

### Default template

`template=default` produces a block with a leading newline, one `- [title](url)` line per post separated by newlines, and a trailing newline:

```text
\n- [title](url)\n- [title](url)\n
```

For two posts A and B this is `"\n- [A](a)\n- [B](b)\n"`. A custom template has no automatic newlines; use `$newline` explicitly.

### Categories

- `categories_template=default`: `$categories` joins categories with `", "`; no categories yields `""`.
- Any other value: `$category` is replaced for each category and the results are concatenated. For example, `<code>$category</code> ` with two categories yields `<code>one</code> <code>two</code> `.
- Categories are not HTML-escaped.

### Emoji

Parameters are taken from the first `$randomEmoji(...)` or `$emojiKey(...)` occurrence: text between parentheses is split on commas and trimmed. Every occurrence in the template uses the same choice for a given post.

- `$emojiKey(a,b,c)`: post index 0 uses the first choice, index 1 the second, and so on modulo the number of choices.
- `$randomEmoji(a,b,c)`: the index is the first 8 bytes of SHA-256 over `"blog-post-workflow:" + seed`, modulo the number of choices. The seed is `rand_seed` when set, otherwise `GITHUB_REPOSITORY` inside GitHub Actions, otherwise `"example"`, followed by the post index. The result is deterministic for the same configuration and post list and can be changed with `rand_seed`.

## Date format tokens

All times are UTC. A leading `UTC:` or `GMT:` is stripped; without a prefix, UTC is still used. Named masks such as `isoDateTime` are not supported; use tokens directly.

| Token | Meaning | Example for 2026-12-31 07:05:09 UTC |
|---|---|---|
| `d`, `dd` | Day of month, unpadded/padded | `31`, `31` |
| `ddd`, `dddd` | Short/long English weekday | `Thu`, `Thursday` |
| `DDD`, `DDDD` | Relative day (`Ysd`/`Tdy`/`Tmw`, `Yesterday`/`Today`/`Tomorrow`), otherwise weekday | `Thu` |
| `m`, `mm`, `mmm`, `mmmm` | Month number, padded month, short name, long name | `12`, `12`, `Dec`, `December` |
| `yy`, `yyyy` | Two/four digit year | `26`, `2026` |
| `h`, `hh`, `H`, `HH` | 12-hour/24-hour hour, unpadded/padded | `7`, `07`, `7`, `07` |
| `M`, `MM` | Minute, unpadded/padded | `5`, `05` |
| `s`, `ss` | Second, unpadded/padded | `9`, `09` |
| `l`, `L` | Milliseconds, 3/2 digits | `000`, `00` |
| `t`, `tt`, `T`, `TT` | Lowercase/uppercase AM/PM marker | `a`, `am`, `A`, `AM` |
| `S` | Ordinal suffix | `st` |
| `N` | ISO weekday (Monday=1) | `4` |
| `W`, `WW` | ISO week, unpadded/padded | `53`, `53` |
| `o`, `p` | UTC offset | `+0000`, `+00:00` |
| `Z` | Zone name | `UTC` |
| `'…'`, `"…"` | Literal text; quotes are removed | |

Other characters are copied unchanged.

## README updates

For `comment_tag_name=NAME`, the action looks for:

```markdown
<!-- NAME:START -->
<!-- NAME:END -->
```

The search matches upstream behavior: find the first `<!-- NAME:START`, then the first `-->` after it, then the first `<!-- NAME:END` after that. If any part is missing, the run fails with code 1 and no file is written.

Only the content between the end of the START comment and the start of the END comment is replaced:

```text
before + content_before_closing_START + ("\n" if tag_post_pre_newline) + block + ("\n" if tag_post_pre_newline) + from_END_comment_onward
```

All other characters are preserved. All configured `readme_path` files are validated, read, and rendered before any write happens. Duplicate paths are processed once. If any path is outside the workspace (including after symlink resolution), missing markers, or unreadable, no file is modified. Files are written only when their content changes.

## Git and keepalive

Git operations run through `System.cmd` in the workspace and are enabled only when `GITHUB_ACTIONS=true` or the CLI flag `--commit` is passed.

- **Pull:** `git config pull.rebase true`, then `git pull`, before reading README files.
- **Commit:** stages the configured README paths and commits with the configured message and identity using `git -c user.name=... -c user.email=... commit`.
- **Push:** sends the token as an `Authorization: Basic ...` header through environment-based git config (`GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_*`, `GIT_CONFIG_VALUE_*`), never by embedding it in the remote URL or writing it to `.git/config`. The remote stays `origin`.
- **Existing checkout credentials:** if `actions/checkout` already persisted an Authorization header with the same token, that header is used. If it has a different token, the local header is temporarily removed for the push and restored afterwards, avoiding GitHub's duplicate Authorization header rejection.
- **Authentication failures:** push errors that look like 403/permission failures include a hint to check `permissions: contents: write`, then exit 1.
- **Keepalive:** reads the last commit time with `git log -1 --format=%ct`. If there is no commit or it is 50 days old or newer, nothing happens. If it is older than 50 days, an empty commit with `dummy_commit_message` is created and pushed. Keepalive still runs with `skip_commit=true` when `enable_keepalive=true`; disable it with `enable_keepalive=false`.

## Output

The action exposes one output, `results`: a JSON array of the final selected posts.

```json
{
  "title": "Belajar &amp; menulis Elixir",
  "url": "https://example.com/elixir",
  "description": "&lt;p&gt;Catatan pertama&lt;/p&gt;",
  "categories": ["Elixir", "Belajar"],
  "feedName": "Blog",
  "date": "2026-12-01T10:00:00Z",
  "poster": "https://example.com/poster.png"
}
```

- `title`, `url`, `description` (string, possibly empty), and `categories` (array, possibly empty) are always present.
- `feedName` is present only when the corresponding `feed_names` entry is non-empty.
- Custom tag fields are present only when the item had a non-empty value.
- `date` (ISO 8601 UTC) is present only when sorting is enabled and the post has a date.
- HTML escaping applies to `title`, `description`, and custom tag values before they enter the output. `url`, `categories`, and `feedName` are not escaped.

With `output_only=true`, the same JSON is written as `results=<single-line JSON>` to `$GITHUB_OUTPUT` (when the variable is set) and to `<tmp_dir>/blog_post_workflow_output.json` (`System.tmp_dir!()`, usually `/tmp`).

## Exit codes and logging

- **Exit 0:** success, including when no README change was needed and there were no feed failures.
- **Exit 1:** invalid input, missing README or markers, file read/write failure, git pull/commit/push or keepalive failure, output write failure, or at least one feed failed after retries. A failed feed does not prevent other feeds from being processed or README updates from being attempted.
- Logs go to stdout.
- Inside GitHub Actions (`GITHUB_ACTIONS=true`), errors and warnings use GitHub annotations (`::error::` and `::warning::`); otherwise they use `error: ` and `warning: `. Annotation messages escape `%`, newlines, and `\r`.
- Tokens never appear in logs or error messages.

## Architecture

```text
action.yml                       # Composite action definition and defaults
lib/
  blog_post_workflow.ex
  blog_post_workflow/
    cli.ex                       # CLI entry point and flag parsing
    action.ex                    # GitHub environment, inputs, outputs, annotations
    options.ex                   # input parsing, validation, normalized modes
    options/git.ex               # git/commit/keepalive settings
    pipeline.ex                  # end-to-end flow and per-feed error isolation
    feed.ex                      # HTTP fetch, retries, host/redirect checks, charset handling
    feed/config.ex               # fetch settings passed to worker tasks
    feed/parser.ex               # Saxy handlers for RSS and Atom
    post.ex                      # post normalization, dates, truncation, escaping
    filter.ex                    # comment/date filters and duplicate removal
    template.ex                  # default/custom templates, categories, emoji
    date_format.ex               # dateformat token implementation
    readme.ex                    # marker replacement
    git.ex                       # pull, commit, push, keepalive
    log.ex                       # logs and GitHub annotations
test/                            # ExUnit tests
dev/reference.md                 # this document
```

Data flow:

```text
inputs -> Options -> Feed.Config
  -> Feed.fetch (parallel, supervised tasks) -> raw items + per-feed errors
  -> Post.transform (filters, validation, truncation, normalization)
  -> Post.encode_html -> Filter.remove_duplicates -> select/sort -> Template.render
  -> output_only ? JSON output : README plan/write -> Git
```

`Pipeline.run(options, deps)` accepts injectable dependencies for tests: `:env`, `:now`, `:fetch`, `:fetch_timeout_ms`, `:sleep`, `:req_options`, `:log`, `:commit`, `:workspace`, and `:tmp_dir`. Production defaults use Req, `DateTime.utc_now/0`, the real filesystem, `Git`, `Action`, and `System.get_env/1`. Pure modules (parser, template, filters, date formatting, README replacement) do not perform IO.

Runtime dependencies are `req` (HTTP) and `saxy` (XML), plus Elixir 1.20's built-in `JSON` module. `jason` remains as a transitive dependency of Req. Development/test dependencies are `credo`, `dialyxir`, `styler`, and `plug` (test-only).

## Tests and CI

The suite covers:

- Options defaults, validation, limits, normalized modes, filter parsing, and custom tags.
- Feed parsing for RSS 2.0, RSS 0.9, RSS 1.0, and Atom, including CDATA, entities, custom tags, categories, dates, malformed XML, non-feed XML, and size/depth limits.
- Feed fetching with `Req.Test` stubs: status codes, redirects, missing/invalid locations, private-host rejection, retries with an injected clock, timeouts, charset conversion, body-size limits, and malformed XML.
- Post normalization, date parsing, truncation, and HTML escaping.
- Template variables, categories, emoji selection, date format tokens, README marker replacement, and CLI behavior.
- Git pull/commit/push/keepalive using temporary repositories and a local bare remote.
- Pipeline behavior including error isolation, output-only mode, symlink confinement, duplicate removal, and sorting/filtering.

CI runs `mix deps.get --check-locked`, `mix compile --warnings-as-errors`, `mix test`, `mix format --check-formatted`, `mix credo --strict`, `mix hex.audit`, and `mix dialyzer`. See `.github/workflows/ci.yml`.

## Differences from the original JavaScript action

| Area | Original JavaScript action | Elixir implementation | Reason |
|---|---|---|---|
| `item_exec` | Runs arbitrary JavaScript per item | Not supported; non-empty input is rejected | Avoids a JS runtime/NIF and code execution from input. |
| `remove_duplicates` | Within a single feed | Across all feeds | The output is one combined README list; duplicates across sources should not appear. |
| Item validation | `reject` inside `map` does not take effect | Missing links are dropped; missing titles get a fallback; warnings are logged | Makes the documented validation behavior real. |
| Invalid inputs | Often fall back to defaults or `NaN` | Rejected with a clear error | Prevents silently changing configuration. |
| Unknown `filter_comments` entries | Ignored | Rejected | Prevents typos from silently disabling a filter. |
| `readme_path` outside workspace | Allowed | Rejected, including symlink escapes | Restricts file writes to the action workspace. |
| Retry bounds | Unlimited | `retry_count` ≤ 10, `retry_wait_time` ≤ 60 seconds | Makes total runtime bounded and predictable. |
| `output_only` | Still runs `git pull` | Does not touch git | Output mode works without a checkout. |
| Template substitution | Sequential replace; inserted values can trigger later replacements | Single-pass | Feed content must not be interpreted as template syntax. |
| Truncation | Per JavaScript code point | Per grapheme | Avoids splitting emoji and combining characters. |
| `$randomEmoji` | npm `random-seed` PRNG | SHA-256 of seed and index | Deterministic across OTP versions and requires no extra dependency. |
| `$date` without date / sorting disabled | Depends on `dateFormat(undefined)` | Always parsed for filters; empty when absent; omitted from results when sorting is disabled | Predictable output and date filtering. |
| Atom categories | Not read | Read from `category term` | Standard Atom feeds include categories. |
| RSS 1.0 date | `<dc:date>` not used for sorting | Used as fallback for `<pubDate>` | RSS 1.0 has no `pubDate`. |
| Keepalive | `keepalive-workflow` package | Empty commit through git | No extra dependency and no token in the remote URL. |
| Charsets other than UTF-8/latin1/ASCII | Partially supported by Node | Rejected with a clear error | Avoids a large conversion table in this version. |
| Atom `content type="xhtml"` | Re-serialized as HTML | Text content only | Nested XHTML is rare. |
