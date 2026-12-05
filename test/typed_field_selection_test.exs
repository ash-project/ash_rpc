# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.TypedFieldSelectionTest do
  use ExUnit.Case, async: true

  defp run(action, fields) do
    AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
      "action" => action,
      "fields" => fields
    })
  end

  defp error_type(%{"success" => false, "errors" => [%{"type" => type}]}), do: type

  test "sanity: typed returns select fields" do
    assert %{"success" => true, "data" => %{"wordCount1" => 3}} =
             run("stats_summary", ["wordCount1"])

    assert %{"success" => true, "data" => %{"total" => 2}} = run("totals", ["total"])
    assert %{"success" => true, "data" => %{"lat" => 1.0}} = run("location", ["lat"])
  end

  describe "query options on typed fields are rejected, not crashed on" do
    test "typed struct (type with field-name overrides)" do
      assert error_type(run("stats_summary", [%{"wordCount1" => %{"limit" => 1}}])) ==
               "invalid_query_opts"
    end

    test "typed map" do
      assert error_type(run("totals", [%{"byKind" => %{"limit" => 1, "fields" => ["drafts"]}}])) ==
               "invalid_query_opts"
    end

    test "tuple" do
      assert error_type(run("location", [%{"lat" => %{"limit" => 1}}])) == "invalid_query_opts"
    end

    test "union" do
      assert error_type(
               run("payload", [%{"stats" => %{"limit" => 1, "fields" => ["wordCount1"]}}])
             ) ==
               "invalid_query_opts"
    end
  end

  # Called below the pipeline: generic param parsing would turn the override
  # key "isFeatured" into :is_featured before type-aware translation.
  test "typed struct accepts several fields in one map" do
    rt = AshRpc.Runtime.new(AshRpc.Test.Profile)
    fields = [%{"wordCount1" => [], "isFeatured" => []}]

    assert {:ok, {[], [], template}} =
             AshRpc.RequestedFieldsProcessor.process(rt, AshRpc.Test.Post, :stats_summary, fields)

    assert Enum.sort(template) == [is_featured?: [], word_count_1: []]
  end

  describe "an action without a return value" do
    test "runs without fields" do
      assert %{"success" => true} =
               AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{"action" => "ping"})

      assert %{"success" => true} = run("ping", [])
    end

    for fields <- [["id"], [%{"user" => ["id"]}], [nil], [1]] do
      @fields fields
      test "rejects fields #{inspect(fields)} as invalid_field_selection" do
        assert %{"success" => false, "errors" => [%{"type" => "invalid_field_selection"} = error]} =
                 run("ping", @fields)

        refute inspect(error) =~ "Ash.Info.Manifest"
      end
    end

    test "the field processor rejects atoms and maps too" do
      rt = AshRpc.Runtime.new(AshRpc.Test.Profile)

      for fields <- [[:id], [%{user: [:id]}], ["id"], [nil]] do
        assert {:error,
                {:invalid_field_selection, :primitive_type, %Ash.Info.Manifest.Type{kind: :any},
                 ^fields, []}} =
                 AshRpc.RequestedFieldsProcessor.process(rt, AshRpc.Test.Post, :ping, fields)
      end

      assert {:ok, {[], [], []}} =
               AshRpc.RequestedFieldsProcessor.process(rt, AshRpc.Test.Post, :ping, [])
    end
  end

  describe "templates key nested typed fields by internal name" do
    setup do
      %{rt: AshRpc.Runtime.new(AshRpc.Test.Profile)}
    end

    test "tuple", %{rt: rt} do
      assert {:ok, {[], [], [lat: []]}} =
               AshRpc.RequestedFieldsProcessor.process(rt, AshRpc.Test.Post, :location, [
                 %{"lat" => []}
               ])
    end

    test "union", %{rt: rt} do
      assert {:ok, {[], [], [stats: [:word_count_1]]}} =
               AshRpc.RequestedFieldsProcessor.process(rt, AshRpc.Test.Post, :payload, [
                 %{"stats" => ["wordCount1"]}
               ])
    end
  end

  describe "embedded resources" do
    test "nested fields select attributes and load calculations" do
      assert %{
               "success" => true,
               "data" => %{"settings" => settings}
             } =
               AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
                 "action" => "create_post",
                 "input" => %{"title" => "Embedded", "settings" => %{"themeName" => "dark"}},
                 "fields" => [%{"settings" => ["themeName", "themeLabel"]}]
               })

      assert settings == %{"themeName" => "dark", "themeLabel" => "theme:dark"}
    end

    test "a bare embedded field is requires_field_selection" do
      assert %{
               "success" => false,
               "errors" => [
                 %{
                   "type" => "requires_field_selection",
                   "fields" => ["settings"],
                   "vars" => %{"fieldType" => "Embedded resource"}
                 }
               ]
             } = run("list_posts", ["settings"])
    end
  end

  describe "an embedded resource named bare in a typed map or tuple" do
    # As on a resource: its calculations aren't loaded, so it needs a selection.
    # Other bare typed sub-fields come back whole.
    defp bare_embedded_error(field, path) do
      %{
        "type" => "requires_field_selection",
        "message" => "%{fieldType} %{field} requires field selection",
        "shortMessage" => "Field selection required",
        "vars" => %{"field" => field, "fieldType" => "Embedded resource"},
        "path" => path,
        "fields" => [field],
        "details" => %{
          "suggestion" => "Specify which fields to select from this embedded resource",
          "hint" => AshRpc.Profile.default_stale_client_hint()
        }
      }
    end

    test "is requires_field_selection in a typed map" do
      assert %{"success" => false, "errors" => [bare_embedded_error("settingsRows", [])]} ==
               run("catalog_digest", ["totalCount", "settingsRows"])
    end

    test "is requires_field_selection in a tuple" do
      assert %{"success" => false, "errors" => [bare_embedded_error("settings", [])]} ==
               run("catalog_labelled_settings", ["label", "settings"])
    end

    test "is requires_field_selection in a read's tuple attribute" do
      assert %{
               "success" => false,
               "errors" => [
                 bare_embedded_error("labelledSettings.settings", ["labelledSettings"])
               ]
             } == run("list_places", ["id", %{"labelledSettings" => ["settings"]}])
    end

    test "an empty selection is the same as naming it bare" do
      assert %{"success" => false, "errors" => [bare_embedded_error("settingsRows", [])]} ==
               run("catalog_digest", [%{"settingsRows" => []}])

      assert %{"success" => false, "errors" => [bare_embedded_error("settings", [])]} ==
               run("catalog_labelled_settings", [%{"settings" => []}])
    end

    test "with a selection, its attributes are returned" do
      assert %{
               "success" => true,
               "data" => %{"settingsRows" => [%{"themeName" => "dark"}]}
             } == run("catalog_digest", [%{"settingsRows" => ["themeName"]}])
    end
  end

  describe "requires_field_selection on typed values" do
    test "top-level typed return keeps the pathless wire shape" do
      rt = AshRpc.Runtime.new(AshRpc.Test.Profile)

      assert {:error, {:requires_field_selection, :field_constrained_type, []}} =
               AshRpc.RequestedFieldsProcessor.process(rt, AshRpc.Test.Post, :totals, [])

      assert %{"success" => false, "errors" => [%{"fields" => [], "path" => []}]} =
               run("totals", [])
    end

    test "nested typed field reports which field needs a selection" do
      assert %{
               "success" => false,
               "errors" => [
                 %{
                   "type" => "requires_field_selection",
                   "fields" => ["byKind"],
                   "vars" => %{"field" => "byKind"}
                 }
               ]
             } = run("totals", [%{"byKind" => []}])
    end
  end

  describe "custom types" do
    # Palette is a hand-rolled Ash.Type with map storage and declared fields:
    # it is selected by sub-field, like a typed map.
    setup do
      %{rt: AshRpc.Runtime.new(AshRpc.Test.Profile)}
    end

    defp create_project_with_note! do
      ok = fn action, input ->
        assert %{"success" => true, "data" => data} =
                 AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
                   "action" => action,
                   "input" => input,
                   "fields" => ["id"]
                 })

        data["id"]
      end

      id = ok.("create_project", %{"palette" => %{"primary" => "red", "secondary" => "blue"}})
      %{"id" => id, "note_id" => ok.("create_project_note", %{"projectId" => id})}
    end

    test "a bare declared custom-type field is requires_field_selection" do
      assert %{
               "success" => false,
               "errors" => [%{"type" => "requires_field_selection", "fields" => ["palette"]}]
             } = run("list_projects", ["id", "palette"])
    end

    test "selected sub-fields come back under client names" do
      assert %{"success" => true, "data" => data} =
               AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
                 "action" => "create_project",
                 "input" => %{
                   "palette" => %{
                     "primary" => "red",
                     "secondary" => "blue",
                     "accentColor" => "teal"
                   }
                 },
                 "fields" => [%{"palette" => ["primary", "accentColor"]}]
               })

      assert data["palette"] == %{"primary" => "red", "accentColor" => "teal"}
    end

    test "a sub-field selection goes to select and a nested template", %{rt: rt} do
      assert {:ok, {[:id, :palette], [], [:id, {:palette, [:primary]}]}} =
               AshRpc.RequestedFieldsProcessor.process(rt, AshRpc.Test.Project, :read, [
                 "id",
                 %{"palette" => ["primary"]}
               ])
    end

    test "sub-field selection at the top level succeeds" do
      %{"id" => id} = create_project_with_note!()

      assert %{"success" => true, "data" => projects} =
               run("list_projects", ["id", %{"palette" => ["primary", "secondary"]}])

      assert Enum.find(projects, &(&1["id"] == id)) == %{
               "id" => id,
               "palette" => %{"primary" => "red", "secondary" => "blue"}
             }
    end

    test "nesting under a member is rejected as for typed maps" do
      # A map spec is a query envelope, as on Project's typed-struct `stats`.
      assert %{
               "success" => false,
               "errors" => [%{"type" => "unsupported_field_combination", "fields" => ["palette"]}]
             } = run("list_projects", [%{"palette" => %{"primary" => ["invalid"]}}])

      assert %{"success" => false, "errors" => [%{"type" => "invalid_field_selection"}]} =
               run("list_projects", [%{"palette" => [%{"primary" => ["invalid"]}]}])
    end

    test "sub-field selection through relationships succeeds", %{rt: rt} do
      fields = [%{"notes" => ["id", %{"project" => ["id", %{"palette" => ["primary"]}]}]}]

      assert {:ok, _} =
               AshRpc.RequestedFieldsProcessor.process(rt, AshRpc.Test.Project, :read, fields)

      %{"id" => id, "note_id" => note_id} = create_project_with_note!()
      assert %{"success" => true, "data" => projects} = run("list_projects", ["id" | fields])

      assert Enum.find(projects, &(&1["id"] == id))["notes"] == [
               %{"id" => note_id, "project" => %{"id" => id, "palette" => %{"primary" => "red"}}}
             ]
    end

    test "sub-field selection inside a calculation's fields succeeds", %{rt: rt} do
      fields = [
        %{
          "self" => %{
            "args" => %{"prefix" => "x"},
            "fields" => ["id", %{"palette" => ["primary"]}]
          }
        }
      ]

      assert {:ok, _} =
               AshRpc.RequestedFieldsProcessor.process(rt, AshRpc.Test.Project, :read, fields)

      %{"id" => id} = create_project_with_note!()
      assert %{"success" => true, "data" => projects} = run("list_projects", ["id" | fields])

      assert Enum.find(projects, &(&1["id"] == id))["self"] == %{
               "id" => id,
               "palette" => %{"primary" => "red"}
             }
    end

    test "requesting a custom-type field twice is duplicate_field" do
      assert %{
               "success" => false,
               "errors" => [
                 %{
                   "type" => "duplicate_field",
                   "fields" => ["palette"],
                   "path" => [],
                   "vars" => %{"field" => "palette"},
                   "details" => details
                 }
               ]
             } = run("list_projects", [%{"palette" => ["primary"]}, %{"palette" => ["primary"]}])

      refute Map.has_key?(details, "hint")

      assert %{
               "success" => false,
               "errors" => [%{"type" => "duplicate_field", "fields" => ["palette"]}]
             } = run("list_projects", ["palette", "palette"])
    end

    test "an unknown field next to a custom-type field is unknown_field" do
      assert %{
               "success" => false,
               "errors" => [
                 %{
                   "type" => "unknown_field",
                   "fields" => ["nonExistent"],
                   "path" => [],
                   "vars" => %{
                     "field" => "nonExistent"
                   }
                 }
               ]
             } = run("list_projects", ["id", %{"palette" => ["primary"]}, "nonExistent"])
    end
  end

  describe "a nested selection that is not a list" do
    # JSON null, a string or a number where a field list belongs is
    # unsupported_field_combination, as it is for a resource attribute.
    defp shape_error(action, fields) do
      assert %{"success" => false, "errors" => [error]} = run(action, fields)
      Map.take(error, ["type", "fields", "path", "vars"])
    end

    defp unsupported(field, field_type, path \\ []),
      do: %{
        "type" => "unsupported_field_combination",
        "fields" => [field],
        "path" => path,
        "vars" => %{"field" => field, "fieldType" => field_type}
      }

    for {label, value} <- [{"null", nil}, {"a string", "x"}, {"a number", 5}] do
      test "for a union attribute: #{label}" do
        assert shape_error("list_widgets", [%{"content" => unquote(value)}]) ==
                 unsupported("content", "union")
      end

      test "for a typed map field of a typed map: #{label}" do
        assert shape_error("catalog_digest", [%{"results" => unquote(value)}]) ==
                 unsupported("results", "typed value")
      end

      test "for a tuple element: #{label}" do
        assert shape_error("place_labelled_points", [%{"start" => unquote(value)}]) ==
                 unsupported("start", "typed value")
      end
    end

    test "for an array-of-unions attribute" do
      assert shape_error("list_widgets", [%{"blocks" => nil}]) == unsupported("blocks", "union")
    end

    test "for an embedded-resource field of a typed map" do
      assert shape_error("catalog_digest", [%{"settingsRows" => "x"}]) ==
               unsupported("settingsRows", "embedded resource")
    end

    test "for a declared custom type's field" do
      assert shape_error("catalog_string_keyed_palette_box", [%{"palette" => nil}]) ==
               unsupported("palette", "typed value")
    end

    test "for a tuple element named next to others in one map" do
      # Each entry of a multi-key map is checked as its own one-key map.
      assert shape_error("place_labelled_points", [%{"start" => "x", "finish" => ["x"]}]) ==
               unsupported("start", "typed value")

      # A primitive element given a nested selection is rejected as when it
      # is the map's only key.
      assert shape_error("place_labelled_points", [%{"label" => 5, "finish" => ["x"]}]) ==
               shape_error("place_labelled_points", [%{"label" => 5}])

      assert %{"type" => "invalid_field_selection", "path" => ["label"]} =
               shape_error("place_labelled_points", [%{"label" => 5}])
    end

    test "a map is not a field list either, except for a union" do
      assert shape_error("catalog_digest", [%{"results" => %{"nope" => []}}]) ==
               unsupported("results", "typed value")
    end

    test "a union attribute still takes a map of members" do
      assert %{"success" => true} =
               run("list_widgets", ["id", %{"content" => %{"note" => []}}])
    end
  end
end
