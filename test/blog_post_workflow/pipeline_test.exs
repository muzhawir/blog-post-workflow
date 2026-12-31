defmodule BlogPostWorkflow.PipelineTest do
  use ExUnit.Case, async: true

  import BlogPostWorkflow.TestSupport

  alias BlogPostWorkflow.Options
  alias BlogPostWorkflow.Pipeline

  @now ~U[2026-12-15 12:00:00Z]
  @markers "<!-- BLOG-POST-LIST:START -->\n<!-- BLOG-POST-LIST:END -->"
  @default_readme "# Posts\n#{@markers}\n\nFooter\n"

  defp item(title, url, date \\ nil, extra \\ %{}) do
    Map.merge(
      %{
        title: title,
        link: url,
        date: date,
        description: "",
        categories: [],
        author: nil,
        custom: %{}
      },
      extra
    )
  end

  defp pipeline_deps(workspace, feeds, extra \\ %{}) do
    test_pid = self()

    Map.merge(
      %{
        env: %{},
        workspace: workspace,
        now: @now,
        tmp_dir: workspace,
        fetch: fn url, _options ->
          case Map.fetch!(feeds, url) do
            items when is_list(items) -> {:ok, items}
            other -> other
          end
        end,
        log: fn level, message -> send(test_pid, {:log, level, message}) end
      },
      extra
    )
  end

  defp parse_options(extra) do
    inputs = Map.merge(%{"feed_list" => "https://a.example/feed"}, extra)

    case Options.parse(inputs) do
      {:ok, options} -> options
      {:error, message} -> flunk("invalid options: " <> message)
    end
  end

  defp logs do
    Enum.flat_map(messages(), fn
      {:log, level, message} -> [{level, message}]
      _other -> []
    end)
  end

  defp info_logged?(logs, text),
    do:
      Enum.any?(logs, fn
        {:info, m} -> m =~ text
        _ -> false
      end)

  defp error_logged?(logs, text),
    do:
      Enum.any?(logs, fn
        {:error, m} -> m =~ text
        _ -> false
      end)

  defp git_workspace(readme \\ @default_readme, initial_env \\ []) do
    dir = tmp_dir("git-ws")
    origin = tmp_dir("git-origin")
    write!(dir, "README.md", readme)
    init_git_repo!(dir)
    commit_all!(dir, "initial", initial_env)
    git!(Path.dirname(origin), ["init", "--bare", "-b", "main", origin])
    git!(dir, ["remote", "add", "origin", origin])
    git!(dir, ["push", "-u", "origin", "main"])
    {dir, origin}
  end

  defp actions_env(dir) do
    %{
      "GITHUB_ACTIONS" => "true",
      "GITHUB_WORKSPACE" => dir,
      "GITHUB_REPOSITORY" => "owner/repo"
    }
  end

  test "fetches feeds in parallel, sorts by date, limits posts, and updates README" do
    dir = tmp_dir("pipeline")
    write!(dir, "README.md", @default_readme)

    feeds = %{
      "https://a.example/feed" => [
        item("A1", "https://a.example/1", "2026-12-10T00:00:00Z"),
        item("A2", "https://a.example/2", "2026-12-12T00:00:00Z")
      ],
      "https://b.example/feed" => [
        item("B1", "https://b.example/1", "2026-12-14T00:00:00Z")
      ]
    }

    options =
      parse_options(%{
        "feed_list" => "https://a.example/feed,https://b.example/feed",
        "max_post_count" => "2"
      })

    result = Pipeline.run(options, pipeline_deps(dir, feeds))
    assert result.exit_code == 0
    assert Enum.map(result.results, & &1["title"]) == ["B1", "A2"]

    assert File.read!(Path.join(dir, "README.md")) ==
             "# Posts\n<!-- BLOG-POST-LIST:START -->\n- [B1](https://b.example/1)\n- [A2](https://a.example/2)\n<!-- BLOG-POST-LIST:END -->\n\nFooter\n"

    logs = logs()
    assert info_logged?(logs, "https://a.example/feed runner succeeded. Post count: 2")
    assert info_logged?(logs, "https://b.example/feed runner succeeded. Post count: 1")
    assert info_logged?(logs, "Writing to ./README.md")
    refute Enum.any?(logs, fn {level, _message} -> level == :error end)
  end

  test "updates every configured README with the same block" do
    dir = tmp_dir("pipeline-multi")
    write!(dir, "README.md", @default_readme)
    write!(dir, "docs/README.md", "Docs\n#{@markers}\n")

    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}
    options = parse_options(%{"readme_path" => "README.md, docs/README.md"})

    result = Pipeline.run(options, pipeline_deps(dir, feeds))
    assert result.exit_code == 0

    block =
      "<!-- BLOG-POST-LIST:START -->\n- [A1](https://a.example/1)\n<!-- BLOG-POST-LIST:END -->"

    assert File.read!(Path.join(dir, "README.md")) == "# Posts\n#{block}\n\nFooter\n"
    assert File.read!(Path.join(dir, "docs/README.md")) == "Docs\n#{block}\n"
  end

  test "maps feed_names by feed index in a custom template" do
    dir = tmp_dir("pipeline-names")
    write!(dir, "README.md", @markers)

    feeds = %{
      "https://a.example/feed" => [item("A1", "https://a.example/1")],
      "https://b.example/feed" => [item("B1", "https://b.example/1")]
    }

    options =
      parse_options(%{
        "feed_list" => "https://a.example/feed,https://b.example/feed",
        "feed_names" => "Blog,Dev",
        "disable_sort" => "true",
        "template" => "$feedName:$title$newline"
      })

    result = Pipeline.run(options, pipeline_deps(dir, feeds))
    assert result.exit_code == 0
    assert Enum.map(result.results, & &1["feedName"]) == ["Blog", "Dev"]

    assert File.read!(Path.join(dir, "README.md")) ==
             "<!-- BLOG-POST-LIST:START -->Blog:A1\nDev:B1\n<!-- BLOG-POST-LIST:END -->"
  end

  test "sorts ascending and descending, keeps undated posts last, and preserves ties" do
    dir = tmp_dir("pipeline-sort")
    write!(dir, "README.md", @markers)

    items = [
      item("D10", "https://e/10", "2026-12-10T00:00:00Z"),
      item("None", "https://e/none"),
      item("D12", "https://e/12", "2026-12-12T00:00:00Z"),
      item("D11", "https://e/11", "2026-12-11T00:00:00Z"),
      item("D12b", "https://e/12b", "2026-12-12T00:00:00Z")
    ]

    feeds = %{"https://a.example/feed" => items}

    titles = fn extra ->
      options = parse_options(extra)
      result = Pipeline.run(options, pipeline_deps(dir, feeds))
      Enum.map(result.results, & &1["title"])
    end

    assert titles.(%{}) == ["D12", "D12b", "D11", "D10", "None"]
    assert titles.(%{"sort_order" => "asc"}) == ["D10", "D11", "D12", "D12b", "None"]
    assert titles.(%{"max_post_count" => "2"}) == ["D12", "D12b"]

    assert titles.(%{"disable_sort" => "true", "reverse_order" => "true"}) ==
             ["D12b", "D11", "D12", "None", "D10"]

    assert titles.(%{"disable_sort" => "true"}) == ["D10", "None", "D12", "D11", "D12b"]
    refute Enum.any?(titles.(%{"disable_sort" => "true"}), &is_nil/1)
  end

  test "omits date from results when disable_sort is true" do
    dir = tmp_dir("pipeline-nodate")
    write!(dir, "README.md", @markers)
    feeds = %{"https://a.example/feed" => [item("A", "https://e/a", "2026-12-10T00:00:00Z")]}

    options = parse_options(%{"disable_sort" => "true"})
    result = Pipeline.run(options, pipeline_deps(dir, feeds))
    refute Map.has_key?(hd(result.results), "date")
  end

  test "writes the successful feed and exits 1 when another feed fails" do
    dir = tmp_dir("pipeline-fail")
    write!(dir, "README.md", @default_readme)

    feeds = %{
      "https://a.example/feed" => [item("A1", "https://a.example/1")],
      "https://b.example/feed" => {:error, "Status code 404"}
    }

    options = parse_options(%{"feed_list" => "https://a.example/feed,https://b.example/feed"})
    result = Pipeline.run(options, pipeline_deps(dir, feeds))

    assert result.exit_code == 1
    assert File.read!(Path.join(dir, "README.md")) =~ "- [A1](https://a.example/1)"

    logs = logs()
    assert error_logged?(logs, "https://b.example/feed runner failed")
    assert error_logged?(logs, "returned 404")
  end

  test "adds the Cloudflare hint for HTTP 503" do
    dir = tmp_dir("pipeline-503")
    write!(dir, "README.md", @default_readme)

    feeds = %{"https://a.example/feed" => {:error, "Status code 503"}}
    result = Pipeline.run(parse_options(%{}), pipeline_deps(dir, feeds))

    assert result.exit_code == 1
    logs = logs()
    assert error_logged?(logs, "returned 503")
    assert error_logged?(logs, "Cloudflare or Akamai")
    assert error_logged?(logs, "rss-parser")
  end

  test "zero posts leaves README untouched and exits 0 without failed feeds" do
    dir = tmp_dir("pipeline-empty")
    write!(dir, "README.md", @default_readme)
    feeds = %{"https://a.example/feed" => []}

    result = Pipeline.run(parse_options(%{}), pipeline_deps(dir, feeds))
    assert result.exit_code == 0
    assert result.results == []
    assert File.read!(Path.join(dir, "README.md")) == @default_readme
    assert info_logged?(logs(), "0 blog posts fetched")
  end

  test "zero posts with a failed feed exits 1" do
    dir = tmp_dir("pipeline-empty-fail")
    write!(dir, "README.md", @default_readme)
    feeds = %{"https://a.example/feed" => {:error, "Status code 500"}}

    result = Pipeline.run(parse_options(%{}), pipeline_deps(dir, feeds))
    assert result.exit_code == 1
    assert File.read!(Path.join(dir, "README.md")) == @default_readme
    assert info_logged?(logs(), "0 blog posts fetched")
  end

  test "missing README markers fail with a clear error and do not write" do
    dir = tmp_dir("pipeline-markers")
    write!(dir, "README.md", "# No markers here\n")

    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}
    result = Pipeline.run(parse_options(%{}), pipeline_deps(dir, feeds))

    assert result.exit_code == 1
    assert File.read!(Path.join(dir, "README.md")) == "# No markers here\n"
    assert error_logged?(logs(), "Cannot find the comment tag")
  end

  test "missing README file fails with a clear error" do
    dir = tmp_dir("pipeline-missing-file")
    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}

    result =
      Pipeline.run(parse_options(%{"readme_path" => "missing.md"}), pipeline_deps(dir, feeds))

    assert result.exit_code == 1
    assert error_logged?(logs(), "Cannot read missing.md")
  end

  test "output_only writes GITHUB_OUTPUT and the JSON file without touching README or git" do
    dir = tmp_dir("pipeline-output")
    write!(dir, "README.md", @default_readme)
    output_path = Path.join(dir, "github_output")
    File.write!(output_path, "")

    feeds = %{
      "https://a.example/feed" => [item("A1", "https://a.example/1", "2026-12-10T00:00:00Z")]
    }

    options = parse_options(%{"output_only" => "true"})
    deps = pipeline_deps(dir, feeds, %{env: %{"GITHUB_OUTPUT" => output_path}})

    result = Pipeline.run(options, deps)
    assert result.exit_code == 0
    assert File.read!(Path.join(dir, "README.md")) == @default_readme

    [line] = output_path |> File.read!() |> String.split("\n", trim: true)
    assert "results=" <> json = line
    assert JSON.decode!(json) == result.results

    file_json = File.read!(Path.join(dir, "blog_post_workflow_output.json"))
    assert JSON.decode!(file_json) == result.results

    logs = logs()
    assert info_logged?(logs, "outputOnly mode")
    refute info_logged?(logs, "Writing to")
  end

  test "output_only writes results and exits 1 when a feed failed" do
    dir = tmp_dir("pipeline-output-fail")
    output_path = Path.join(dir, "github_output")
    File.write!(output_path, "")

    feeds = %{"https://a.example/feed" => {:error, "Status code 500"}}
    options = parse_options(%{"output_only" => "true"})
    deps = pipeline_deps(dir, feeds, %{env: %{"GITHUB_OUTPUT" => output_path}})

    result = Pipeline.run(options, deps)
    assert result.exit_code == 1
    assert result.results == []
    assert info_logged?(logs(), "0 blog posts fetched")
    assert File.read!(output_path) == ""
  end

  test "removes duplicates across feeds when enabled" do
    dir = tmp_dir("pipeline-dedupe")
    write!(dir, "README.md", @markers)

    feeds = %{
      "https://a.example/feed" => [
        item("Same", "https://a.example/same", nil, %{description: "first"}),
        item("Unique A", "https://a.example/unique")
      ],
      "https://b.example/feed" => [
        item("Same", "https://b.example/same", nil, %{description: "different"}),
        item("Different title", "https://b.example/desc", nil, %{description: "first"}),
        item("Unique B", "https://b.example/unique")
      ]
    }

    options =
      parse_options(%{
        "feed_list" => "https://a.example/feed,https://b.example/feed",
        "disable_sort" => "true",
        "remove_duplicates" => "true"
      })

    result = Pipeline.run(options, pipeline_deps(dir, feeds))
    assert Enum.map(result.results, & &1["title"]) == ["Same", "Unique A", "Unique B"]

    keep_options = %{options | remove_duplicates: false}
    result = Pipeline.run(keep_options, pipeline_deps(dir, feeds))
    assert length(result.results) == 5
  end

  test "HTML-encodes titles and descriptions unless disabled" do
    dir = tmp_dir("pipeline-html")
    write!(dir, "README.md", @markers)

    feeds = %{
      "https://a.example/feed" => [
        item("A & B <x>", "https://a.example/1", nil, %{description: "<p>d</p>"})
      ]
    }

    options = parse_options(%{"template" => "$title|$description"})
    result = Pipeline.run(options, pipeline_deps(dir, feeds))
    assert result.exit_code == 0
    assert result.results |> hd() |> Map.fetch!("title") == "A &amp; B &lt;x&gt;"
    assert File.read!(Path.join(dir, "README.md")) =~ "A &amp; B &lt;x&gt;|&lt;p&gt;d&lt;/p&gt;"

    raw_options = %{options | disable_html_encoding: true}
    result = Pipeline.run(raw_options, pipeline_deps(dir, feeds))
    assert result.exit_code == 0
    assert result.results |> hd() |> Map.fetch!("title") == "A & B <x>"
  end

  test "local runs write README but skip git" do
    dir = tmp_dir("pipeline-local")
    write!(dir, "README.md", @default_readme)
    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}

    result = Pipeline.run(parse_options(%{}), pipeline_deps(dir, feeds))
    assert result.exit_code == 0
    assert File.read!(Path.join(dir, "README.md")) =~ "- [A1](https://a.example/1)"
    assert info_logged?(logs(), "Git is disabled; skipping commit")

    # No repository was created.
    refute File.exists?(Path.join(dir, ".git"))
  end

  test "commits and pushes README changes in Actions" do
    {dir, origin} = git_workspace()
    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}

    deps = pipeline_deps(dir, feeds, %{env: actions_env(dir)})
    result = Pipeline.run(parse_options(%{}), deps)

    assert result.exit_code == 0

    expected_readme =
      "# Posts\n<!-- BLOG-POST-LIST:START -->\n- [A1](https://a.example/1)\n<!-- BLOG-POST-LIST:END -->\n\nFooter\n"

    assert File.read!(Path.join(dir, "README.md")) == expected_readme
    assert git!(origin, ["show", "main:README.md"]) == expected_readme

    assert String.trim(git!(origin, ["log", "-1", "--format=%s"])) ==
             "Updated with the latest blog posts"

    assert String.trim(git!(origin, ["log", "-1", "--format=%an <%ae>"])) ==
             "blog-post-bot <blog-post-bot@example.com>"

    assert String.trim(git!(origin, ["rev-list", "--count", "main"])) == "2"
    assert info_logged?(logs(), "Readme updated successfully")
  end

  test "skip_commit writes README without committing when keepalive is disabled" do
    {dir, origin} = git_workspace()
    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}
    options = parse_options(%{"skip_commit" => "true", "enable_keepalive" => "false"})
    deps = pipeline_deps(dir, feeds, %{env: actions_env(dir)})

    result = Pipeline.run(options, deps)
    assert result.exit_code == 0
    assert File.read!(Path.join(dir, "README.md")) =~ "- [A1](https://a.example/1)"
    assert String.trim(git!(origin, ["rev-list", "--count", "main"])) == "1"
    assert info_logged?(logs(), "No change detected, skipping")
  end

  test "keepalive creates and pushes an empty commit when the last commit is older than 50 days" do
    rendered =
      "# Posts\n<!-- BLOG-POST-LIST:START -->\n- [A1](https://a.example/1)\n<!-- BLOG-POST-LIST:END -->\n\nFooter\n"

    old_date = [
      {"GIT_AUTHOR_DATE", "2020-01-01T00:00:00Z"},
      {"GIT_COMMITTER_DATE", "2020-01-01T00:00:00Z"}
    ]

    {dir, origin} = git_workspace(rendered, old_date)
    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}

    deps = pipeline_deps(dir, feeds, %{env: actions_env(dir), now: DateTime.utc_now()})
    result = Pipeline.run(parse_options(%{}), deps)

    assert result.exit_code == 0
    assert String.trim(git!(origin, ["rev-list", "--count", "main"])) == "2"

    assert String.trim(git!(origin, ["log", "-1", "--format=%s"])) ==
             "dummy commit to keep the repository active, see https://git.io/Jtm4V"

    assert info_logged?(logs(), "Created a keepalive commit")
  end

  test "keepalive does nothing when the last commit is within 50 days" do
    rendered =
      "# Posts\n<!-- BLOG-POST-LIST:START -->\n- [A1](https://a.example/1)\n<!-- BLOG-POST-LIST:END -->\n\nFooter\n"

    old_date = [
      {"GIT_AUTHOR_DATE", "2020-01-01T00:00:00Z"},
      {"GIT_COMMITTER_DATE", "2020-01-01T00:00:00Z"}
    ]

    {dir, origin} = git_workspace(rendered, old_date)
    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}

    deps = pipeline_deps(dir, feeds, %{env: actions_env(dir), now: ~U[2020-01-10 00:00:00Z]})
    result = Pipeline.run(parse_options(%{}), deps)

    assert result.exit_code == 0
    assert String.trim(git!(origin, ["rev-list", "--count", "main"])) == "1"
    assert info_logged?(logs(), "No change detected, skipping")
  end

  test "skip_commit still allows a keepalive commit" do
    old_date = [
      {"GIT_AUTHOR_DATE", "2020-01-01T00:00:00Z"},
      {"GIT_COMMITTER_DATE", "2020-01-01T00:00:00Z"}
    ]

    {dir, origin} = git_workspace(@default_readme, old_date)
    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}
    options = parse_options(%{"skip_commit" => "true"})
    deps = pipeline_deps(dir, feeds, %{env: actions_env(dir), now: DateTime.utc_now()})

    result = Pipeline.run(options, deps)
    assert result.exit_code == 0
    assert File.read!(Path.join(dir, "README.md")) =~ "- [A1](https://a.example/1)"
    refute String.contains?(git!(origin, ["show", "main:README.md"]), "A1")
    assert String.trim(git!(origin, ["log", "-1", "--format=%s"])) =~ "dummy commit"
    assert git!(dir, ["status", "--porcelain"]) =~ "README.md"
  end

  test "a rejected push exits 1 with the permission hint" do
    {dir, origin} = git_workspace()
    hook = Path.join(origin, "hooks/pre-receive")
    File.write!(hook, "#!/bin/sh\necho 'permission denied' >&2\nexit 1\n")
    File.chmod!(hook, 0o755)

    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}
    deps = pipeline_deps(dir, feeds, %{env: actions_env(dir)})

    result = Pipeline.run(parse_options(%{}), deps)
    assert result.exit_code == 1
    logs = logs()
    assert error_logged?(logs, "permission denied")
    assert error_logged?(logs, "contents: write")
    assert File.read!(Path.join(dir, "README.md")) =~ "- [A1](https://a.example/1)"
    refute String.contains?(git!(origin, ["show", "main:README.md"]), "A1")
  end

  test "respects tag_post_pre_newline" do
    dir = tmp_dir("pipeline-pre")
    write!(dir, "README.md", @markers)
    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}

    options = parse_options(%{"tag_post_pre_newline" => "true"})
    Pipeline.run(options, pipeline_deps(dir, feeds))

    assert File.read!(Path.join(dir, "README.md")) ==
             "<!-- BLOG-POST-LIST:START -->\n\n- [A1](https://a.example/1)\n\n<!-- BLOG-POST-LIST:END -->"
  end

  test "filters comments, dates, and invalid items in the pipeline" do
    dir = tmp_dir("pipeline-filters")
    write!(dir, "README.md", @markers)

    feeds = %{
      "https://a.example/feed" => [
        item("Comment by alice", "https://stackoverflow.com/q/1", "2026-12-14T00:00:00Z", %{
          author: "alice"
        }),
        item("Old post", "https://a.example/old", "2026-11-01T00:00:00Z"),
        item("No link", nil, "2026-12-14T00:00:00Z"),
        item("Very long title here", "https://a.example/keep", "2026-12-14T00:00:00Z")
      ]
    }

    options =
      parse_options(%{
        "filter_dates" => "daysAgo/10/",
        "title_max_length" => "8"
      })

    result = Pipeline.run(options, pipeline_deps(dir, feeds))
    assert result.exit_code == 0
    assert Enum.map(result.results, & &1["title"]) == ["Very lon..."]
    logs = logs()

    assert Enum.any?(logs, fn {level, message} ->
             level == :warning and message =~ "Missing link"
           end)
  end

  test "contains fetch exits, throws, and exceptions as feed errors" do
    dir = tmp_dir("pipeline-exit")
    write!(dir, "README.md", @default_readme)

    fetch = fn
      "https://a.example/feed", _config -> {:ok, [item("A1", "https://a.example/1")]}
      "https://b.example/feed", _config -> exit(:boom)
      "https://c.example/feed", _config -> throw(:nope)
      "https://d.example/feed", _config -> raise "boom"
    end

    options =
      parse_options(%{
        "feed_list" =>
          "https://a.example/feed,https://b.example/feed,https://c.example/feed,https://d.example/feed"
      })

    result = Pipeline.run(options, pipeline_deps(dir, %{}, %{fetch: fetch}))
    assert result.exit_code == 1
    assert Enum.map(result.results, & &1["title"]) == ["A1"]

    logs = logs()
    assert error_logged?(logs, "https://b.example/feed runner failed")
    assert error_logged?(logs, "Fetch task exited")
    assert error_logged?(logs, "https://c.example/feed runner failed")
    assert error_logged?(logs, "Fetch task exited")
    assert error_logged?(logs, "https://d.example/feed runner failed")
    assert error_logged?(logs, "RuntimeError")
  end

  test "kills a fetch that exceeds the fetch timeout and reports it" do
    dir = tmp_dir("pipeline-timeout")
    write!(dir, "README.md", @default_readme)

    fetch = fn _url, _options ->
      Process.sleep(500)
      {:ok, [item("A1", "https://a.example/1")]}
    end

    deps = pipeline_deps(dir, %{}, %{fetch: fetch, fetch_timeout_ms: 50})
    result = Pipeline.run(parse_options(%{}), deps)

    assert result.exit_code == 1
    assert result.results == []
    assert error_logged?(logs(), "Request timed out")
  end

  test "rejects README paths that escape the workspace" do
    dir = tmp_dir("pipeline-escape")
    suffix = System.unique_integer([:positive, :monotonic])
    outside = Path.join(System.tmp_dir!(), "bpw-escape-#{suffix}.md")
    ExUnit.Callbacks.on_exit(fn -> File.rm(outside) end)

    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}

    for configured <- [outside, "../bpw-escape-#{suffix}.md"] do
      options = parse_options(%{"readme_path" => configured})
      result = Pipeline.run(options, pipeline_deps(dir, feeds))
      assert result.exit_code == 1
      assert error_logged?(logs(), "readme_path must stay inside the workspace")
      refute File.exists?(outside)
    end
  end

  test "rejects a README symlink pointing outside the workspace" do
    dir = tmp_dir("pipeline-symlink")
    outside_dir = tmp_dir("pipeline-outside")
    outside = write!(outside_dir, "README.md", @default_readme)
    File.ln_s!(outside, Path.join(dir, "README.md"))

    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}
    result = Pipeline.run(parse_options(%{}), pipeline_deps(dir, feeds))

    assert result.exit_code == 1
    assert File.read!(outside) == @default_readme
    assert error_logged?(logs(), "readme_path must stay inside the workspace")
  end

  test "follows a README symlink that stays inside the workspace" do
    dir = tmp_dir("pipeline-symlink-inside")
    write!(dir, "README.md", @default_readme)
    File.ln_s!("README.md", Path.join(dir, "LINK.md"))

    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}
    options = parse_options(%{"readme_path" => "LINK.md"})
    result = Pipeline.run(options, pipeline_deps(dir, feeds))

    assert result.exit_code == 0
    assert File.read!(Path.join(dir, "README.md")) =~ "- [A1](https://a.example/1)"
  end

  test "validates every README before writing any of them" do
    dir = tmp_dir("pipeline-plan")
    write!(dir, "README.md", @default_readme)
    write!(dir, "docs/BAD.md", "# No markers here\n")

    feeds = %{"https://a.example/feed" => [item("A1", "https://a.example/1")]}
    options = parse_options(%{"readme_path" => "README.md,docs/BAD.md"})
    result = Pipeline.run(options, pipeline_deps(dir, feeds))

    assert result.exit_code == 1
    assert File.read!(Path.join(dir, "README.md")) == @default_readme
    assert File.read!(Path.join(dir, "docs/BAD.md")) == "# No markers here\n"
    assert error_logged?(logs(), "docs/BAD.md")
  end
end
