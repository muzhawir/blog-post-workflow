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
    %{
      "committer_username" => "Bot",
      "committer_email" => "bot@example.com",
      "commit_message" => "update readme",
      "dummy_commit_message" => "dummy keepalive"
    }
    |> Map.merge(extra)
    |> options()
    |> Map.fetch!(:git)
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

  test "push sends one Authorization header when no checkout credentials exist" do
    {port, listen} = start_capture_server()
    {dir, _url} = repo_with_origin(port)
    encoded = Base.encode64("x-access-token:token-one")

    assert {:error, _message} = Git.push(dir, "token-one")
    assert_receive {:http_request, request}, 3000

    assert authorization_headers(request) == ["Authorization: Basic " <> encoded]
    :gen_tcp.close(listen)
  end

  test "push reuses the checkout Authorization header when the token matches" do
    {port, listen} = start_capture_server()
    {dir, url} = repo_with_origin(port)
    encoded = Base.encode64("x-access-token:token-one")

    scoped =
      "http." <> URI.parse(url).scheme <> "://" <> URI.parse(url).authority <> "/.extraheader"

    existing = "AUTHORIZATION: basic " <> encoded
    git!(dir, ["config", "--local", scoped, existing])

    assert {:error, _message} = Git.push(dir, "token-one")
    assert_receive {:http_request, request}, 3000

    assert authorization_headers(request) == [existing]
    assert File.read!(Path.join(dir, ".git/config")) =~ existing
    :gen_tcp.close(listen)
  end

  test "push temporarily replaces a different checkout Authorization header and restores it" do
    {port, listen} = start_capture_server()
    {dir, url} = repo_with_origin(port)
    old_encoded = Base.encode64("x-access-token:old-token")
    new_encoded = Base.encode64("x-access-token:new-token")

    scoped =
      "http." <> URI.parse(url).scheme <> "://" <> URI.parse(url).authority <> "/.extraheader"

    existing = "AUTHORIZATION: basic " <> old_encoded
    git!(dir, ["config", "--local", scoped, existing])

    assert {:error, _message} = Git.push(dir, "new-token")
    assert_receive {:http_request, request}, 3000

    assert authorization_headers(request) == ["Authorization: Basic " <> new_encoded]

    config = File.read!(Path.join(dir, ".git/config"))
    assert config =~ existing
    refute config =~ new_encoded
    :gen_tcp.close(listen)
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

  test "last_commit_time reports an error outside a git repository" do
    dir = tmp_dir("git-not-repo")
    assert {:error, message} = Git.last_commit_time(dir)
    assert message =~ "not a git repository"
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

  defp start_capture_server do
    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listen)
    test_pid = self()
    spawn_link(fn -> accept_loop(listen, test_pid) end)
    ExUnit.Callbacks.on_exit(fn -> :gen_tcp.close(listen) end)
    {port, listen}
  end

  defp accept_loop(listen, test_pid) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        case :gen_tcp.recv(socket, 0, 2000) do
          {:ok, request} ->
            send(test_pid, {:http_request, request})

            :gen_tcp.send(
              socket,
              "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            )

          _other ->
            :ok
        end

        :gen_tcp.close(socket)
        accept_loop(listen, test_pid)

      {:error, _reason} ->
        :ok
    end
  end

  defp repo_with_origin(port) do
    dir = repo_with_files!()
    url = "http://127.0.0.1:#{port}/repo.git"
    git!(dir, ["remote", "add", "origin", url])
    git!(dir, ["config", "branch.main.remote", "origin"])
    git!(dir, ["config", "branch.main.merge", "refs/heads/main"])
    {dir, url}
  end

  defp authorization_headers(request) do
    request
    |> String.split("\r\n")
    |> Enum.filter(fn line -> String.starts_with?(String.downcase(line), "authorization:") end)
  end
end
