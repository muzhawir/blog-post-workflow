defmodule BlogPostWorkflow.Git do
  @moduledoc """
  Runs git pull, commit, push, and keepalive through the `git` executable.
  """

  alias BlogPostWorkflow.Options.Git, as: GitConfig

  @keepalive_days 50

  @doc """
  Configures rebase on pull and pulls the latest changes.
  """
  @spec pull(String.t()) :: :ok | {:error, String.t()}
  def pull(workspace) when is_binary(workspace) do
    with :ok <- run_ok(["config", "pull.rebase", "true"], workspace),
         {:ok, _output} <- run(["pull"], workspace) do
      :ok
    end
  end

  @doc """
  Stages and commits the given README paths with the configured committer.
  """
  @spec commit(String.t(), [String.t()], GitConfig.t()) :: :ok | {:error, String.t()}
  def commit(workspace, paths, %GitConfig{} = git) when is_binary(workspace) and is_list(paths) do
    identity = [
      "-c",
      "user.name=" <> git.committer_username,
      "-c",
      "user.email=" <> git.committer_email
    ]

    with :ok <- run_ok(["add", "--" | paths], workspace),
         {:ok, _output} <-
           run(identity ++ ["commit", "-m", git.commit_message, "--" | paths], workspace) do
      :ok
    end
  end

  @doc """
  Pushes the current branch.

  The token is sent as an HTTP header through environment variables, never
  written to `.git/config` or the log. When `actions/checkout` persisted an
  Authorization header with the same token, that header is used as-is; when it
  differs, the local header is removed for the push and restored afterwards.
  Sending two Authorization headers makes GitHub reject the request.
  """
  @spec push(String.t(), String.t() | nil) :: :ok | {:error, String.t()}
  def push(workspace, token) when is_binary(workspace) do
    local_headers = local_auth_headers(workspace)

    result =
      cond do
        token in [nil, ""] -> run_push(workspace, nil)
        local_headers == [] -> run_push(workspace, token)
        auth_matches?(local_headers, token) -> run_push(workspace, nil)
        true -> push_with_override(workspace, token, local_headers)
      end

    case result do
      {:ok, _output} -> :ok
      {:error, message} -> {:error, push_error_message(message)}
    end
  end

  @doc """
  Returns the timestamp of the last commit in seconds, or `nil` when the
  repository has no commit yet.

  Returns `{:error, message}` when the workspace is not a git repository or
  `git log` fails for another reason.
  """
  @spec last_commit_time(String.t()) ::
          {:ok, non_neg_integer() | nil} | {:error, String.t()}
  def last_commit_time(workspace) when is_binary(workspace) do
    case run(["log", "-1", "--format=%ct"], workspace) do
      {:ok, output} ->
        parse_commit_time(output)

      {:error, message} ->
        if git_repo?(workspace) and not head_exists?(workspace) do
          {:ok, nil}
        else
          {:error, message}
        end
    end
  end

  defp parse_commit_time(output) do
    case Integer.parse(String.trim(output)) do
      {unix, ""} when unix >= 0 -> {:ok, unix}
      :error -> unexpected_timestamp(output)
      {_unix, _rest} -> unexpected_timestamp(output)
    end
  end

  defp unexpected_timestamp(output) do
    {:error, "git log returned an unexpected commit timestamp: #{inspect(output)}"}
  end

  defp git_repo?(workspace) do
    case run(["rev-parse", "--git-dir"], workspace) do
      {:ok, _output} -> true
      {:error, _message} -> false
    end
  end

  defp head_exists?(workspace) do
    case run(["rev-parse", "--verify", "--quiet", "HEAD"], workspace) do
      {:ok, _output} -> true
      {:error, _message} -> false
    end
  end

  @doc """
  Creates an empty keepalive commit with the dummy commit message.
  """
  @spec keepalive_commit(String.t(), GitConfig.t()) :: :ok | {:error, String.t()}
  def keepalive_commit(workspace, %GitConfig{} = git) when is_binary(workspace) do
    identity = [
      "-c",
      "user.name=" <> git.committer_username,
      "-c",
      "user.email=" <> git.committer_email
    ]

    with {:ok, _output} <-
           run(
             identity ++ ["commit", "--allow-empty", "-m", git.dummy_commit_message],
             workspace
           ) do
      :ok
    end
  end

  @doc """
  Returns true when a commit at `last_commit_unix` is older than the keepalive
  window (50 days) relative to `now_unix`.
  """
  @spec keepalive_due?(non_neg_integer() | nil, non_neg_integer()) :: boolean()
  def keepalive_due?(nil, _now_unix), do: false

  def keepalive_due?(last_commit_unix, now_unix)
      when is_integer(last_commit_unix) and is_integer(now_unix) do
    now_unix - last_commit_unix > @keepalive_days * 86_400
  end

  @doc """
  Adds the permission hint to a failed push message when it looks like an
  authorization problem.
  """
  @spec push_error_message(String.t()) :: String.t()
  def push_error_message(message) when is_binary(message) do
    if Regex.match?(~r/403|permission|denied/i, message) do
      message <>
        "\n\nPush failed due to insufficient permissions. Please add `contents: write` " <>
        "permission to your workflow file:\n\npermissions:\n  contents: write"
    else
      message
    end
  end

  defp auth_env(token) when is_binary(token) and token != "" do
    header = "Authorization: Basic " <> Base.encode64("x-access-token:" <> token)

    [
      {"GIT_CONFIG_COUNT", "1"},
      {"GIT_CONFIG_KEY_0", "http.extraheader"},
      {"GIT_CONFIG_VALUE_0", header}
    ]
  end

  defp auth_env(_token), do: []

  defp run_push(workspace, token) do
    env = if is_binary(token), do: auth_env(token), else: []
    run(["push"], workspace, env)
  end

  defp local_auth_headers(workspace) do
    args = ["config", "--local", "--get-regexp", "^http\\..*\\.extraheader$"]

    case System.cmd("git", args, cd: workspace, stderr_to_stdout: true) do
      {output, 0} -> parse_local_headers(output)
      _other -> []
    end
  end

  defp parse_local_headers(output) do
    output
    |> String.split("\n", trim: true)
    |> Enum.flat_map(&parse_header_line/1)
  end

  defp parse_header_line(line) do
    case String.split(line, " ", parts: 2) do
      [key, value] -> [{key, value}]
      _ -> []
    end
  end

  defp auth_matches?([{_key, value}], token) when is_binary(value) and is_binary(token) do
    expected = Base.encode64("x-access-token:" <> token)

    case Regex.run(~r/^\s*authorization:\s*basic\s+(\S+)\s*$/i, value) do
      [_, encoded] ->
        byte_size(encoded) == byte_size(expected) and :crypto.hash_equals(encoded, expected)

      _ ->
        false
    end
  end

  defp auth_matches?(_headers, _token), do: false

  defp push_with_override(workspace, token, headers) do
    case unset_local_headers(workspace, headers) do
      :ok ->
        push_result = run_push(workspace, token)
        restore_result = restore_local_headers(workspace, headers)
        combine_results(push_result, restore_result)

      {:error, _message} = error ->
        error
    end
  end

  defp combine_results({:ok, _output}, :ok), do: {:ok, ""}
  defp combine_results({:error, message}, _restore), do: {:error, message}
  defp combine_results({:ok, _output}, {:error, message}), do: {:error, message}

  defp unset_local_headers(workspace, headers) do
    Enum.reduce_while(headers, :ok, fn {key, _value}, :ok ->
      case run_config(["config", "--local", "--unset-all", key], workspace) do
        :ok -> {:cont, :ok}
        {:error, _message} = error -> {:halt, error}
      end
    end)
  end

  defp restore_local_headers(workspace, headers) do
    Enum.reduce_while(headers, :ok, fn {key, value}, :ok ->
      case run_config(["config", "--local", "--add", key, value], workspace) do
        :ok -> {:cont, :ok}
        {:error, _message} = error -> {:halt, error}
      end
    end)
  end

  defp run_config(args, workspace) do
    case System.cmd("git", args, cd: workspace, stderr_to_stdout: true) do
      {_output, 0} -> :ok
      {_output, code} -> {:error, "git config failed (exit #{code})"}
    end
  end

  defp run_ok(args, workspace) do
    case run(args, workspace) do
      {:ok, _output} -> :ok
      {:error, _message} = error -> error
    end
  end

  defp run(args, workspace, env \\ []) do
    case System.cmd("git", args, cd: workspace, env: env, stderr_to_stdout: true) do
      {output, 0} ->
        {:ok, output}

      {output, code} ->
        {:error, "git #{Enum.join(args, " ")} failed (exit #{code}): #{String.trim(output)}"}
    end
  end
end
