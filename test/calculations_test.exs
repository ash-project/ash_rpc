# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.CalculationsTest do
  use ExUnit.Case, async: true

  @profile AshRpc.Test.Profile

  defp ctx, do: %AshRpc.Context{}

  defp run(params), do: AshRpc.run_action(@profile, ctx(), params)

  defp list_posts(fields), do: run(%{"action" => "list_posts", "fields" => fields})

  defp list_projects(fields), do: run(%{"action" => "list_projects", "fields" => fields})

  defp process_project(fields),
    do:
      AshRpc.RequestedFieldsProcessor.process(
        AshRpc.Runtime.new(@profile),
        AshRpc.Test.Project,
        :read,
        fields
      )

  defp parse(params),
    do: AshRpc.Pipeline.parse_request(AshRpc.Runtime.new(@profile), ctx(), params)

  defp single_error(%{"success" => false, "errors" => [error]}), do: error

  # One author with one post titled "Hello world" (view_count 3).
  defp seed_post do
    name = "Ada-#{System.unique_integer([:positive])}"
    author = Ash.create!(AshRpc.Test.Author, %{name: name})

    post =
      Ash.create!(AshRpc.Test.Post, %{
        title: "Hello world",
        view_count: 3,
        author_id: author.id
      })

    %{author: author, post: post}
  end

  describe "selecting calculations" do
    setup do
      seed_post()
    end

    test "a calculation without arguments is selected by name", %{post: post} do
      assert %{"success" => true, "data" => [row]} = list_posts(["id", "titleLength"])
      assert row == %{"id" => post.id, "titleLength" => 11}
    end

    test "a scalar calculation with arguments takes args only" do
      assert %{"success" => true, "data" => [row]} =
               list_posts([%{"excerpt" => %{"args" => %{"length" => 5}}}])

      assert row == %{"excerpt" => "Hello"}
    end

    test "a typed-map calculation takes args and fields; unselected keys are absent" do
      assert %{"success" => true, "data" => [row]} =
               list_posts([
                 %{"scoredStats" => %{"args" => %{"boost" => 2}, "fields" => ["wordCount1"]}}
               ])

      # `view_count` 3 + boost 2; isFeatured not selected, so not emitted
      assert row == %{"scoredStats" => %{"wordCount1" => 5}}
    end

    test "a resource-returning calculation nests relationships", %{author: author} do
      assert %{"success" => true, "data" => [row]} =
               list_posts(["title", %{"selfPost" => ["title", %{"author" => ["name"]}]}])

      # Load-through of {self_post, {%{}, [:title, author: [:name]]}} on ETS
      assert row == %{
               "title" => "Hello world",
               "selfPost" => %{"title" => "Hello world", "author" => %{"name" => author.name}}
             }
    end

    test "calculations mix with attributes, relationships and nested calculations", %{
      author: author,
      post: post
    } do
      assert %{"success" => true, "data" => [row]} =
               list_posts([
                 "id",
                 "title",
                 "titleLength",
                 %{"excerpt" => %{"args" => %{"length" => 5}}},
                 %{"author" => ["name", "isProlific"]}
               ])

      assert row == %{
               "id" => post.id,
               "title" => "Hello world",
               "titleLength" => 11,
               "excerpt" => "Hello",
               "author" => %{"name" => author.name, "isProlific" => false}
             }
    end
  end

  describe "requires_field_selection" do
    test "a complex calculation requested as a bare name" do
      assert %{"type" => "requires_field_selection", "fields" => ["selfPost"], "path" => []} =
               single_error(list_posts(["id", "selfPost"]))
    end

    test "a complex calculation with args but missing or empty fields" do
      missing = %{"scoredStats" => %{"args" => %{"boost" => 1}}}
      empty = %{"scoredStats" => %{"args" => %{"boost" => 1}, "fields" => []}}

      for selection <- [missing, empty] do
        assert %{"type" => "requires_field_selection", "fields" => ["scoredStats"]} =
                 single_error(list_posts([selection]))
      end
    end
  end

  describe "invalid_calculation_args" do
    test "args on a calculation that takes none" do
      assert %{"type" => "invalid_calculation_args", "fields" => ["titleLength"]} =
               single_error(list_posts([%{"titleLength" => %{"args" => %{}}}]))
    end

    test "missing args on a calculation that takes arguments" do
      assert %{"type" => "invalid_calculation_args", "fields" => ["scoredStats"]} =
               single_error(list_posts([%{"scoredStats" => %{"fields" => ["wordCount1"]}}]))
    end

    test "an args key the calculation doesn't define is invalid_calculation_args" do
      # Checked before Ash builds the load, whether or not the key names an
      # existing atom.
      unknown_key = "no_such_arg_#{System.unique_integer([:positive])}"

      for key <- ["title", unknown_key] do
        assert {:error, {:invalid_calculation_args, :excerpt, []}} =
                 parse(%{
                   "action" => "list_posts",
                   "fields" => [%{"excerpt" => %{"args" => %{"length" => 3, key => 1}}}]
                 })

        assert %{"type" => "invalid_calculation_args", "fields" => ["excerpt"]} =
                 single_error(list_posts([%{"excerpt" => %{"args" => %{key => 1}}}]))
      end
    end

    test "args that are not a map are invalid_calculation_args" do
      for args <- [[1], "x", 5] do
        assert {:error, {:invalid_calculation_args, :excerpt, []}} =
                 parse(%{
                   "action" => "list_posts",
                   "fields" => [%{"excerpt" => %{"args" => args}}]
                 })

        assert %{
                 "type" => "invalid_calculation_args",
                 "fields" => ["excerpt"],
                 "vars" => %{"field" => "excerpt"},
                 "path" => []
               } = single_error(list_posts([%{"excerpt" => %{"args" => args}}]))
      end
    end
  end

  # Ash.Error.Query.InvalidCalculationArgument: a value Ash rejects for a
  # calculation argument, or a missing required one.
  describe "invalid_calculation_argument" do
    test "a value Ash can't cast" do
      assert single_error(list_posts([%{"excerpt" => %{"args" => %{"length" => "abc"}}}])) ==
               %{
                 "type" => "invalid_calculation_argument",
                 "message" => "is invalid",
                 "shortMessage" => "Invalid calculation argument",
                 "vars" => %{"field" => "length"},
                 "fields" => ["length"],
                 "path" => ["excerpt", "args"]
               }
    end

    test "a missing required argument" do
      assert %{
               "type" => "invalid_calculation_argument",
               "message" => "is required",
               "fields" => ["length"],
               "path" => ["excerpt", "args"]
             } = single_error(list_posts([%{"excerpt" => %{"args" => %{"omissionText" => "x"}}}]))
    end

    test "a multi-word argument takes its client name" do
      args = %{"length" => 3, "omissionText" => %{"a" => 1}}

      assert %{
               "type" => "invalid_calculation_argument",
               "fields" => ["omissionText"],
               "vars" => %{"field" => "omissionText"},
               "path" => ["excerpt", "args"]
             } = single_error(list_posts([%{"excerpt" => %{"args" => args}}]))
    end

    test "a calculation with a typed return" do
      selection = %{"scoredStats" => %{"args" => %{"boost" => "x"}, "fields" => ["wordCount1"]}}

      assert %{
               "type" => "invalid_calculation_argument",
               "fields" => ["boost"],
               "path" => ["scoredStats", "args"]
             } = single_error(list_posts([selection]))
    end

    test "a calculation through a relationship" do
      fields = ["id", %{"post" => [%{"excerpt" => %{"args" => %{"length" => "abc"}}}]}]

      assert %{
               "type" => "invalid_calculation_argument",
               "fields" => ["length"],
               "path" => ["post", "excerpt", "args"]
             } = single_error(run(%{"action" => "list_comments", "fields" => fields}))
    end

    test "a calculation input in a filter" do
      for {filter, field, arg} <- [
            {%{"excerpt" => %{"input" => %{"length" => "x"}, "eq" => "a"}}, "excerpt", "length"},
            {%{"echoStats" => %{"eq" => %{}}}, "echoStats", "probe"}
          ] do
        assert %{
                 "type" => "invalid_calculation_argument",
                 "fields" => [^arg],
                 "path" => ["filter", ^field, "input"]
               } =
                 single_error(
                   run(%{"action" => "list_posts", "fields" => ["id"], "filter" => filter})
                 )
      end
    end
  end

  test "calculation_requires_args: a calculation with arguments requested as a bare name" do
    params = %{"action" => "list_posts", "fields" => ["id", "excerpt"]}

    assert {:error, {:calculation_requires_args, :excerpt, []}} = parse(params)

    # The wire type for this tuple is invalid_field_format (see ErrorBuilder).
    assert %{
             "type" => "invalid_field_format",
             "fields" => ["excerpt"],
             "vars" => %{"field" => "excerpt"}
           } = single_error(run(params))
  end

  test "calculation_requires_args suggests the calculation's client name" do
    assert %{
             "type" => "invalid_field_format",
             "details" => %{
               "suggestion" =>
                 "Provide arguments in the format: {\"scoredStats\": {\"args\": {...}}}"
             }
           } = single_error(list_posts(["scoredStats"]))
  end

  test "invalid_field_selection: a fields key on a scalar calculation" do
    selection = %{"excerpt" => %{"args" => %{"length" => 3}, "fields" => []}}

    assert %{"type" => "invalid_field_selection", "fields" => ["excerpt"]} =
             single_error(list_posts([selection]))
  end

  test "field_does_not_support_nesting: nested fields on a scalar calculation" do
    assert %{
             "type" => "field_does_not_support_nesting",
             "fields" => ["titleLength"],
             "path" => []
           } = single_error(list_posts([%{"titleLength" => ["x"]}]))
  end

  describe "unknown_field" do
    test "an unknown calculation name" do
      selection = %{"nonExistentCalc" => %{"args" => %{}, "fields" => ["id"]}}

      assert %{"type" => "unknown_field", "fields" => ["nonExistentCalc"]} =
               single_error(list_posts([selection]))
    end

    test "an unknown field inside a calculation's selection" do
      assert %{
               "type" => "unknown_field",
               "fields" => ["selfPost.nope"],
               "path" => ["selfPost"]
             } = single_error(list_posts([%{"selfPost" => ["nope"]}]))

      selection = %{"scoredStats" => %{"args" => %{"boost" => 1}, "fields" => ["nope"]}}

      # PostStats has field-name overrides, so it is a typed struct
      # (unknown_field with kind "field constrained"), not a plain typed map.
      assert %{
               "type" => "unknown_field",
               "fields" => ["scoredStats.nope"],
               "path" => ["scoredStats"],
               "vars" => %{"kind" => "field constrained"}
             } = single_error(list_posts([selection]))
    end
  end

  # A typed map without field-name overrides reports unknown_map_field. Field
  # selection dispatches on the return type, so the `totals` action's typed-map
  # return exercises the same branch a map-returning calculation would.
  test "unknown_map_field: an unknown key in a typed-map return" do
    assert %{
             "type" => "unknown_map_field",
             "fields" => ["nope"],
             "path" => []
           } = single_error(run(%{"action" => "totals", "fields" => ["nope"]}))
  end

  test "unknown_map_field: an unknown key with a nested selection in a typed-map return" do
    assert %{
             "type" => "unknown_map_field",
             "fields" => ["nope"],
             "path" => []
           } = single_error(run(%{"action" => "totals", "fields" => [%{"nope" => ["x"]}]}))
  end

  test "duplicate_field: the same calculation requested twice with different args" do
    params = %{
      "action" => "list_posts",
      "fields" => [
        %{"excerpt" => %{"args" => %{"length" => 1}}},
        %{"excerpt" => %{"args" => %{"length" => 2}}}
      ]
    }

    assert {:error, {:duplicate_field, :excerpt, []}} = parse(params)

    assert %{"type" => "duplicate_field", "fields" => ["excerpt"]} =
             single_error(run(params))
  end

  describe "union calculation with an embedded member" do
    setup do
      post = Ash.create!(AshRpc.Test.Post, %{title: "p"})
      Ash.create!(AshRpc.Test.Comment, %{body: "b", post_id: post.id})
      :ok
    end

    test "a member's attributes are selected" do
      assert %{"success" => true, "data" => [row]} =
               run(%{
                 "action" => "list_comments",
                 "fields" => [%{"attachmentEcho" => %{"file" => ["url"]}}]
               })

      assert row == %{"attachmentEcho" => %{"file" => %{"url" => "a.txt"}}}
    end

    # Ash loads through a union value, as through a resource.
    test "a member's calculation is loaded" do
      assert %{"success" => true, "data" => [row]} =
               run(%{
                 "action" => "list_comments",
                 "fields" => [%{"attachmentEcho" => %{"file" => ["url", "label"]}}]
               })

      assert row == %{
               "attachmentEcho" => %{"file" => %{"url" => "a.txt", "label" => "file:a.txt"}}
             }
    end
  end

  describe "typed-map calculation with an array of embedded rows" do
    setup do
      %{project: Ash.create!(AshRpc.Test.Project, %{})}
    end

    # Ash can't load through a typed map, so a calculation selected in a row
    # would be missing from the result. The error names the typed value's
    # field holding it.
    test "a calculation of a row is invalid_field_selection, with or without args" do
      for {field, selection} <- [
            {"report", %{"report" => [%{"rows" => ["category", "displayCategory"]}]}},
            {"reportFor",
             %{"reportFor" => %{"args" => %{}, "fields" => [%{"rows" => ["displayCategory"]}]}}}
          ] do
        assert %{"success" => false, "errors" => [error]} = list_projects([selection])

        assert error == %{
                 "type" => "invalid_field_selection",
                 "message" => "Cannot load calculations of the value of %{fieldType} %{field}",
                 "shortMessage" => "Invalid field selection",
                 "vars" => %{"field" => "#{field}.rows", "fieldType" => "typed value"},
                 "path" => [field],
                 "fields" => ["#{field}.rows"],
                 "details" => %{"suggestion" => "Select only attributes of its value"}
               }
      end
    end

    test "attributes of a row through a calculation with args are selected", %{
      project: project
    } do
      assert %{"success" => true, "data" => [row]} =
               list_projects([
                 "id",
                 %{"reportFor" => %{"args" => %{}, "fields" => [%{"rows" => ["category"]}]}}
               ])

      assert row == %{
               "id" => project.id,
               "reportFor" => %{"rows" => [%{"category" => "work"}, %{"category" => "personal"}]}
             }
    end

    test "a nested selection on the rows returns only the requested row fields", %{
      project: project
    } do
      assert %{"success" => true, "data" => [row]} =
               list_projects([
                 "id",
                 %{"report" => ["total", %{"rows" => ["category", "priorityScore"]}]}
               ])

      assert row == %{
               "id" => project.id,
               "report" => %{
                 "total" => 2,
                 "rows" => [
                   %{"category" => "work", "priorityScore" => 80},
                   %{"category" => "personal", "priorityScore" => 20}
                 ]
               }
             }
    end

    test "a plain string selection of the rows is accepted" do
      assert %{"success" => true, "data" => [row]} =
               list_projects([%{"report" => ["total", "rows"]}])

      # The rows come back whole: every public attribute (the nested
      # `detail` too), the private `internal_notes` left out, and the
      # embedded type's unloaded calculations as nil.
      blank = %{
        "adjustedPriority" => nil,
        "deadline" => nil,
        "detail" => nil,
        "displayCategory" => nil,
        "infoType" => nil,
        "isUrgent" => nil,
        "status" => nil
      }

      assert row == %{
               "report" => %{
                 "total" => 2,
                 "rows" => [
                   Map.merge(blank, %{"category" => "work", "priorityScore" => 80}),
                   Map.merge(blank, %{
                     "category" => "personal",
                     "priorityScore" => 20,
                     "detail" => %{"note" => "n", "level" => 1}
                   })
                 ]
               }
             }
    end
  end

  describe "no-argument typed-struct calculation" do
    setup do
      %{project: Ash.create!(AshRpc.Test.Project, %{})}
    end

    test "selected fields only", %{project: project} do
      assert %{"success" => true, "data" => [row]} =
               list_projects(["id", %{"summary" => ["viewCount", "editCount"]}])

      assert row == %{"id" => project.id, "summary" => %{"viewCount" => 42, "editCount" => 7}}
    end

    test "a nested typed-map field takes its own selection" do
      assert %{"success" => true, "data" => [row]} =
               list_projects([%{"summary" => ["viewCount", %{"metrics" => ["focusSeconds"]}]}])

      assert row == %{"summary" => %{"viewCount" => 42, "metrics" => %{"focusSeconds" => 900}}}
    end

    test "every field, including a renamed one" do
      assert %{"success" => true, "data" => [row]} =
               list_projects([
                 %{
                   "summary" => [
                     "viewCount",
                     "editCount",
                     "allDone",
                     %{"metrics" => ["focusSeconds", "efficiency"]}
                   ]
                 }
               ])

      assert row == %{
               "summary" => %{
                 "viewCount" => 42,
                 "editCount" => 7,
                 "allDone" => false,
                 "metrics" => %{"focusSeconds" => 900, "efficiency" => 0.85}
               }
             }
    end

    test "selection is a bare name to load and a field list in the template" do
      assert {:ok, {[], [:summary], [{:summary, [:view_count, :edit_count]}]}} =
               process_project([%{summary: [:view_count, :edit_count]}])

      assert {:ok, {[], [:summary], [{:summary, [{:metrics, [:focus_seconds, :efficiency]}]}]}} =
               process_project([%{summary: [%{metrics: [:focus_seconds, :efficiency]}]}])
    end

    test "a bare name is requires_field_selection" do
      assert {:error, {:requires_field_selection, :calculation_complex, :summary, []}} =
               process_project([:summary])

      assert %{"type" => "requires_field_selection", "fields" => ["summary"], "path" => []} =
               single_error(list_projects(["id", "summary"]))
    end

    test "an unknown field is unknown_field" do
      assert %{
               "type" => "unknown_field",
               "fields" => ["summary.nonExistentField"],
               "path" => ["summary"]
             } = single_error(list_projects([%{"summary" => ["viewCount", "nonExistentField"]}]))
    end

    test "an unknown field inside the nested typed map is unknown_map_field" do
      assert %{
               "type" => "unknown_map_field",
               "fields" => ["summary.metrics.invalidField"],
               "path" => ["summary", "metrics"]
             } =
               single_error(
                 list_projects([
                   %{"summary" => [%{"metrics" => ["focusSeconds", "invalidField"]}]}
                 ])
               )
    end
  end

  describe "resource calculation with arguments" do
    test "args and fields return the record's fields, an atom attribute as a string" do
      project = Ash.create!(AshRpc.Test.Project, %{priority: :medium, due_date: ~D[2030-01-01]})

      assert %{"success" => true, "data" => data} =
               run(%{
                 "action" => "get_project",
                 "fields" => [
                   "id",
                   %{
                     "self" => %{
                       "args" => %{"prefix" => "p"},
                       "fields" => ["id", "priority", "dueDate"]
                     }
                   },
                   %{"summary" => ["viewCount"]}
                 ]
               })

      assert data == %{
               "id" => project.id,
               "self" => %{"id" => project.id, "priority" => "medium", "dueDate" => "2030-01-01"},
               "summary" => %{"viewCount" => 42}
             }
    end

    test "relationships inside the fields are loaded on the calculated record, two levels down" do
      project = Ash.create!(AshRpc.Test.Project, %{priority: :medium})
      Ash.create!(AshRpc.Test.ProjectNote, %{body: "first", project_id: project.id})

      self_fields = %{
        "args" => %{"prefix" => "p"},
        "fields" => ["id", %{"notes" => ["body", %{"project" => ["id"]}]}]
      }

      assert run(%{"action" => "get_project", "fields" => [%{"self" => self_fields}]}) == %{
               "success" => true,
               "data" => %{
                 "self" => %{
                   "id" => project.id,
                   "notes" => [%{"body" => "first", "project" => %{"id" => project.id}}]
                 }
               }
             }

      assert process_project([
               %{
                 self: %{
                   args: %{prefix: "p"},
                   fields: [:id, %{notes: [:body, %{project: [:id]}]}]
                 }
               }
             ]) ==
               {:ok,
                {[], [{:self, {%{prefix: "p"}, [:id, {:notes, [:body, {:project, [:id]}]}]}}],
                 [self: [:id, notes: [:body, project: [:id]]]]}}
    end

    test "fields of only relationships, or only calculations, select just those" do
      project = Ash.create!(AshRpc.Test.Project, %{due_date: ~D[2020-01-01]})
      Ash.create!(AshRpc.Test.ProjectNote, %{body: "only", project_id: project.id})

      get_self = fn fields ->
        run(%{
          "action" => "get_project",
          "fields" => [%{"self" => %{"args" => %{"prefix" => "p"}, "fields" => fields}}]
        })
      end

      assert get_self.([%{"notes" => ["body"]}]) == %{
               "success" => true,
               "data" => %{"self" => %{"notes" => [%{"body" => "only"}]}}
             }

      today = Date.utc_today()

      assert %{"success" => true, "data" => %{"self" => self}} =
               get_self.(["isLate", "daysLeft"])

      after_today = Date.utc_today()

      # The request may straddle midnight, so either day's count is accepted.
      assert self["daysLeft"] in [
               Date.diff(~D[2020-01-01], today),
               Date.diff(~D[2020-01-01], after_today)
             ]

      assert Map.delete(self, "daysLeft") == %{"isLate" => true}
    end

    test "boolean and untyped-map arguments reach the load as sent" do
      project = Ash.create!(AshRpc.Test.Project, %{priority: :medium})

      params = %{
        "action" => "get_project",
        "fields" => [
          %{
            "self" => %{
              "args" => %{"prefix" => "p", "enabled" => true, "data" => %{"nested" => "value"}},
              "fields" => ["id"]
            }
          }
        ]
      }

      assert {:ok, %AshRpc.Request{load: load}} = parse(params)

      assert load == [
               {:self, {%{prefix: "p", enabled: true, data: %{"nested" => "value"}}, [:id]}}
             ]

      assert run(params) == %{"success" => true, "data" => %{"self" => %{"id" => project.id}}}
    end

    test "args and fields split into a load with args and a template of fields" do
      assert {:ok,
              {[], [{:self, {%{prefix: "p"}, [:id, :priority]}}], [{:self, [:id, :priority]}]}} =
               process_project([%{self: %{args: %{prefix: "p"}, fields: [:id, :priority]}}])
    end
  end

  describe "union calculation with a resource-struct member" do
    # `featured` is a no-arg calc whose union type has one `:struct` member,
    # `post`; it is selected with `args: %{}` plus a member field selection.
    @featured %{"featured" => %{"args" => %{}, "fields" => [%{"post" => ["id", "title"]}]}}

    defp seed_widget(title) do
      post = Ash.create!(AshRpc.Test.Post, %{title: title})
      widget = Ash.create!(AshRpc.Test.Widget, %{post_id: post.id})
      %{post: post, widget: widget}
    end

    test "a get selects the member's fields through the calculation" do
      %{post: post, widget: widget} = seed_widget("featured")

      assert run(%{"action" => "get_widget", "fields" => ["id", @featured]}) == %{
               "success" => true,
               "data" => %{
                 "id" => widget.id,
                 "featured" => %{"post" => %{"id" => post.id, "title" => "featured"}}
               }
             }
    end

    test "a list selects the member's fields for every record" do
      %{post: first, widget: first_widget} = seed_widget("first")
      %{post: second, widget: second_widget} = seed_widget("second")

      assert %{"success" => true, "data" => data} =
               run(%{"action" => "list_widgets", "fields" => ["id", @featured]})

      assert Enum.sort_by(data, & &1["featured"]["post"]["title"]) == [
               %{
                 "id" => first_widget.id,
                 "featured" => %{"post" => %{"id" => first.id, "title" => "first"}}
               },
               %{
                 "id" => second_widget.id,
                 "featured" => %{"post" => %{"id" => second.id, "title" => "second"}}
               }
             ]
    end

    test "the calculation is absent when not requested" do
      %{widget: widget} = seed_widget("hidden")

      assert run(%{"action" => "list_widgets", "fields" => ["id"]}) == %{
               "success" => true,
               "data" => [%{"id" => widget.id}]
             }
    end
  end

  test "calc args resolve by client name and reject other casings" do
    Ash.create!(AshRpc.Test.Post, %{title: "Hello world"})

    assert %{"success" => true, "data" => [%{"excerpt" => "He~"}]} =
             list_posts([%{"excerpt" => %{"args" => %{"length" => 2, "omissionText" => "~"}}}])

    assert %{"success" => false, "errors" => [%{"type" => "invalid_calculation_args"}]} =
             list_posts([%{"excerpt" => %{"args" => %{"length" => 2, "omission_text" => "~"}}}])
  end

  test "an explicit nil for an optional argument is accepted and reaches the load" do
    Ash.create!(AshRpc.Test.Post, %{title: "Hello world"})

    fields = [%{"excerpt" => %{"args" => %{"length" => 2, "omissionText" => nil}}}]

    assert {:ok, {[], [excerpt: %{length: 2, omission_text: nil}], [:excerpt]}} =
             AshRpc.RequestedFieldsProcessor.process(
               AshRpc.Runtime.new(@profile),
               AshRpc.Test.Post,
               :read,
               fields
             )

    assert %{"success" => true, "data" => [%{"excerpt" => "He"}]} = list_posts(fields)
  end

  describe "structured calculation arguments" do
    setup do
      seed_post()
    end

    test "a typed-map argument value takes internal names" do
      assert %{"success" => true, "data" => [row]} =
               list_posts([
                 %{
                   "echoStats" => %{
                     "args" => %{"probe" => %{"wordCount1" => 3, "isFeatured" => true}},
                     "fields" => ["wordCount1", "isFeatured"]
                   }
                 }
               ])

      assert row == %{"echoStats" => %{"wordCount1" => 3, "isFeatured" => true}}
    end

    test "each key of an argument value that is not a client name is unknown_input" do
      hint = AshRpc.Profile.default_stale_client_hint()

      assert %{"success" => false, "errors" => errors} =
               list_posts([
                 %{
                   "echoStats" => %{
                     "args" => %{"probe" => %{"bogus" => 3, "word_count_1" => 2}},
                     "fields" => ["wordCount1"]
                   }
                 }
               ])

      assert Enum.sort_by(errors, & &1["fields"]) == [
               %{
                 "type" => "unknown_input",
                 "message" => "Unknown input %{field}",
                 "shortMessage" => "Unknown input",
                 "vars" => %{"field" => "bogus"},
                 "fields" => ["bogus"],
                 "path" => ["echoStats", "args", "probe"],
                 "details" => %{"hint" => hint}
               },
               %{
                 "type" => "unknown_input",
                 "message" => "Unknown input %{field}",
                 "shortMessage" => "Unknown input",
                 "vars" => %{"field" => "word_count_1"},
                 "fields" => ["word_count_1"],
                 "path" => ["echoStats", "args", "probe"],
                 "details" => %{"hint" => hint}
               }
             ]
    end

    test "the path runs through relationships to the calculation" do
      assert %{"success" => false, "errors" => [error]} =
               run(%{
                 "action" => "list_authors",
                 "fields" => [
                   %{
                     "posts" => [
                       %{
                         "echoStats" => %{
                           "args" => %{"probe" => %{"isFeatured" => true, "bogus" => 1}},
                           "fields" => ["isFeatured"]
                         }
                       }
                     ]
                   }
                 ]
               })

      assert %{
               "type" => "unknown_input",
               "fields" => ["bogus"],
               "path" => ["posts", "echoStats", "args", "probe"]
             } = error
    end
  end
end
