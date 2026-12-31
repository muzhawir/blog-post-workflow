defmodule BlogPostWorkflow.GitTest do
  use ExUnit.Case, async: true

  import BlogPostWorkflow.TestSupport

  alias BlogPostWorkflow.Git

  defp repo_with_files! do
    dir = tmp_dir("git")
    write!(dir, "a.txt", "a\n")
    write!(dir, "b.txt", "b\n")
    init_git_repo!(dir)
    commit_all!(dir, "initial")
    dir
  end

  defp commit_options(extra \\ %{}) do
    options(
      Map.merge(
        %{
          "committer_username" => "Bot",
          "committer_email" => "bot@example.com",
          "commit_message" => "update readme",
          "dummy_commit_message" => "dummy keepalive"
        },
        extra
      )
    )
  end

  test "commits only the given paths" do
    dir = repo_with_files!()
    write!(dir, "a.txt", "a changed\n")
    write!(dir, "b.txt", "b changed\n")

    a_path = Path.join(dir, "a.txt")
    assert :ok = Git.commit(dir, ["a.txt"], commit_options())

    assert String.trim(git!(dir, ["show", "--name-only", "--format=", "HEAD"])) == "a.txt"
    assert String.trim(git!(dir, ["log", "-1", "--format=%s"])) == "update readme"
    assert String.trim(git!(dir, ["log", "-1", "--format=%an <%ae>"])) == "Bot <bot@example.com>"
    assert git!(dir, ["status", "--porcelain"]) == " M b.txt\n"

    # Absolute paths inside the worktree are also accepted by git.
    write!(dir, "a.txt", "a changed twice\n")
    assert :ok = Git.commit(dir, [a_path], commit_options())
  end

  test "push sends the token through environment config and leaves the remote untouched" do
    dir = repo_with_files!()
    origin = tmp_dir("git-origin")
    git!(Path.dirname(origin), ["init", "--bare", "-b", "main", origin])
    git!(dir, ["remote", "add", "origin", origin])
    git!(dir, ["push", "-u", "origin", "main"])

    write!(dir, "a.txt", "changed\n")
    assert :ok = Git.commit(dir, ["a.txt"], commit_options())
    assert :ok = Git.push(dir, "super-secret-token")

    config = File.read!(Path.join(dir, ".git/config"))
    refute config =~ "super-secret-token"
    assert config =~ origin
    assert String.trim(git!(origin, ["show", "main:a.txt"])) == "changed"
  end

  test "push_error_message adds the permission hint only for permission failures" do
    hint = Git.push_error_message("git push failed: 403")
    assert hint =~ "contents: write"
    assert hint =~ "permissions:"

    assert Git.push_error_message("remote: Permission denied") =~ "contents: write"

    assert Git.push_error_message("fatal: Could not read from remote repository") ==
             "fatal: Could not read from remote repository"
  end

  test "last_commit_time returns nil without commits and an integer after a commit" do
    dir = tmp_dir("git-empty")
    init_git_repo!(dir)
    assert Git.last_commit_time(dir) == {:ok, nil}

    write!(dir, "a.txt", "a\n")
    commit_all!(dir, "initial")
    assert {:ok, unix} = Git.last_commit_time(dir)
    assert is_integer(unix)
    assert_in_delta DateTime.to_unix(DateTime.utc_now()), unix, 60
  end

  test "keepalive_due? uses a 50 day window" do
    last = 1_000_000
    window = 50 * 86_400

    refute Git.keepalive_due?(nil, last)
    refute Git.keepalive_due?(last, last + window)
    assert Git.keepalive_due?(last, last + window + 1)
  end

  test "keepalive_commit creates an empty commit with the dummy message" do
    dir = repo_with_files!()
    assert :ok = Git.keepalive_commit(dir, commit_options())

    assert String.trim(git!(dir, ["log", "-1", "--format=%s"])) == "dummy keepalive"
    assert String.trim(git!(dir, ["log", "-1", "--format=%an <%ae>"])) == "Bot <bot@example.com>"
    assert String.trim(git!(dir, ["rev-list", "--count", "HEAD"])) == "2"
    assert String.trim(git!(dir, ["show", "--name-only", "--format=", "HEAD"])) == ""
  end
end
