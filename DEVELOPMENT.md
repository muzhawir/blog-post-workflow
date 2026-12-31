# Development

This guide covers running and developing Blog Post Workflow outside GitHub Actions. Run all commands from the repository root.

[Back to README](README.md)

## Requirements

- [mise](https://mise.jdx.dev/) (recommended) to install the pinned runtime from `mise.toml`
- Or manually installed Erlang/OTP 29.2.1 and Elixir 1.20.5-otp-29
- Git and a network connection to install Hex dependencies

## Setup

```shell
mise install
mix deps.get
mix escript.build
```

If Hex is not installed yet:

```shell
mix local.hex --force
```

The build produces the executable `./blog_post_workflow` in the repository root. It is a build artifact and is ignored by git.

## Run locally

Print the CLI options:

```shell
./blog_post_workflow --help
```

The target file must already contain the README markers. For a safe preview in the repository root, create a temporary README with the markers and point `--readme-path` at it:

```shell
cat > preview-README.md <<'EOF'
## Latest posts

<!-- BLOG-POST-LIST:START -->
<!-- BLOG-POST-LIST:END -->
EOF

./blog_post_workflow \
  --feed-list=https://example.com/feed.xml \
  --readme-path=./preview-README.md \
  --max-post-count=5
```

Replace the example feed URL with a real RSS or Atom feed, then inspect `preview-README.md` and delete it when done.

Inputs can also come from flags, `INPUTS_JSON`, or `INPUT_*` environment variables:

```shell
INPUTS_JSON='{"feed_list":"https://example.com/feed.xml","readme_path":"./README.md","max_post_count":"3"}' \
  ./blog_post_workflow
```

```shell
INPUT_FEED_LIST=https://example.com/feed.xml \
INPUT_README_PATH=./README.md \
  ./blog_post_workflow
```

Locally, git pull/commit/push is disabled unless `--commit` is passed or `GITHUB_ACTIONS=true` is set. Without either, the README is still written, but no git operation is performed. `--commit` expects the workspace to be a git repository with a configured remote and working credentials.

## Tests and checks

```shell
mix test
mix format --check-formatted
mix credo --strict
mix dialyzer
mix hex.audit
```

The project CI runs the same checks, including `mix deps.get --check-locked` and `mix compile --warnings-as-errors`.

## Project structure

```text
action.yml                       # GitHub Action definition and input defaults
lib/blog_post_workflow/
  cli.ex                         # CLI entry point and flag parsing
  action.ex                      # GitHub environment and GITHUB_OUTPUT handling
  options.ex                     # input parsing, validation, and normalized modes
  options/git.ex                 # git/commit/keepalive configuration
  pipeline.ex                    # end-to-end flow and per-feed error isolation
  feed.ex                        # HTTP fetch, retries, host checks, charset handling
  feed/config.ex                 # fetch settings passed to worker tasks
  feed/parser.ex                 # Saxy handlers for RSS and Atom
  post.ex                        # post normalization, dates, filtering fields
  filter.ex                      # comment/date filtering and duplicate removal
  template.ex                    # default/custom templates and emoji
  date_format.ex                 # dateformat token implementation
  readme.ex                      # README marker replacement
  git.ex                         # pull, commit, push, and keepalive
  log.ex                         # logging and GitHub annotations
test/                            # ExUnit tests
dev/reference.md                 # behavior reference and compatibility notes
```
