ExUnit.start()

defmodule BlogPostWorkflow.TestSupport do
  @moduledoc false

  def tmp_dir(label) do
    path =
      Path.join(
        System.tmp_dir!(),
        "bpw-#{label}-#{System.unique_integer([:positive, :monotonic])}"
      )

    File.mkdir_p!(path)
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf!(path) end)
    path
  end

  def write!(dir, name, content) do
    path = Path.join(dir, name)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, content)
    path
  end

  def options(extra \\ %{}) do
    inputs = Map.merge(%{"feed_list" => "https://example.com/feed.xml"}, extra)
    {:ok, options} = BlogPostWorkflow.Options.parse(inputs)
    options
  end

  def messages(acc \\ []) do
    receive do
      message -> messages([message | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  def git!(dir, args, env \\ []) do
    {output, 0} = System.cmd("git", args, cd: dir, env: env, stderr_to_stdout: true)
    output
  end

  def init_git_repo!(dir) do
    git!(dir, ["init", "-b", "main"])
    git!(dir, ["config", "commit.gpgsign", "false"])
    git!(dir, ["config", "user.name", "Test"])
    git!(dir, ["config", "user.email", "test@example.com"])
    :ok
  end

  def commit_all!(dir, message, env \\ []) do
    git!(dir, ["add", "-A"])
    git!(dir, ["commit", "-m", message], env)
  end

  def bare_repo!(dir) do
    git!(Path.dirname(dir), ["init", "--bare", "-b", "main", dir])
    :ok
  end
end
