# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.UnionInputTest do
  use ExUnit.Case, async: true

  # Ledger.count is a union of `number: :integer` and `label: :string`.
  @profile AshRpc.Test.Profile

  defp run(params), do: AshRpc.run_action(@profile, %AshRpc.Context{}, params)

  defp create_ledger(count) do
    AshRpc.run_action(@profile, %AshRpc.Context{}, %{
      "action" => "create_ledger",
      "input" => %{"count" => count},
      "fields" => ["id", %{"count" => ["number", "label"]}]
    })
  end

  describe "wrapped member input" do
    test "a map with one member key selects that member" do
      assert %{"success" => true, "data" => %{"count" => %{"number" => 3}}} =
               create_ledger(%{"number" => 3})

      assert %{"success" => true, "data" => %{"count" => %{"label" => "x"}}} =
               create_ledger(%{"label" => "x"})
    end

    test "output selection must name members" do
      assert %{"success" => false, "errors" => [error]} =
               AshRpc.run_action(@profile, %AshRpc.Context{}, %{
                 "action" => "create_ledger",
                 "input" => %{"count" => %{"label" => "x"}},
                 "fields" => ["count"]
               })

      assert %{"type" => "requires_field_selection", "fields" => ["count"]} = error
    end
  end

  # Ash would try each member in order on a bare value; `"5"` casts as the
  # integer member first.
  describe "the member the client named" do
    test "with a null value is a null union, which a required argument refuses" do
      assert %{"success" => true, "data" => %{"count" => nil}} =
               create_ledger(%{"number" => nil})

      Ash.create!(AshRpc.Test.Ledger, %{})

      assert %{"success" => false, "errors" => [error | _]} =
               run(%{
                 "action" => "list_ledgers",
                 "fields" => [
                   "id",
                   %{"choiceLabel" => %{"args" => %{"choice" => %{"number" => nil}}}}
                 ]
               })

      assert %{"type" => "invalid_calculation_argument"} = error
    end

    test "is kept when the value also casts as an earlier member" do
      assert %{"success" => true, "data" => %{"count" => %{"label" => "5"}}} =
               create_ledger(%{"label" => "5"})
    end

    test "is kept in an array and in a typed map" do
      assert %{"success" => true, "data" => data} =
               run(%{
                 "action" => "create_ledger",
                 "input" => %{
                   "entries" => [%{"label" => "5"}, %{"number" => 5}],
                   "slot" => %{"choice" => %{"label" => "6"}}
                 },
                 "fields" => [
                   %{"entries" => ["number", "label"]},
                   %{"slot" => [%{"choice" => ["number", "label"]}]}
                 ]
               })

      assert data == %{
               "entries" => [%{"label" => "5"}, %{"number" => 5}],
               "slot" => %{"choice" => %{"label" => "6"}}
             }
    end

    test "is kept in a filter value" do
      %{"data" => %{"id" => number_id}} = create_ledger(%{"number" => 5})
      %{"data" => %{"id" => label_id}} = create_ledger(%{"label" => "5"})

      ids = fn value ->
        assert %{"success" => true, "data" => rows} =
                 run(%{
                   "action" => "list_ledgers",
                   "fields" => ["id"],
                   "filter" => %{"count" => %{"eq" => value}}
                 })

        Enum.map(rows, & &1["id"])
      end

      assert label_id in ids.(%{"label" => "5"})
      refute number_id in ids.(%{"label" => "5"})
      assert number_id in ids.(%{"number" => 5})
      refute label_id in ids.(%{"number" => 5})
    end

    test "a filter value the named member can't take is invalid_filter_value" do
      assert %{"success" => false, "errors" => [error]} =
               run(%{
                 "action" => "list_ledgers",
                 "fields" => ["id"],
                 "filter" => %{"count" => %{"eq" => %{"number" => "abc"}}}
               })

      assert error == %{
               "type" => "invalid_filter_value",
               "message" => "Invalid filter value",
               "shortMessage" => "Invalid filter value",
               "vars" => %{},
               "path" => ["filter", "count", "eq"],
               "fields" => [],
               "details" => %{"expected" => "A value of the field's type"}
             }
    end

    test "a value the named member can't take is not stored under another member" do
      # Widget.content: `text` is an embedded TextBlock, `note` a string.
      assert %{"success" => false, "errors" => [error]} =
               run(%{
                 "action" => "create_widget",
                 "input" => %{"content" => %{"text" => "plain"}},
                 "fields" => ["id"]
               })

      # Ash reports its cast error on the attribute, so `path` is `[]`.
      assert %{
               "type" => "invalid_attribute",
               "fields" => ["content"],
               "path" => [],
               "message" => "is not a map"
             } =
               error
    end

    test "a tagged member still gets its tag" do
      assert %{"success" => true, "data" => data} =
               run(%{
                 "action" => "create_widget",
                 "input" => %{"content" => %{"checklist" => %{"title" => "Groceries"}}},
                 "fields" => [%{"content" => [%{"checklist" => ["title", "contentType"]}]}]
               })

      assert data == %{
               "content" => %{
                 "checklist" => %{"title" => "Groceries", "contentType" => "checklist"}
               }
             }
    end
  end

  describe "invalid_union_input in calculation arguments and filter values" do
    defp no_member_key(path) do
      %{
        "type" => "invalid_union_input",
        "message" => "Union input map does not contain any valid member key",
        "shortMessage" => "Invalid union input",
        "vars" => %{"expectedMembers" => "number, label"},
        "fields" => [],
        "path" => path,
        "details" => %{
          "expectedMembers" => ["number", "label"],
          "suggestion" => "Provide exactly one of the following keys: %{expectedMembers}",
          "hint" => AshRpc.Profile.default_stale_client_hint()
        }
      }
    end

    defp multiple_member_keys(path) do
      %{
        "type" => "invalid_union_input",
        "message" => "Union input map contains multiple member keys: %{foundKeys}",
        "shortMessage" => "Invalid union input",
        "vars" => %{"expectedMembers" => "number, label", "foundKeys" => "number, label"},
        "fields" => [],
        "path" => path,
        "details" => %{
          "suggestion" =>
            "Provide exactly one member key, not multiple. Choose one of: %{expectedMembers}"
        }
      }
    end

    test "a calculation argument value in field selection" do
      for {choice, expected} <- [
            {%{"bogus" => 1}, no_member_key(["choiceLabel", "args", "choice"])},
            {%{"number" => 1, "label" => "x"},
             multiple_member_keys(["choiceLabel", "args", "choice"])}
          ] do
        fields = ["id", %{"choiceLabel" => %{"args" => %{"choice" => choice}}}]

        assert %{"success" => false, "errors" => [^expected]} =
                 run(%{"action" => "list_ledgers", "fields" => fields})
      end
    end

    test "a calculation argument value in a filter input" do
      for {choice, expected} <- [
            {%{"bogus" => 1}, no_member_key(["filter", "choiceLabel", "input", "choice"])},
            {%{"number" => 1, "label" => "x"},
             multiple_member_keys(["filter", "choiceLabel", "input", "choice"])}
          ] do
        filter = %{"choiceLabel" => %{"input" => %{"choice" => choice}, "eq" => "1"}}

        assert %{"success" => false, "errors" => [^expected]} =
                 run(%{"action" => "list_ledgers", "fields" => ["id"], "filter" => filter})
      end
    end

    test "a filter operator value" do
      for {value, expected} <- [
            {%{"bogus" => 1}, no_member_key(["filter", "count", "eq"])},
            {%{"number" => 1, "label" => "x"}, multiple_member_keys(["filter", "count", "eq"])}
          ] do
        filter = %{"count" => %{"eq" => value}}

        assert %{"success" => false, "errors" => [^expected]} =
                 run(%{"action" => "list_ledgers", "fields" => ["id"], "filter" => filter})
      end
    end

    test "valid union values select and filter" do
      create_ledger(%{"number" => 3})

      fields = ["id", %{"choiceLabel" => %{"args" => %{"choice" => %{"label" => "x"}}}}]

      assert %{"success" => true, "data" => [%{"choiceLabel" => "x"} | _]} =
               run(%{"action" => "list_ledgers", "fields" => fields})

      filter = %{"choiceLabel" => %{"input" => %{"choice" => %{"number" => 7}}, "eq" => "7"}}

      assert %{"success" => true, "data" => [_ | _]} =
               run(%{"action" => "list_ledgers", "fields" => ["id"], "filter" => filter})
    end
  end

  describe "invalid_union_input path" do
    defp create_errors(input) do
      assert %{"success" => false, "errors" => errors} =
               AshRpc.run_action(@profile, %AshRpc.Context{}, %{
                 "action" => "create_ledger",
                 "input" => input,
                 "fields" => ["id"]
               })

      Enum.map(errors, &Map.take(&1, ["type", "fields", "path"]))
    end

    defp union_error(path), do: %{"type" => "invalid_union_input", "fields" => [], "path" => path}

    test "an action input is located by its input key" do
      assert create_errors(%{"count" => 3}) == [union_error(["count"])]
    end

    test "a union inside an array or a typed map gets the full path" do
      assert create_errors(%{"entries" => [%{"number" => 1}, %{"bogus" => 1}]}) ==
               [union_error(["entries", 1])]

      assert create_errors(%{"slot" => %{"choice" => %{"number" => 1, "label" => "x"}}}) ==
               [union_error(["slot", "choice"])]
    end

    test "a miss next to a bad union yields both errors" do
      assert create_errors(%{"bogus" => 1, "count" => 3, "slot" => %{"nope" => 1}}) == [
               %{"type" => "unknown_input", "fields" => ["bogus"], "path" => []},
               union_error(["count"]),
               %{"type" => "unknown_input", "fields" => ["nope"], "path" => ["slot"]}
             ]
    end

    test "a nested union in a calculation argument or a filter is located" do
      bad_slot = %{"choice" => 3}

      fields = [
        "id",
        %{"choiceLabel" => %{"args" => %{"choice" => %{"number" => 1}, "slot" => bad_slot}}}
      ]

      assert %{"success" => false, "errors" => [error]} =
               run(%{"action" => "list_ledgers", "fields" => fields})

      assert Map.take(error, ["type", "path"]) == %{
               "type" => "invalid_union_input",
               "path" => ["choiceLabel", "args", "slot", "choice"]
             }

      for {filter, path} <- [
            {%{"slot" => %{"eq" => bad_slot}}, ["filter", "slot", "eq", "choice"]},
            {%{
               "choiceLabel" => %{
                 "input" => %{"choice" => %{"number" => 1}, "slot" => bad_slot},
                 "eq" => "1"
               }
             }, ["filter", "choiceLabel", "input", "slot", "choice"]}
          ] do
        assert %{"success" => false, "errors" => [error]} =
                 run(%{"action" => "list_ledgers", "fields" => ["id"], "filter" => filter})

        assert Map.take(error, ["type", "path"]) == %{
                 "type" => "invalid_union_input",
                 "path" => path
               }
      end
    end
  end

  describe "invalid_union_input" do
    test "a bare value is not_a_map" do
      assert %{"success" => false, "errors" => [error]} = create_ledger(3)

      assert %{
               "type" => "invalid_union_input",
               "message" => "Union input must be a map with exactly one member key",
               "details" => %{
                 "suggestion" => "Provide union input in the format: {\"member_name\": value}"
               }
             } = error
    end

    test "a map without a member key lists the expected members" do
      assert %{"success" => false, "errors" => [error]} = create_ledger(%{"other" => 1})

      assert %{
               "type" => "invalid_union_input",
               "message" => "Union input map does not contain any valid member key",
               "vars" => %{"expectedMembers" => "number, label"},
               "details" => %{"expectedMembers" => ["number", "label"]}
             } = error
    end

    test "a map with several member keys is rejected" do
      assert %{"success" => false, "errors" => [error]} =
               create_ledger(%{"number" => 1, "label" => "x"})

      assert %{
               "type" => "invalid_union_input",
               "message" => "Union input map contains multiple member keys: %{foundKeys}",
               "vars" => %{"expectedMembers" => "number, label", "foundKeys" => "number, label"}
             } = error
    end

    test "a tag without the member key is rejected and collected with other errors" do
      params = %{
        "action" => "create_widget",
        "input" => %{
          "bogus" => 1,
          "content" => %{"contentType" => "checklist", "title" => "Groceries"}
        },
        "fields" => ["id"]
      }

      expected = [
        %{
          "type" => "unknown_input",
          "message" => "Unknown input %{field}",
          "fields" => ["bogus"],
          "path" => []
        },
        %{
          "type" => "invalid_union_input",
          "message" => "Union input map does not contain any valid member key",
          "fields" => [],
          "path" => ["content"]
        }
      ]

      for result <- [run(params), AshRpc.validate_action(@profile, %AshRpc.Context{}, params)] do
        assert %{"success" => false, "errors" => errors} = result
        assert Enum.map(errors, &Map.take(&1, ["type", "message", "fields", "path"])) == expected
      end
    end

    test "a tag naming one member next to another member's key is rejected" do
      # The tag picks `checklist`; `note` is another member's key, not its own.
      assert %{"success" => false, "errors" => [error]} =
               run(%{
                 "action" => "create_widget",
                 "input" => %{"content" => %{"contentType" => "checklist", "note" => "x"}},
                 "fields" => ["id"]
               })

      assert %{
               "type" => "invalid_union_input",
               "message" => "Union input map does not contain any valid member key",
               "path" => ["content"]
             } = error
    end

    test "a member key in a non-client casing is not a member" do
      assert %{"success" => false, "errors" => [error]} =
               AshRpc.run_action(@profile, %AshRpc.Context{}, %{
                 "action" => "create_widget",
                 "input" => %{"content" => %{"priority_value" => 3}},
                 "fields" => ["id"]
               })

      assert %{"type" => "invalid_union_input"} = error
    end
  end
end
