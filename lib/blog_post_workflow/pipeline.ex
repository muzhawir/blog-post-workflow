defmodule BlogPostWorkflow.Pipeline do
  @moduledoc """
  Runs the blog post workflow: fetches feeds, filters and renders posts,
  updates README files, and commits or keeps the repository alive.
  """

  alias BlogPostWorkflow.Action
  alias BlogPostWorkflow.Feed
  alias BlogPostWorkflow.Filter
  alias BlogPostWorkflow.Git
  alias BlogPostWorkflow.Options
  alias BlogPostWorkflow.Post
  alias BlogPostWorkflow.Readme
  alias BlogPostWorkflow.Template

  @type result :: %{exit_code: 0 | 1, results: [map()]}

  @doc """
  Runs the pipeline with parsed `options`.

  `deps` can override `:env`, `:now`, `:fetch`, `:sleep`, `:req_options`,
  `:log`, `:commit`, `:workspace`, and `:tmp_dir` for tests or local runs.
  """
  @spec run(Options.t(), map()) :: result()
  def run(%Options{} = options, deps \\ %{}) when is_map(deps) do
    ctx = context(deps)
    {fetched, feed_failed?} = fetch_all(options, ctx.fetch)
    posts = collect_posts(fetched, options, ctx.now, ctx.log)

    posts =
      posts
      |> maybe_dedupe(options)
      |> Enum.map(&Post.encode_html(&1, options))
      |> select(options)

    if posts == [] do
      ctx.log.(:info, "0 blog posts fetched")
      %{exit_code: exit_code(feed_failed?), results: []}
    else
      finish(options, posts, ctx, feed_failed?)
    end
  end

  defp context(deps) do
    env = Map.get(deps, :env, System.get_env())

    %{
      env: env,
      now: Map.get(deps, :now, DateTime.utc_now()),
      log: default_log(deps, env),
      workspace: workspace(deps, env),
      actions?: env["GITHUB_ACTIONS"] == "true",
      repo: Map.get(env, "GITHUB_REPOSITORY", ""),
      git?: git_enabled?(deps, env),
      tmp_dir: Map.get(deps, :tmp_dir) || System.tmp_dir!(),
      fetch: Map.get(deps, :fetch) || default_fetch(deps)
    }
  end

  defp default_log(deps, env), do: Map.get(deps, :log) || Action.logger(env)

  defp workspace(deps, env) do
    Map.get(deps, :workspace) || Map.get(env, "GITHUB_WORKSPACE") || File.cwd!()
  end

  defp git_enabled?(deps, env) do
    env["GITHUB_ACTIONS"] == "true" or Map.get(deps, :commit, false) == true
  end

  defp finish(options, posts, ctx, feed_failed?) do
    render_ctx = %{now: ctx.now, repo: ctx.repo, actions: ctx.actions?}
    block = Template.render(posts, options, render_ctx)
    results = Enum.map(posts, &Post.to_output(&1, options))

    if options.output_only do
      finish_output_only(results, ctx.env, ctx.tmp_dir, ctx.log, feed_failed?)
    else
      finish_readme(options, results, block, %{
        workspace: ctx.workspace,
        log: ctx.log,
        git?: ctx.git?,
        now: ctx.now,
        failure?: feed_failed?
      })
    end
  end

  defp default_fetch(deps) do
    req_options = Map.get(deps, :req_options, [])
    sleep = Map.get(deps, :sleep, &Process.sleep/1)

    fn url, options ->
      Feed.fetch(url, options, req_options: req_options, sleep: sleep)
    end
  end

  defp fetch_all(options, fetch) do
    indexed = Enum.with_index(options.feed_list)
    max_concurrency = max(length(indexed), 1)

    fetched =
      indexed
      |> Task.async_stream(
        fn {url, index} ->
          result =
            try do
              fetch.(url, options)
            rescue
              exception -> {:error, "Unexpected error: " <> Exception.message(exception)}
            end

          {url, index, result}
        end,
        max_concurrency: max_concurrency,
        ordered: true,
        timeout: :infinity
      )
      |> Enum.map(fn {:ok, value} -> value end)

    failed? = Enum.any?(fetched, fn {_url, _index, result} -> match?({:error, _}, result) end)
    {fetched, failed?}
  end

  defp collect_posts(fetched, options, now, log) do
    Enum.flat_map(fetched, fn {url, index, result} ->
      process_feed_result(url, index, result, options, now, log)
    end)
  end

  defp process_feed_result(url, index, {:ok, raw_items}, options, now, log) do
    feed_name = Enum.at(options.feed_names, index)
    {posts, warnings} = process_items(raw_items, feed_name, options, now)
    Enum.each(warnings, fn warning -> log.(:warning, warning) end)
    log.(:info, "#{url} runner succeeded. Post count: #{length(posts)}")
    posts
  end

  defp process_feed_result(url, _index, {:error, reason}, options, _now, log) do
    log_feed_error(log, url, reason, options)
    []
  end

  defp process_items(raw_items, feed_name, options, now) do
    {posts, warnings} =
      Enum.reduce(raw_items, {[], []}, fn raw, accumulator ->
        process_item(raw, feed_name, options, now, accumulator)
      end)

    {Enum.reverse(posts), warnings}
  end

  defp process_item(raw, feed_name, options, now, {posts, warnings}) do
    case Post.transform(raw, feed_name, options, now) do
      {:ok, post, new_warnings} -> {[post | posts], warnings ++ new_warnings}
      :filtered -> {posts, warnings}
      {:skip, warning} -> {posts, warnings ++ [warning]}
    end
  end

  defp log_feed_error(log, url, reason, options) do
    log.(:error, "#{url} runner failed, please verify the configuration. Error: #{reason}")

    case Regex.run(~r/^Status code (\d+)$/, reason) do
      [_, code] ->
        log.(
          :error,
          "Looks like your website returned #{code}, there is nothing blog post workflow can do " <>
            "to fix it. Please check your website's RSS feed generation source code. Also double " <>
            "check the URL. If you are using a third party blogging platform, please reach out " <>
            "to the platform's support team and ask them why this is failing."
        )

        if code == "503" do
          log.(
            :error,
            "If you are using Cloudflare or Akamai, make sure that you have the user agent " <>
              "#{options.user_agent} or GitHub Actions IP ranges whitelisted in your firewall."
          )
        end

      _ ->
        :ok
    end
  end

  defp maybe_dedupe(posts, %Options{remove_duplicates: true}), do: Filter.remove_duplicates(posts)
  defp maybe_dedupe(posts, %Options{}), do: posts

  defp select(posts, %Options{disable_sort: false} = options) do
    posts
    |> Enum.with_index()
    |> Enum.sort(fn {post_a, index_a}, {post_b, index_b} ->
      before?(post_a, index_a, post_b, index_b, options.sort_order)
    end)
    |> Enum.map(fn {post, _index} -> post end)
    |> Enum.take(options.max_post_count)
  end

  defp select(posts, %Options{} = options) do
    posts = if options.reverse_order, do: Enum.reverse(posts), else: posts
    Enum.take(posts, options.max_post_count)
  end

  defp before?(%Post{date: nil}, index_a, %Post{date: nil}, index_b, _order),
    do: index_a <= index_b

  defp before?(%Post{date: nil}, _index_a, _post_b, _index_b, _order), do: false
  defp before?(_post_a, _index_a, %Post{date: nil}, _index_b, _order), do: true

  defp before?(%Post{date: date_a}, index_a, %Post{date: date_b}, index_b, order) do
    case DateTime.compare(date_a, date_b) do
      :eq -> index_a <= index_b
      :lt -> order == :asc
      :gt -> order == :desc
    end
  end

  defp finish_output_only(results, env, tmp_dir, log, feed_failed?) do
    log.(:info, "outputOnly mode: set `results` variable. Readme not committed.")
    json = Jason.encode!(results)
    output_result = Action.write_output(env, "results", json)
    file_path = Path.join(tmp_dir, "blog_post_workflow_output.json")
    file_result = write_file(file_path, json)

    case {output_result, file_result} do
      {:ok, :ok} ->
        %{exit_code: exit_code(feed_failed?), results: results}

      {{:error, message}, _} ->
        log.(:error, message)
        %{exit_code: 1, results: results}

      {_, {:error, message}} ->
        log.(:error, message)
        %{exit_code: 1, results: results}
    end
  end

  defp finish_readme(options, results, block, ctx) do
    %{workspace: workspace, log: log, git?: git?, now: now, failure?: failure?} = ctx

    with :ok <- maybe_pull(git?, workspace),
         {:ok, changed} <- update_readmes(options, block, workspace, log),
         :ok <- after_readme(options, changed, git?, workspace, now, log) do
      %{exit_code: exit_code(failure?), results: results}
    else
      {:error, message} ->
        log.(:error, message)
        %{exit_code: 1, results: results}
    end
  end

  defp maybe_pull(false, _workspace), do: :ok
  defp maybe_pull(true, workspace), do: Git.pull(workspace)

  defp update_readmes(options, block, workspace, log) do
    result =
      Enum.reduce_while(options.readme_path, {:ok, []}, fn configured_path, {:ok, changed} ->
        update_readme_step(configured_path, block, workspace, options, log, changed)
      end)

    case result do
      {:ok, changed} -> {:ok, Enum.reverse(changed)}
      {:error, _message} = error -> error
    end
  end

  defp update_readme_step(configured_path, block, workspace, options, log, changed) do
    case update_readme(configured_path, block, workspace, options, log) do
      {:written, relative_path} ->
        {:cont, {:ok, [relative_path | changed]}}

      :unchanged ->
        {:cont, {:ok, changed}}

      {:error, message} ->
        {:halt, {:error, message}}
    end
  end

  defp update_readme(configured_path, block, workspace, options, log) do
    full_path = Path.expand(configured_path, workspace)

    with {:ok, content} <- read_file(configured_path, full_path),
         {:ok, updated} <- replace_readme(configured_path, content, block, options) do
      write_if_changed(updated, content, configured_path, full_path, workspace, log)
    end
  end

  defp write_if_changed(updated, updated, _configured_path, _full_path, _workspace, _log) do
    :unchanged
  end

  defp write_if_changed(updated, _content, configured_path, full_path, workspace, log) do
    case File.write(full_path, updated) do
      :ok ->
        log.(:info, "Writing to #{configured_path}")
        {:written, Path.relative_to(full_path, workspace)}

      {:error, reason} ->
        {:error, "Cannot write #{configured_path}: #{:file.format_error(reason)}"}
    end
  end

  defp read_file(configured_path, full_path) do
    case File.read(full_path) do
      {:ok, content} ->
        {:ok, content}

      {:error, reason} ->
        {:error, "Cannot read #{configured_path}: #{:file.format_error(reason)}"}
    end
  end

  defp replace_readme(configured_path, content, block, options) do
    case Readme.replace(
           content,
           block,
           options.comment_tag_name,
           options.tag_post_pre_newline
         ) do
      {:ok, updated} -> {:ok, updated}
      {:error, message} -> {:error, "#{configured_path}: #{message}"}
    end
  end

  defp after_readme(options, changed, true, workspace, now, log) do
    if changed != [] and not options.skip_commit do
      with :ok <- Git.commit(workspace, changed, options),
           :ok <- Git.push(workspace, options.gh_token) do
        log.(:info, "Readme updated successfully in the upstream repository")
        :ok
      end
    else
      keepalive_or_skip(options, workspace, now, log)
    end
  end

  defp after_readme(_options, _changed, false, _workspace, _now, log) do
    log.(:info, "Git is disabled; skipping commit")
    :ok
  end

  defp keepalive_or_skip(%Options{enable_keepalive: false}, _workspace, _now, log) do
    log.(:info, "No change detected, skipping")
    :ok
  end

  defp keepalive_or_skip(options, workspace, now, log) do
    {:ok, unix} = Git.last_commit_time(workspace)

    if Git.keepalive_due?(unix, DateTime.to_unix(now)) do
      with :ok <- Git.keepalive_commit(workspace, options),
           :ok <- Git.push(workspace, options.gh_token) do
        log.(:info, "Created a keepalive commit")
        :ok
      end
    else
      log.(:info, "No change detected, skipping")
      :ok
    end
  end

  defp write_file(path, content) do
    case File.write(path, content) do
      :ok -> :ok
      {:error, reason} -> {:error, "Cannot write #{path}: #{:file.format_error(reason)}"}
    end
  end

  defp exit_code(true), do: 1
  defp exit_code(false), do: 0
end
