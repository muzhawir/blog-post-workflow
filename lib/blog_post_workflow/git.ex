defmodule BlogPostWorkflow.Git do
  @moduledoc """
  Runs git pull, commit, push, and keepalive through the `git` executable.
  """

  alias BlogPostWorkflow.Options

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
  @spec commit(String.t(), [String.t()], Options.t()) :: :ok | {:error, String.t()}
  def commit(workspace, paths, %Options{} = options)
      when is_binary(workspace) and is_list(paths) do
    identity = [
      "-c",
      "user.name=" <> options.committer_username,
      "-c",
      "user.email=" <> options.committer_email
    ]

    with :ok <- run_ok(["add", "--" | paths], workspace),
         {:ok, _output} <-
           run(identity ++ ["commit", "-m", options.commit_message, "--" | paths], workspace) do
      :ok
    end
  end

  @doc """
  Pushes the current branch. The token is sent as an HTTP header through
  environment variables, never written to `.git/config` or the log.
  """
  @spec push(String.t(), String.t() | nil) :: :ok | {:error, String.t()}
  def push(workspace, token) when is_binary(workspace) do
    env = auth_env(token)

    case run(["push"], workspace, env) do
      {:ok, _output} -> :ok
      {:error, message} -> {:error, push_error_message(message)}
    end
  end

  @doc """
  Returns the timestamp of the last commit in seconds, or `nil` when there is
  no commit yet.
  """
  @spec last_commit_time(String.t()) :: {:ok, non_neg_integer() | nil}
  def last_commit_time(workspace) when is_binary(workspace) do
    case run(["log", "-1", "--format=%ct"], workspace) do
      {:ok, output} ->
        case Integer.parse(String.trim(output)) do
          {unix, _rest} when unix >= 0 -> {:ok, unix}
          _ -> {:ok, nil}
        end

      {:error, _message} ->
        {:ok, nil}
    end
  end

  @doc """
  Creates an empty keepalive commit with the dummy commit message.
  """
  @spec keepalive_commit(String.t(), Options.t()) :: :ok | {:error, String.t()}
  def keepalive_commit(workspace, %Options{} = options) when is_binary(workspace) do
    identity = [
      "-c",
      "user.name=" <> options.committer_username,
      "-c",
      "user.email=" <> options.committer_email
    ]

    with {:ok, _output} <-
           run(
             identity ++ ["commit", "--allow-empty", "-m", options.dummy_commit_message],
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
