# Used by "mix format"
[
  line_length: 98,
  plugins: [Styler],
  # Keeps Styler from rewriting code to functions newer than the oldest supported Elixir.
  styler: [minimum_supported_elixir_version: "1.20.5"],
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"]
]
