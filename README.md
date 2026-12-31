# Blog Post Workflow

[![CI](https://github.com/muzhawir/blog-post-workflow/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/muzhawir/blog-post-workflow/actions/workflows/ci.yml)

An Elixir implementation of [blog-post-workflow](https://github.com/gautamkrishnar/blog-post-workflow): a GitHub Action that fetches your latest RSS/Atom posts and writes them into a marked section of one or more README files.

It is a drop-in replacement for the original JavaScript action: input names, defaults, output shape, README markers, and list formatting are compatible. Behavior differences are documented in the [behavior reference](dev/reference.md).

## Quick start

### 1. Add markers to your README

The action only updates the content between two HTML comments. Add them wherever the post list should appear:

```markdown
## Latest posts

<!-- BLOG-POST-LIST:START -->
<!-- BLOG-POST-LIST:END -->
```

The first matching marker pair is replaced on each run. Everything outside the markers is left untouched.

### 2. Add a workflow

Create `.github/workflows/blog-post-workflow.yml`:

```yaml
name: Latest blog post workflow

on:
  schedule:
    - cron: '0 0 * * *'
  workflow_dispatch:

permissions:
  contents: write

jobs:
  update-readme:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: muzhawir/blog-post-workflow@v1.0.0
        with:
          feed_list: "https://example.com/feed.xml,https://dev.to/feed/username"
          feed_names: "Blog,Dev.to"
```

Requirements for the workflow:

- `permissions: contents: write` so the job token can push the updated README.
- A README containing the markers, committed before the first run.
- `feed_list` set to one or more `http`/`https` RSS or Atom feed URLs, separated by commas.

The default `gh_token` is `${{ github.token }}`. The action works with the default `actions/checkout` persisted credentials and with `persist-credentials: false`.

### 3. Run it

Commit the workflow and README, then trigger the workflow manually with **workflow_dispatch** or wait for the schedule. The first run installs Erlang/Elixir in the job and builds the escript, so expect some startup time before the feed fetch begins.

After a successful run, the README looks like this:

```markdown
## Latest posts

<!-- BLOG-POST-LIST:START -->
- [Latest post title](https://example.com/latest)
- [Another post](https://dev.to/username/post)
<!-- BLOG-POST-LIST:END -->
```

The action commits and pushes only when the README content changes. It can also create a keepalive commit when the repository has had no commit for 50 days; set `enable_keepalive: false` to disable that behavior.

## How it works

1. Reads inputs from the action environment, applies defaults, and validates every value before any network request.
2. Fetches all feeds concurrently (up to 8 at a time), with configurable retries, HTTP timeouts, redirect limits, body-size limits, and protections against private/internal hosts.
3. Parses RSS 1.0/2.0 and Atom feeds into posts, then normalizes, filters, deduplicates, sorts, truncates, and escapes the content.
4. Renders the post block and replaces the content between the README markers, then commits and pushes the changed files when git is enabled.
5. Optionally emits the post list as JSON instead of modifying the README (`output_only: true`).

A failed feed is reported and does not prevent other feeds from being processed; the run still exits with code 1 so the failure is visible in Actions.

## Configuration

The most commonly used inputs are listed below. All input names match the original action. Boolean inputs are strings: use `"true"` or `"false"`.

### Feed and fetching

| Input | Default | Description |
|---|---|---|
| `feed_list` | *(required)* | Comma-separated RSS/Atom URLs. Each URL must use `http` or `https`. Maximum 50 URLs. |
| `feed_names` | `""` | Comma-separated feed names matched to `feed_list` by position. Empty entries leave `feedName` out of the output. |
| `retry_count` | `0` | Number of retries after a failed fetch or parse attempt. Maximum 10. |
| `retry_wait_time` | `1` | Fixed delay in seconds between retry attempts. Maximum 60. |
| `user_agent` | `rss-parser` | `User-Agent` header used for feed requests. |
| `accept_header` | `application/rss+xml` | `Accept` header used for feed requests. |

### README and presentation

| Input | Default | Description |
|---|---|---|
| `readme_path` | `./README.md` | Comma-separated README paths to update. Paths must stay inside the workspace; symlinks pointing outside the workspace are rejected. Maximum 20 paths. |
| `max_post_count` | `5` | Maximum number of posts to show across all feeds. |
| `comment_tag_name` | `BLOG-POST-LIST` | Marker name. The README must contain `<!-- NAME:START -->` and `<!-- NAME:END -->`. |
| `template` | `default` | `default` renders the built-in Markdown list; any other value is a custom template. |
| `categories_template` | `default` | Template for each category in `$categories`. |
| `date_format` | `UTC:ddd mmm dd yyyy h:MM TT` | Format for the `$date` variable. |
| `title_max_length` | `""` | Truncate titles after this many characters; empty disables truncation. |
| `description_max_length` | `""` | Truncate descriptions after this many characters; empty disables truncation. |
| `tag_post_pre_newline` | `"false"` | Insert a newline after the start marker and before the end marker. |

### Sorting and filtering

| Input | Default | Description |
|---|---|---|
| `sort_order` | `desc` | `desc` (newest first) or `asc` (oldest first) when sorting is enabled. |
| `disable_sort` | `"false"` | Disable sorting by publish date and keep feed order. |
| `reverse_order` | `"false"` | Reverse the combined order when `disable_sort` is `"true"`. |
| `filter_dates` | `""` | Keep posts from `daysAgo/N/`, `currentMonth`, or `currentYear`. |
| `remove_duplicates` | `"false"` | Remove posts with a title or description already seen. |
| `disable_item_validation` | `"false"` | Disable title/link fallback and validation. |

### Git and output

| Input | Default | Description |
|---|---|---|
| `output_only` | `"false"` | Only emit results as JSON and skip README/git updates. |
| `skip_commit` | `"false"` | Write the README without committing it. |
| `enable_keepalive` | `"true"` | Create an empty commit when the last commit is older than 50 days. |
| `gh_token` | `${{ github.token }}` | Token used for pushing. It is never written to logs or `.git/config`. |
| `commit_message` | `Updated with the latest blog posts` | Commit message for README updates. |
| `committer_username` | `blog-post-bot` | Git `user.name` for commits. |
| `committer_email` | `blog-post-bot@example.com` | Git `user.email` for commits. |

The full input list, including `custom_tags`, `filter_comments`, `disable_html_encoding`, `rand_seed`, `dummy_commit_message`, templates, emoji, and the unsupported `item_exec`, is documented in the [action input reference](action.yml) and the [behavior reference](dev/reference.md).

### Output

The action exposes one output, `results`: a JSON string containing the final post array. When `output_only` is `"true"`, the same JSON is written to `$GITHUB_OUTPUT` and to `/tmp/blog_post_workflow_output.json`.

## Local development

See the [development guide](DEVELOPMENT.md) for requirements, setup, running the CLI locally, and the development checks.

## Troubleshooting

### `Cannot find the comment tag on the readme`

The marker start and end comments are missing or the marker name does not match. Check that the README contains both `<!-- BLOG-POST-LIST:START -->` and `<!-- BLOG-POST-LIST:END -->`, or set `comment_tag_name` to match the markers you use.

### Push rejected or authentication failed

Confirm that the workflow job has `permissions: contents: write`. For repositories using custom tokens or protected branches, verify that `gh_token` has permission to push. The action uses the token as an HTTP Authorization header and does not write it into `.git/config`.

### The action cannot be used from my public repository

The action repository is currently private. It must be made public before public repositories can use `uses: muzhawir/blog-post-workflow@v1.0.0`.

### Local run does not commit or push

Local runs disable git operations by default. Pass `--commit` (and make sure the workspace has a remote and credentials) or run with `GITHUB_ACTIONS=true` to enable git pull/commit/push.

## License

Licensed under the [MIT license](LICENSE).
