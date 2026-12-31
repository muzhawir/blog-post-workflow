defmodule BlogPostWorkflow.Feed.Config do
  @moduledoc """
  The feed fetch settings extracted from the action options.

  Keeping this struct small lets the pipeline send only what feed fetching
  needs to worker processes, without copying unrelated options such as the
  GitHub token or commit settings.
  """

  @type t :: %__MODULE__{
          user_agent: String.t(),
          accept_header: String.t(),
          custom_tags: [{String.t(), String.t()}],
          retry_count: non_neg_integer(),
          retry_wait_time: non_neg_integer()
        }

  @enforce_keys [:user_agent, :accept_header, :custom_tags, :retry_count, :retry_wait_time]
  defstruct @enforce_keys
end
