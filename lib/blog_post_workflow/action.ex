defmodule BlogPostWorkflow.Action do
  @moduledoc """
  Reads action inputs and writes outputs through the GitHub Actions environment.
  """

  alias BlogPostWorkflow.Log

  @doc """
  Reads inputs from `INPUTS_JSON`, or from `INPUT_*` environment variables.

  `INPUTS_JSON` is the object produced by `${{ toJSON(inputs) }}` in a composite
  action. `INPUT_*` variables let the same code run locally or in a Docker
  action.
  """
  @spec inputs(map()) :: {:ok, map()} | {:error, String.t()}
  def inputs(env) when is_map(env) do
    case Map.fetch(env, "INPUTS_JSON") do
      {:ok, json} when is_binary(json) and json != "" ->
        decode_inputs(json)

      _ ->
        inputs =
          env
          |> Enum.filter(fn {key, _value} -> String.starts_with?(key, "INPUT_") end)
          |> Map.new(fn {"INPUT_" <> name, value} -> {String.downcase(name), value} end)

        {:ok, inputs}
    end
  end

  defp decode_inputs(json) do
    case Jason.decode(json) do
      {:ok, map} when is_map(map) ->
        {:ok, map}

      {:ok, _other} ->
        {:error, "INPUTS_JSON must be a JSON object"}

      {:error, error} ->
        {:error, "INPUTS_JSON is not valid JSON: #{Exception.message(error)}"}
    end
  end

  @doc """
  Appends `name=value` to the file in `GITHUB_OUTPUT`, when present.
  """
  @spec write_output(map(), String.t(), String.t()) :: :ok | {:error, String.t()}
  def write_output(env, name, value) when is_binary(name) and is_binary(value) do
    case Map.get(env, "GITHUB_OUTPUT") do
      path when is_binary(path) and path != "" ->
        case File.write(path, "#{name}=#{value}\n", [:append]) do
          :ok ->
            :ok

          {:error, reason} ->
            {:error, "Cannot write GITHUB_OUTPUT: #{:file.format_error(reason)}"}
        end

      _ ->
        :ok
    end
  end

  @doc """
  Returns the logger function that writes to stdout with the given environment.
  """
  @spec logger(map()) :: (atom(), String.t() -> :ok)
  def logger(env) do
    fn
      :info, message -> Log.info(message, env)
      :warning, message -> Log.warning(message, env)
      :error, message -> Log.error(message, env)
    end
  end
end
