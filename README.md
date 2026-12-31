# Blog Post Workflow

Elixir rebuild of [blog-post-workflow](https://github.com/gautamkrishnar/blog-post-workflow): a GitHub Action that puts your latest RSS/Atom posts into a marked section of a README.

## Usage

`.github/workflows/blog-post-workflow.yml`:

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

README:

```markdown
## Latest posts
<!-- BLOG-POST-LIST:START -->
<!-- BLOG-POST-LIST:END -->
```

The action is published as `muzhawir/blog-post-workflow` with tag `v1.0.0`. The repository is private for now, so public repositories (including the profile README) cannot use it until it is made public. Inputs and behavior match the original action except for the differences listed in the spec. The action works with the default `actions/checkout` (persisted credentials) as well as `persist-credentials: false`.

## Design

Inputs, defaults, behavior, differences from the JavaScript original, and the remaining publishing steps are in [dev/spec.md](dev/spec.md).

## Local usage

```shell
mix deps.get
mix escript.build
./blog_post_workflow --help
./blog_post_workflow --feed-list=https://example.com/feed.xml --readme-path=./README.md
```

Inputs also come from `INPUTS_JSON` or `INPUT_*` environment variables. Locally, git pull/commit/push is skipped unless `--commit` is passed; README files are still written.

## Development

```shell
mix test
mix format --check-formatted
mix credo --strict
mix dialyzer
```

## License

MIT, see [LICENSE](LICENSE).
