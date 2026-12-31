defmodule BlogPostWorkflow.Log do
  @moduledoc """
  Logs messages, using GitHub Actions annotations when running in Actions.
  """

  @spec info(String.t(), map()) :: :ok
  def info(message, _env) do
    IO.puts(message)
  end

  @spec warning(String.t(), map()) :: :ok
  def warning(message, env), do: emit(:warning, message, env)

  @spec error(String.t(), map()) :: :ok
  def error(message, env), do: emit(:error, message, env)

  defp emit(level, message, env) do
    if env["GITHUB_ACTIONS"] == "true" do
      IO.puts("::#{level}::" <> escape(message))
    else
      prefix = if level == :error, do: "error: ", else: "warning: "
      IO.puts(prefix <> message)
    end
  end

  defp escape(message) do
    message
    |> String.replace("%", "%25")
    |> String.replace("\r", "%0D")
    |> String.replace("\n", "%0A")
  end
end
