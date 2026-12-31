defmodule BlogPostWorkflow.CLI do
  @moduledoc """
  Command line entry point for the escript and the GitHub Action.
  """

  alias BlogPostWorkflow.Action
  alias BlogPostWorkflow.Log
  alias BlogPostWorkflow.Options
  alias BlogPostWorkflow.Pipeline

  @usage """
  Usage: blog_post_workflow [options]

  Options use the action input names, for example:
    --feed-list=https://example.com/feed.xml
    --readme-path=./README.md
    --max-post-count=5

  Boolean inputs take =true or =false. --commit enables git pull, commit, and
  push locally. Inputs can also come from INPUTS_JSON or INPUT_* environment
  variables. --help prints this text.
  """

  @doc """
  Runs the CLI with process arguments and exits with the pipeline exit code.
  """
  @spec main([String.t()]) :: :ok | no_return()
  def main(args) do
    env = System.get_env()

    case run(args, env) do
      :help ->
        IO.puts(@usage)

      {:ok, 0} ->
        :ok

      {:ok, code} ->
        System.halt(code)

      {:error, message} ->
        Log.error(message, env)
        System.halt(1)
    end
  end

  @doc """
  Runs the CLI and returns the exit code without halting the VM.
  """
  @spec run([String.t()], map()) :: :help | {:ok, non_neg_integer()} | {:error, String.t()}
  def run(args, env) when is_list(args) and is_map(env) do
    if "--help" in args do
      :help
    else
      with {:ok, flags, commit?} <- parse_args(args),
           {:ok, inputs} <- Action.inputs(env),
           {:ok, options} <- Options.parse(Map.merge(inputs, flags)) do
        result = Pipeline.run(options, %{env: env, commit: commit?})
        {:ok, result.exit_code}
      end
    end
  end

  defp parse_args(args) do
    parse_args(args, %{}, false)
  end

  defp parse_args([], flags, commit?), do: {:ok, flags, commit?}
  defp parse_args(["--commit" | rest], flags, _commit?), do: parse_args(rest, flags, true)

  defp parse_args(["--" <> flag | rest], flags, commit?) do
    case String.split(flag, "=", parts: 2) do
      [key, value] ->
        put_flag(rest, flags, commit?, key, value)

      [key] ->
        case rest do
          [value | tail] -> put_flag(tail, flags, commit?, key, value)
          [] -> {:error, "Missing value for --" <> key}
        end
    end
  end

  defp parse_args([other | _rest], _flags, _commit?) do
    {:error, "Unexpected argument: #{inspect(other)}"}
  end

  defp put_flag(rest, flags, commit?, key, value) do
    normalized = key |> String.trim() |> String.downcase() |> String.replace("-", "_")

    if normalized in Options.known_inputs() do
      parse_args(rest, Map.put(flags, normalized, value), commit?)
    else
      {:error, "Unknown option: --" <> key}
    end
  end
end
