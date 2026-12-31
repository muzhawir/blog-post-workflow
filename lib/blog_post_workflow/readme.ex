defmodule BlogPostWorkflow.Readme do
  @moduledoc """
  Replaces the block between the README comment markers.
  """

  @doc """
  Replaces the content between `<!-- TAG:START -->` and `<!-- TAG:END -->`.

  Only the first marker pair is used, the same way the original action does.
  Content outside the markers is left untouched.
  """
  @spec replace(String.t(), String.t(), String.t(), boolean()) ::
          {:ok, String.t()} | {:error, String.t()}
  def replace(content, block, tag_name, pre_newline)
      when is_binary(content) and is_binary(block) and is_binary(tag_name) do
    start_marker = "<!-- #{tag_name}:START"
    end_marker = "<!-- #{tag_name}:END"
    closing = "-->"

    with {:ok, start_pos, start_len} <- find(content, start_marker),
         {:ok, close_pos, close_len} <- find_after(content, closing, start_pos + start_len),
         after_open = close_pos + close_len,
         {:ok, end_pos, _end_len} <- find_after(content, end_marker, after_open) do
      prefix = binary_part(content, 0, after_open)
      suffix = binary_part(content, end_pos, byte_size(content) - end_pos)
      separator = if pre_newline, do: "\n", else: ""
      {:ok, prefix <> separator <> block <> separator <> suffix}
    else
      :error ->
        {:error,
         "Cannot find the comment tag on the readme: <!-- #{tag_name}:START --> / <!-- #{tag_name}:END -->"}
    end
  end

  defp find(content, marker) do
    case :binary.match(content, marker) do
      {pos, len} -> {:ok, pos, len}
      :nomatch -> :error
    end
  end

  defp find_after(content, marker, offset) do
    size = byte_size(content) - offset

    case :binary.match(content, marker, scope: {offset, size}) do
      {pos, len} -> {:ok, pos, len}
      :nomatch -> :error
    end
  end
end
