defmodule BlogPostWorkflow.CLI do
  @moduledoc """
  Command line entry point for the escript and the GitHub Action.

  Inputs, behavior, and the plan for the pipeline are in `dev/spec.md`.
  """

  @usage """
  Usage: blog_post_workflow --help

  The workflow pipeline is not implemented yet. Inputs and behavior are
  specified in dev/spec.md.
  """

  @doc """
  Prints usage for `--help`; any other argument exits with status 2.
  """
  @spec main([String.t()]) :: :ok | no_return()
  def main(["--help"]) do
    IO.puts(@usage)
  end

  def main(_args) do
    IO.puts(:stderr, @usage)
    System.halt(2)
  end
end
