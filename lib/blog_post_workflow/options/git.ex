defmodule BlogPostWorkflow.Options.Git do
  @moduledoc """
  Git commit, identity, and keepalive settings parsed from action inputs.
  """

  @type commit_mode ::
          :commit_with_keepalive
          | :commit_without_keepalive
          | :keepalive_only
          | :skip_all

  @type t :: %__MODULE__{
          token: String.t(),
          commit_mode: commit_mode(),
          commit_message: String.t(),
          committer_username: String.t(),
          committer_email: String.t(),
          dummy_commit_message: String.t()
        }

  @enforce_keys [
    :token,
    :commit_mode,
    :commit_message,
    :committer_username,
    :committer_email,
    :dummy_commit_message
  ]
  defstruct @enforce_keys
end
