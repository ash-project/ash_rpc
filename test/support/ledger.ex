# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Test.Ledger do
  @moduledoc false
  # Attribute names deliberately collide with page-map keys (`count`) and
  # arrays allow nil items, to guard result extraction and output formatting.
  use Ash.Resource, domain: AshRpc.Test.Domain, data_layer: Ash.DataLayer.Ets

  ets do
    private? true
  end

  attributes do
    uuid_primary_key :id, public?: true

    attribute :count, :union,
      public?: true,
      constraints: [types: [number: [type: :integer], label: [type: :string]]]

    attribute :labels, {:array, :string}, public?: true, constraints: [nil_items?: true]

    attribute :entries, {:array, :union},
      public?: true,
      constraints: [
        nil_items?: true,
        items: [types: [number: [type: :integer], label: [type: :string]]]
      ]

    # A typed map with a union field, for union-input error paths.
    attribute :slot, :map,
      public?: true,
      constraints: [
        fields: [
          choice: [
            type: :union,
            constraints: [types: [number: [type: :integer], label: [type: :string]]]
          ]
        ]
      ]

    # Filter values: a NewType with constraints, and an atom built from any
    # string on write.
    attribute :balance, AshRpc.Test.NonNegative, public?: true
    attribute :code, :atom, public?: true, constraints: [unsafe_to_atom?: true]
  end

  calculations do
    # A union argument, for union-input errors in calculation args and inputs.
    calculate :choice_label, :string, AshRpc.Test.Calculations.ChoiceLabel do
      public? true

      argument :choice, :union,
        allow_nil?: false,
        constraints: [types: [number: [type: :integer], label: [type: :string]]]

      argument :slot, :map,
        constraints: [
          fields: [
            choice: [
              type: :union,
              constraints: [types: [number: [type: :integer], label: [type: :string]]]
            ]
          ]
        ]
    end
  end

  actions do
    defaults [:read, create: [:count, :labels, :entries, :slot, :balance, :code]]

    read :paged do
      pagination offset?: true, countable: true, required?: false
    end
  end
end
