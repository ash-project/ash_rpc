# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.FieldExtractor do
  @moduledoc false

  # Normalizes a value to a map before `AshRpc.ResultProcessor` reads its
  # selected fields: a struct through `Map.from_struct/1`, a non-empty keyword
  # list through `Map.new/1`, and a tuple through the `%{field_name:, index:}`
  # positions it is given (`ResultProcessor` builds them from the tuple type's
  # fields). A map is used as is; anything else is returned unchanged.

  @doc false
  # Returns `data` as a map for field extraction:
  #
  #   * a map as is, and a struct through `Map.from_struct/1`;
  #   * a non-empty keyword list through `Map.new/1` (a repeated key keeps its
  #     last value);
  #   * a tuple by the template's `%{field_name: name, index: i}` entries, one
  #     key per entry with `elem(tuple, i)`. Other template entries are
  #     skipped, so the map holds only the positions the template lists, and an
  #     index past the tuple's size raises `ArgumentError`;
  #   * anything else, `[]` and non-keyword lists included, unchanged.
  #
  # `extraction_template` is read only for a tuple.
  def normalize_for_extraction(data, extraction_template) do
    cond do
      is_tuple(data) ->
        convert_tuple_to_map(data, extraction_template)

      is_list(data) and data != [] and Keyword.keyword?(data) ->
        Map.new(data)

      is_map(data) and is_struct(data) ->
        Map.from_struct(data)

      is_map(data) ->
        data

      true ->
        # Fallback: return as-is (will likely fail extraction, but safe)
        data
    end
  end

  # Private: Convert tuple to map using extraction template
  #
  # The extraction template for tuples contains field metadata including the
  # positional index for each field. This allows us to map tuple positions
  # to named fields.
  #
  # Template format: [%{field_name: atom, index: integer}, ...]
  defp convert_tuple_to_map(tuple, extraction_template) do
    Enum.reduce(extraction_template, %{}, fn
      %{field_name: field_name, index: index}, acc ->
        value = elem(tuple, index)
        Map.put(acc, field_name, value)

      # Skip non-tuple field specs (handles mixed templates gracefully)
      _other, acc ->
        acc
    end)
  end
end
