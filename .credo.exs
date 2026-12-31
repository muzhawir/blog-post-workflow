%{
  configs: [
    %{
      name: "default",
      files: %{
        included: ["mix.exs", "lib/", "test/"],
        excluded: []
      },
      checks: %{
        disabled: [
          # Options is a flat mirror of the action inputs, so it has more than 31 fields.
          {Credo.Check.Warning.StructFieldAmount, []}
        ]
      }
    }
  ]
}
