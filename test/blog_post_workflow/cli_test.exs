defmodule BlogPostWorkflow.ActionTest do
  use ExUnit.Case, async: true

  import BlogPostWorkflow.TestSupport
  import ExUnit.CaptureIO

  alias BlogPostWorkflow.Action
  alias BlogPostWorkflow.CLI
  alias BlogPostWorkflow.Log

  describe "Action.inputs/1" do
    test "reads INPUT_* environment variables" do
      env = %{
        "INPUT_FEED_LIST" => "https://example.com/feed.xml",
        "INPUT_MAX_POST_COUNT" => "3",
        "UNRELATED" => "x"
      }

      assert Action.inputs(env) ==
               {:ok, %{"feed_list" => "https://example.com/feed.xml", "max_post_count" => "3"}}
    end

    test "prefers INPUTS_JSON over INPUT_* variables" do
      env = %{
        "INPUTS_JSON" => ~s({"feed_list":"https://json.example/feed","max_post_count":2}),
        "INPUT_FEED_LIST" => "https://ignored.example/feed"
      }

      assert Action.inputs(env) ==
               {:ok, %{"feed_list" => "https://json.example/feed", "max_post_count" => 2}}
    end

    test "rejects invalid or non-object INPUTS_JSON" do
      assert {:error, message} = Action.inputs(%{"INPUTS_JSON" => "{"})
      assert message =~ "not valid JSON"

      assert {:error, message} = Action.inputs(%{"INPUTS_JSON" => "[1,2]"})
      assert message =~ "JSON object"
    end
  end

  describe "Action.write_output/3" do
    test "appends name=value lines to GITHUB_OUTPUT" do
      dir = tmp_dir("output")
      path = Path.join(dir, "github_output")
      File.write!(path, "")
      env = %{"GITHUB_OUTPUT" => path}

      assert :ok = Action.write_output(env, "results", ~s([{"title":"A"}]))
      assert :ok = Action.write_output(env, "other", "value")

      assert File.read!(path) == ~s(results=[{"title":"A"}]\nother=value\n)
    end

    test "does nothing when GITHUB_OUTPUT is missing" do
      assert :ok = Action.write_output(%{}, "results", "[]")
      assert :ok = Action.write_output(%{"GITHUB_OUTPUT" => ""}, "results", "[]")
    end
  end

  describe "Log" do
    test "writes GitHub annotations and escapes special characters in Actions" do
      env = %{"GITHUB_ACTIONS" => "true"}

      output =
        capture_io(fn ->
          Log.info("plain", env)
          Log.warning("50% done\nnext", env)
          Log.error("bad\rthing", env)
        end)

      assert output == "plain\n::warning::50%25 done%0Anext\n::error::bad%0Dthing\n"
    end

    test "writes plain prefixes locally" do
      output =
        capture_io(fn ->
          Log.warning("careful", %{})
          Log.error("broken", %{})
        end)

      assert output == "warning: careful\nerror: broken\n"
    end
  end

  describe "CLI.run/2" do
    test "returns :help when --help appears anywhere" do
      assert CLI.run(["--help"], %{}) == :help
      assert CLI.run(["--feed-list=x", "--help"], %{}) == :help
    end

    test "rejects unknown options and missing values" do
      assert {:error, message} = CLI.run(["--unknown=1"], %{})
      assert message =~ "Unknown option"

      assert {:error, message} = CLI.run(["--feed-list"], %{})
      assert message =~ "Missing value"

      assert {:error, message} = CLI.run(["stray"], %{})
      assert message =~ "Unexpected argument"
    end

    test "main prints errors through GitHub annotations in Actions" do
      ebin = Application.app_dir(:blog_post_workflow, "ebin")
      elixir = System.find_executable("elixir") || flunk("elixir executable not found")

      {output, status} =
        System.cmd(
          elixir,
          ["-pa", ebin, "-e", "BlogPostWorkflow.CLI.main([\"--unknown=1\"])"],
          env: [{"GITHUB_ACTIONS", "true"}],
          stderr_to_stdout: true
        )

      assert status == 1
      assert output =~ "::error::Unknown option: --unknown"
    end

    test "reports option validation errors from flags and INPUTS_JSON" do
      assert {:error, message} = CLI.run([], %{})
      assert message =~ "feed_list is required"

      assert {:error, message} = CLI.run([], %{"INPUTS_JSON" => "{"})
      assert message =~ "not valid JSON"

      assert {:error, message} =
               CLI.run(["--feed-list=https://example.com/feed", "--output-only=maybe"], %{})

      assert message =~ "output_only"

      assert {:error, message} =
               CLI.run(["--feed-list=https://example.com/feed", "--item-exec=alert(1)"], %{})

      assert message =~ "item_exec is not supported"
    end
  end
end
