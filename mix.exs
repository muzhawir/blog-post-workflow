defmodule BlogPostWorkflow.MixProject do
  use Mix.Project

  @version "0.1.0"

  def project do
    [
      app: :blog_post_workflow,
      version: @version,
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      escript: escript(),
      deps: deps(),
      dialyzer: dialyzer()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :crypto, :inets]
    ]
  end

  defp escript do
    [
      main_module: BlogPostWorkflow.CLI,
      name: "blog_post_workflow"
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:jason, "~> 1.4"},
      {:req, "~> 0.5"},
      {:saxy, "~> 1.6"},

      # Development and test
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:plug, "~> 1.16", only: :test},
      {:styler, "~> 1.12", only: [:dev, :test], runtime: false}
    ]
  end

  defp dialyzer do
    [
      plt_add_apps: [:inets],
      plt_core_path: "_build/plts",
      plt_local_path: "_build/plts",
      flags: [:unmatched_returns, :extra_return, :missing_return]
    ]
  end
end
