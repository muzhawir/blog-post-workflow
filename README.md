# Blog Post Workflow

Elixir rebuild of [blog-post-workflow](https://github.com/gautamkrishnar/blog-post-workflow): a GitHub Action that puts your latest RSS/Atom posts into a marked section of a README.

> [!NOTE]
> Early stage. Only the Mix project skeleton, CI, the CLI `--help`, and the design spec exist. The pipeline is not implemented yet.

## Design

The full plan, inputs, behavior, differences from the JavaScript original, and open decisions are in [dev/spec.md](dev/spec.md).

## Planned usage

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
      - uses: <owner>/blog-post-workflow@v1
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

## Development

```shell
mix deps.get
mix test
mix format --check-formatted
mix credo --strict
mix dialyzer
mix escript.build
./blog_post_workflow --help
```

## License

MIT, see [LICENSE](LICENSE).
