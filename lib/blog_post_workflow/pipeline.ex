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
  @max_fetch_concurrency 8
  @max_symlink_hops 40

  @doc """
  Runs the pipeline with parsed `options`.

  `deps` can override `:env`, `:now`, `:fetch`, `:fetch_timeout_ms`, `:sleep`,
  `:req_options`, `:log`, `:commit`, `:workspace`, and `:tmp_dir` for tests or
  local runs.
  """
  @spec run(Options.t(), map()) :: result()
  def run(%Options{} = options, deps \\ %{}) when is_map(deps) do
    ctx = context(deps)
    feed_config = Feed.config(options)
    timeout = Map.get(deps, :fetch_timeout_ms, Feed.timeout_ms(feed_config))
    {fetched, feed_failed?} = fetch_all(options.feed_list, feed_config, ctx.fetch, timeout)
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
      now: Map.get_lazy(deps, :now, &DateTime.utc_now/0),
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

    fn url, config ->
      Feed.fetch(url, config, req_options: req_options, sleep: sleep)
    end
  end

  defp fetch_all(urls, feed_config, fetch, timeout) do
    indexed = Enum.with_index(urls)
    max_concurrency = indexed |> length() |> max(1) |> min(@max_fetch_concurrency)
    {:ok, supervisor} = Task.Supervisor.start_link()

    try do
      fetched =
        supervisor
        |> Task.Supervisor.async_stream_nolink(
          indexed,
          fn {url, index} -> {url, index, fetch.(url, feed_config)} end,
          max_concurrency: max_concurrency,
          ordered: true,
          timeout: timeout,
          on_timeout: :kill_task,
          zip_input_on_exit: true
        )
        |> Enum.map(fn
          {:ok, value} ->
            value

          {:exit, {{url, index}, :timeout}} ->
            {url, index, {:error, "Request timed out"}}

          {:exit, {{url, index}, reason}} ->
            {url, index, {:error, "Fetch task exited: #{inspect(reason)}"}}
        end)

      failed? = Enum.any?(fetched, fn {_url, _index, result} -> match?({:error, _}, result) end)
      {fetched, failed?}
    after
      Supervisor.stop(supervisor)
    end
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

    {Enum.reverse(posts), Enum.reverse(warnings)}
  end

  defp process_item(raw, feed_name, options, now, {posts, warnings}) do
    case Post.transform(raw, feed_name, options, now) do
      {:ok, post, new_warnings} -> {[post | posts], Enum.reverse(new_warnings, warnings)}
      :filtered -> {posts, warnings}
      {:skip, warning} -> {posts, [warning | warnings]}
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

  defp select(posts, %Options{sort_mode: mode, max_post_count: max_post_count})
       when mode in [:date_asc, :date_desc] do
    order = if mode == :date_asc, do: :asc, else: :desc

    posts
    |> Enum.with_index()
    |> Enum.sort(fn {post_a, index_a}, {post_b, index_b} ->
      before?(post_a, index_a, post_b, index_b, order)
    end)
    |> Enum.map(fn {post, _index} -> post end)
    |> Enum.take(max_post_count)
  end

  defp select(posts, %Options{sort_mode: :input_reversed, max_post_count: max_post_count}) do
    posts |> Enum.reverse() |> Enum.take(max_post_count)
  end

  defp select(posts, %Options{sort_mode: :input, max_post_count: max_post_count}) do
    Enum.take(posts, max_post_count)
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
    json = JSON.encode!(results)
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
    with {:ok, planned} <- plan_readmes(options.readme_path, block, workspace, options) do
      write_readmes(planned, workspace, log)
    end
  end

  defp plan_readmes(paths, block, workspace, options) do
    with {:ok, real_base} <- workspace_real_path(workspace) do
      plan_readmes_in(paths, block, workspace, options, real_base)
    end
  end

  defp workspace_real_path(workspace) do
    case real_path(workspace) do
      {:ok, real_base} -> {:ok, real_base}
      {:error, reason} -> {:error, "Cannot resolve workspace path: #{inspect(reason)}"}
    end
  end

  defp plan_readmes_in(paths, block, workspace, options, real_base) do
    result =
      Enum.reduce_while(paths, {:ok, []}, fn configured_path, {:ok, planned} ->
        case plan_readme(configured_path, block, workspace, options, real_base) do
          {:ok, entry} -> {:cont, {:ok, [entry | planned]}}
          {:error, _message} = error -> {:halt, error}
        end
      end)

    case result do
      {:ok, planned} ->
        {:ok, planned |> Enum.reverse() |> Enum.uniq_by(& &1.full_path)}

      {:error, _message} = error ->
        error
    end
  end

  defp plan_readme(configured_path, block, workspace, options, real_base) do
    with {:ok, _relative} <- safe_readme_path(configured_path, workspace),
         full_path = Path.expand(configured_path, workspace),
         :ok <- ensure_real_path_inside(configured_path, full_path, real_base),
         {:ok, content} <- read_file(configured_path, full_path),
         {:ok, updated} <- replace_readme(configured_path, content, block, options) do
      {:ok,
       %{
         configured_path: configured_path,
         full_path: full_path,
         content: content,
         updated: updated
       }}
    end
  end

  defp ensure_real_path_inside(configured_path, full_path, real_base) do
    case real_path(full_path) do
      {:ok, real_full} ->
        if path_inside?(real_full, real_base) do
          :ok
        else
          {:error, "readme_path must stay inside the workspace: #{inspect(configured_path)}"}
        end

      {:error, :enoent} ->
        :ok

      {:error, reason} ->
        {:error, "Cannot resolve #{configured_path}: #{inspect(reason)}"}
    end
  end

  defp path_inside?(_path, "/"), do: true
  defp path_inside?(path, base) when path == base, do: true
  defp path_inside?(path, base), do: String.starts_with?(path, base <> "/")

  defp safe_readme_path(configured_path, workspace) do
    case Path.safe_relative(configured_path, workspace) do
      {:ok, relative} ->
        {:ok, relative}

      :error ->
        {:error, "readme_path must stay inside the workspace: #{inspect(configured_path)}"}
    end
  end

  # Resolves symlinks component by component without relying on File.realpath/1,
  # which is not available in Elixir 1.20.
  defp real_path(path) when is_binary(path) do
    resolve_path(Path.split(Path.expand(path)), [], @max_symlink_hops)
  end

  defp resolve_path([], acc, _hops), do: {:ok, absolute_path(acc)}
  defp resolve_path(["/" | rest], _acc, hops), do: resolve_path(rest, [], hops)
  defp resolve_path(["." | rest], acc, hops), do: resolve_path(rest, acc, hops)

  defp resolve_path([".." | rest], acc, hops) do
    resolve_path(rest, tl_or_empty(acc), hops)
  end

  defp resolve_path([part | rest], acc, hops) do
    candidate = absolute_path([part | acc])
    resolve_candidate(candidate, part, rest, acc, hops)
  end

  defp resolve_candidate(candidate, part, rest, acc, hops) do
    case File.lstat(candidate) do
      {:ok, %File.Stat{type: :symlink}} -> follow_symlink(candidate, rest, acc, hops)
      {:ok, _stat} -> resolve_path(rest, [part | acc], hops)
      {:error, reason} -> {:error, reason}
    end
  end

  defp follow_symlink(candidate, rest, acc, hops) do
    if hops == 0 do
      {:error, :eloop}
    else
      case File.read_link(candidate) do
        {:ok, target} -> follow_target(target, rest, acc, hops - 1)
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp follow_target(target, rest, acc, hops) do
    target_parts = Path.split(target)

    if Path.type(target) == :absolute do
      resolve_path(target_parts ++ rest, [], hops)
    else
      resolve_path(target_parts ++ rest, acc, hops)
    end
  end

  defp tl_or_empty([]), do: []
  defp tl_or_empty([_ | rest]), do: rest

  defp absolute_path(parts) do
    case Enum.reverse(parts) do
      [] -> "/"
      reversed_parts -> "/" <> Enum.join(reversed_parts, "/")
    end
  end

  defp write_readmes(planned, workspace, log) do
    result =
      Enum.reduce_while(planned, {:ok, []}, fn entry, {:ok, changed} ->
        write_planned(entry, workspace, log, changed)
      end)

    case result do
      {:ok, changed} -> {:ok, Enum.reverse(changed)}
      {:error, _message} = error -> error
    end
  end

  defp write_planned(%{content: updated, updated: updated}, _workspace, _log, changed) do
    {:cont, {:ok, changed}}
  end

  defp write_planned(entry, workspace, log, changed) do
    case write_readme(entry, workspace, log) do
      {:ok, relative_path} -> {:cont, {:ok, [relative_path | changed]}}
      {:error, _message} = error -> {:halt, error}
    end
  end

  defp write_readme(entry, workspace, log) do
    case File.write(entry.full_path, entry.updated) do
      :ok ->
        log.(:info, "Writing to #{entry.configured_path}")
        {:ok, Path.relative_to(entry.full_path, workspace)}

      {:error, reason} ->
        {:error, "Cannot write #{entry.configured_path}: #{:file.format_error(reason)}"}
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

  defp after_readme(
         %Options{git: %Options.Git{commit_mode: mode}} = options,
         changed,
         true,
         workspace,
         now,
         log
       ) do
    if changed != [] and mode in [:commit_with_keepalive, :commit_without_keepalive] do
      with :ok <- Git.commit(workspace, changed, options.git),
           :ok <- Git.push(workspace, options.git.token) do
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

  defp keepalive_or_skip(
         %Options{git: %Options.Git{commit_mode: mode}} = options,
         workspace,
         now,
         log
       ) do
    if mode in [:keepalive_only, :commit_with_keepalive] do
      case Git.last_commit_time(workspace) do
        {:ok, unix} -> maybe_keepalive(options, workspace, unix, now, log)
        {:error, message} -> {:error, message}
      end
    else
      log.(:info, "No change detected, skipping")
      :ok
    end
  end

  defp maybe_keepalive(options, workspace, unix, now, log) do
    if Git.keepalive_due?(unix, DateTime.to_unix(now)) do
      with :ok <- Git.keepalive_commit(workspace, options.git),
           :ok <- Git.push(workspace, options.git.token) do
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
