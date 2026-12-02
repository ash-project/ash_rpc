# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.FieldExtractorTest do
  use ExUnit.Case, async: true

  import AshRpc.FieldExtractor, only: [normalize_for_extraction: 2]

  test "a map is returned as is" do
    assert normalize_for_extraction(%{foo: 1, bar: 2}, []) == %{foo: 1, bar: 2}
  end

  test "a struct becomes a map through Map.from_struct/1" do
    assert normalize_for_extraction(~D[2024-01-02], []) ==
             %{calendar: Calendar.ISO, year: 2024, month: 1, day: 2}
  end

  test "a keyword list becomes a map; a repeated key keeps its last value" do
    assert normalize_for_extraction([foo: 1, bar: 2], []) == %{foo: 1, bar: 2}
    assert normalize_for_extraction([foo: 1, foo: 2], []) == %{foo: 2}
  end

  test "a tuple becomes a map by the template's positions" do
    template = [%{field_name: :foo, index: 0}, %{field_name: :bar, index: 1}]
    assert normalize_for_extraction({1, 2}, template) == %{foo: 1, bar: 2}
  end

  test "a tuple keeps only the positions the template lists" do
    assert normalize_for_extraction({1, 2}, [%{field_name: :bar, index: 1}]) == %{bar: 2}
    assert normalize_for_extraction({1, 2}, [:foo, {:bar, [:baz]}]) == %{}
  end

  test "a tuple position past the tuple's size raises ArgumentError" do
    assert_raise ArgumentError, fn ->
      normalize_for_extraction({1}, [%{field_name: :bar, index: 1}])
    end
  end

  test "an empty list, a non-keyword list and a scalar are returned unchanged" do
    assert normalize_for_extraction([], []) == []
    assert normalize_for_extraction([1, 2], []) == [1, 2]
    assert normalize_for_extraction("text", []) == "text"
  end
end
