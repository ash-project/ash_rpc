# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.ErrorProtocolTest do
  use ExUnit.Case, async: true

  alias AshRpc.{Errors, Runtime}

  test "a Required message names the field type Ash gives" do
    for {type, message} <- [
          attribute: "attribute %{field} is required",
          argument: "argument %{field} is required",
          relationship: "relationship %{field} is required"
        ] do
      assert %{message: ^message} =
               AshRpc.Error.to_error(%Ash.Error.Changes.Required{field: :author, type: type})
    end
  end

  test "changeset and query Required share one impl" do
    expected = %{
      message: "%{field} is required",
      short_message: "Required field",
      type: "required",
      vars: %{field: :title},
      fields: [:title],
      path: []
    }

    assert AshRpc.Error.to_error(Ash.Error.Changes.Required.exception(field: :title)) == expected
    assert AshRpc.Error.to_error(Ash.Error.Query.Required.exception(field: :title)) == expected
  end

  test "changeset, query and action InvalidArgument share one impl" do
    expected = %{
      message: "is bad",
      short_message: "Invalid argument",
      type: "invalid_argument",
      vars: %{field: :title},
      fields: [:title],
      path: [],
      without_details: nil
    }

    for module <- [
          Ash.Error.Changes.InvalidArgument,
          Ash.Error.Query.InvalidArgument,
          Ash.Error.Action.InvalidArgument
        ] do
      assert AshRpc.Error.to_error(module.exception(field: :title, message: "is bad")) == expected
    end
  end

  test "Ash.Error.to_error_class/1 is idempotent, so converting once is enough" do
    not_found = Ash.Error.Query.NotFound.exception(resource: AshRpc.Test.Post)

    for error <- [
          not_found,
          Ash.Error.Invalid.exception(errors: [not_found]),
          [not_found, Ash.Error.Changes.Required.exception(field: :title)],
          Reactor.Error.Invalid.RunStepError.exception(error: not_found, step: :step),
          %{some: :map}
        ] do
      once = Ash.Error.to_error_class(error)
      assert Ash.Error.to_error_class(once) == once
    end
  end

  defmodule RaisingError do
    use Splode.Error, fields: [], class: :invalid
    def message(_), do: "raising"
  end

  defmodule RaisingStruct do
    defstruct [:errors]
  end

  defimpl AshRpc.Error, for: RaisingError do
    def to_error(_), do: raise("impl failed")
  end

  defimpl AshRpc.Error, for: RaisingStruct do
    def to_error(_), do: raise("impl failed")
  end

  describe "a raising AshRpc.Error impl" do
    @tag :capture_log
    test "falls back to a generic error that keeps the exception's path" do
      error = RaisingError.exception(path: [:post, :title])

      assert [%{type: "error", message: "something went wrong", path: ["post", "title"]}] =
               Errors.to_errors(Runtime.new(AshRpc.Test.Profile), error)
    end
  end

  @tag :capture_log
  test "non-exception structs are wrapped as unknown errors and never reach an impl" do
    assert [%{type: "internal_error", path: []}] =
             Errors.to_errors(Runtime.new(AshRpc.Test.Profile), %RaisingStruct{errors: nil})
  end

  describe "impl shapes" do
    test "InvalidChanges keeps its fields, vars and path" do
      error = %Ash.Error.Changes.InvalidChanges{
        fields: [:field1, :field2],
        vars: [key: "value"],
        path: [:data, :attributes]
      }

      assert AshRpc.Error.to_error(error) == %{
               message: "field1, field2: invalid",
               short_message: "Invalid changes",
               type: "invalid_changes",
               vars: %{key: "value"},
               fields: [:field1, :field2],
               path: [:data, :attributes],
               without_details: %{
                 message: "%{field} is invalid",
                 vars: %{key: "value", field: :field1}
               }
             }
    end

    test "NoSuchInput is unknown_input naming the input as sent, with no path" do
      error =
        Ash.Error.Invalid.NoSuchInput.exception(
          resource: AshRpc.Test.Post,
          action: :set_viewed,
          input: "auditNote",
          inputs: [:is_viewed?],
          path: [0]
        )

      assert AshRpc.Error.to_error(error) == %{
               message: "Unknown input %{field}",
               short_message: "Unknown input",
               type: "unknown_input",
               vars: %{field: "auditNote"},
               fields: ["auditNote"],
               path: []
             }
    end

    test "NotFound has no fields" do
      error = %Ash.Error.Query.NotFound{vars: [], resource: AshRpc.Test.Post}

      assert AshRpc.Error.to_error(error) == %{
               message: "record not found",
               short_message: "Not found",
               type: "not_found",
               vars: %{},
               fields: [],
               path: [],
               without_details: %{message: "Not found"}
             }
    end

    test "Required keeps the error's path" do
      error = %Ash.Error.Changes.Required{field: :email, vars: [], path: [:author, :profile]}

      assert %{path: [:author, :profile], fields: [:email]} = AshRpc.Error.to_error(error)
    end

    test "InvalidAttribute names its field and defaults the path to []" do
      assert AshRpc.Error.to_error(%Ash.Error.Changes.InvalidAttribute{field: :age, vars: []}) ==
               %{
                 message: "Invalid value provided for age.\n",
                 short_message: "Invalid attribute",
                 type: "invalid_attribute",
                 vars: %{field: :age},
                 fields: [:age],
                 path: [],
                 without_details: %{message: "%{field} is invalid"}
               }
    end

    test "InvalidAttribute prefers its own message and keeps its path" do
      error =
        Ash.Error.Changes.InvalidAttribute.exception(
          field: :age,
          message: "must be positive",
          path: [:profile]
        )

      assert %{message: "must be positive", path: [:profile], fields: [:age]} =
               AshRpc.Error.to_error(error)
    end

    test "TenantRequired has a fixed message that doesn't name the resource" do
      error = Ash.Error.Invalid.TenantRequired.exception(resource: AshRpc.Test.Post)

      assert AshRpc.Error.to_error(error) == %{
               message: "Tenant required",
               short_message: "Tenant required",
               type: "tenant_required",
               vars: %{},
               fields: [],
               path: []
             }
    end

    test "InvalidChanges for a changeset without a tenant is TenantRequired" do
      error =
        Ash.Error.Changes.InvalidChanges.exception(
          message: "AshRpc.Test.Note changesets require a tenant to be specified",
          path: [:note]
        )

      assert AshRpc.Error.to_error(error) == %{
               message: "Tenant required",
               short_message: "Tenant required",
               type: "tenant_required",
               vars: %{},
               fields: [],
               path: [:note]
             }
    end

    test "InvalidChanges that only ends like the tenant message keeps its message" do
      message = "Archived changesets require a tenant to be specified"

      error =
        Ash.Error.Changes.InvalidChanges.exception(message: "Old drafts: " <> message)

      assert %{type: "invalid_changes", message: "Old drafts: " <> ^message} =
               AshRpc.Error.to_error(error)
    end

    test "ForbiddenField has a fixed message naming the field by its client name" do
      error =
        Ash.Error.Forbidden.ForbiddenField.exception(
          resource: AshRpc.Test.Author,
          field: :is_active?
        )

      assert Errors.to_errors(
               Runtime.new(AshRpc.Test.Profile),
               error,
               nil,
               AshRpc.Test.Author
             ) == [
               %{
                 message: "Forbidden field %{field}",
                 short_message: "Forbidden field",
                 type: "forbidden_field",
                 vars: %{field: "isActive"},
                 fields: ["isActive"],
                 path: []
               }
             ]
    end

    test "a Policy error built without facts is still a static forbidden" do
      assert AshRpc.Error.to_error(%Ash.Error.Forbidden.Policy{vars: []}) == %{
               message: "forbidden",
               short_message: "Forbidden",
               type: "forbidden",
               vars: %{},
               fields: [],
               path: []
             }
    end
  end

  describe "built-in impls" do
    # Every impl compiled from lib/, found on the code path because test
    # builds don't consolidate protocols. A new impl is covered without
    # being listed here.
    defp built_in_impls do
      AshRpc.Error
      |> Protocol.extract_impls(:code.get_path())
      |> Enum.filter(fn for_module ->
        impl = Module.concat(AshRpc.Error, for_module)
        source = impl.module_info(:compile)[:source] |> to_string()
        String.contains?(source, "/lib/ash_rpc/")
      end)
    end

    # Every field an impl could read, set to values that would show up in an
    # inspected message: a resource module, field names, a primary key.
    @populated %{
      resource: AshRpc.Test.Post,
      field: :title,
      fields: [:title],
      input: :title,
      inputs: [:title],
      action: :create,
      key: :title,
      value: "abc",
      primary_key: %{id: 1},
      page: [limit: 1],
      calculation: :title_upper,
      error: "boom"
    }

    test "the list of impls is found" do
      impls = built_in_impls()

      assert Ash.Error.Invalid.TenantRequired in impls
      assert Ash.Error.Forbidden.ForbiddenField in impls
      assert length(impls) >= 20
    end

    @tag :capture_log
    test "no message, short message or var names a module" do
      for for_module <- built_in_impls() do
        exception = struct(for_module, @populated)
        error = AshRpc.Error.to_error(exception)
        shown = inspect({error.message, error.short_message, error.vars})

        refute shown =~ "AshRpc.Test.Post",
               "#{inspect(for_module)}'s error names the resource: #{shown}"

        refute shown =~ "Elixir.", "#{inspect(for_module)}'s error names a module: #{shown}"
      end
    end
  end

  describe "unwrapping" do
    test "an error class unwraps to its inner errors" do
      inner = %Ash.Error.Changes.Required{field: :title}

      assert Errors.unwrap_errors(%Ash.Error.Invalid{errors: [inner]}) == [inner]
    end

    test "nested error classes unwrap to the innermost error" do
      innermost = %Ash.Error.Changes.Required{field: :title}
      outer = %Ash.Error.Forbidden{errors: [%Ash.Error.Invalid{errors: [innermost]}]}

      assert Errors.unwrap_errors(outer) == [innermost]
    end

    test "a list of error classes unwraps to every inner error in order" do
      required = %Ash.Error.Changes.Required{field: :title}
      invalid = %Ash.Error.Changes.InvalidAttribute{field: :age}
      not_found = %Ash.Error.Query.NotFound{}

      assert Errors.unwrap_errors([
               %Ash.Error.Invalid{errors: [required, invalid]},
               not_found
             ]) == [required, invalid, not_found]
    end

    test "an error nested in Ash.Error.Invalid takes its own path, not the wrapper's" do
      wrapped = %Ash.Error.Invalid{
        class: :invalid,
        errors: [%Ash.Error.Changes.InvalidAttribute{field: :title, message: "is invalid"}],
        path: [:data, :attributes]
      }

      assert Errors.to_errors(Runtime.new(AshRpc.Test.Profile), wrapped) == [
               %{
                 message: "is invalid",
                 short_message: "Invalid attribute",
                 type: "invalid_attribute",
                 vars: %{field: "title"},
                 fields: ["title"],
                 path: []
               }
             ]
    end

    test "a RunStepError wrapping an error class is built from the inner error" do
      inner =
        Ash.Error.Changes.InvalidChanges.exception(message: "wrapped error")
        |> Ash.Error.to_error_class()

      error =
        Reactor.Error.Invalid.RunStepError.exception(
          error: inner,
          step: %Reactor.Step{name: :test_step}
        )

      assert AshRpc.ErrorBuilder.build_error_response(Runtime.new(AshRpc.Test.Profile), error) ==
               [
                 %{
                   message: "wrapped error",
                   short_message: "Invalid changes",
                   type: "invalid_changes",
                   vars: %{},
                   fields: [],
                   path: []
                 }
               ]
    end

    test "a RunStepError inside an error class is built from the inner error" do
      assert AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
               "action" => "catalog_find_post_via_reactor",
               "input" => %{"postId" => Ash.UUID.generate()}
             }) == %{
               "success" => false,
               "errors" => [
                 %{
                   "message" => "record not found",
                   "shortMessage" => "Not found",
                   "type" => "not_found",
                   "vars" => %{},
                   "fields" => [],
                   "path" => []
                 }
               ]
             }
    end

    @tag :capture_log
    test "a RunStepError wrapping a plain exception is an internal_error" do
      error =
        Reactor.Error.Invalid.RunStepError.exception(
          error: RuntimeError.exception("something unexpected"),
          step: %Reactor.Step{name: :test_step}
        )

      assert [%{type: "internal_error", error_id: error_id} = response] =
               AshRpc.ErrorBuilder.build_error_response(Runtime.new(AshRpc.Test.Profile), error)

      assert response.message == "Something went wrong. Unique error id: #{error_id}"
    end
  end

  describe "query, page, primary key and actor impls" do
    @impl_cases [
      {"InvalidQuery with a field",
       Ash.Error.Query.InvalidQuery.exception(field: :title, message: "bad query"),
       %{
         message: "bad query",
         short_message: "Invalid query",
         type: "invalid_query",
         vars: %{},
         fields: [:title],
         path: []
       }},
      {"InvalidQuery with fields",
       Ash.Error.Query.InvalidQuery.exception(fields: [:title, :body], message: "bad query"),
       %{
         message: "bad query",
         short_message: "Invalid query",
         type: "invalid_query",
         vars: %{},
         fields: [:title, :body],
         path: []
       }},
      {"InvalidKeyset with a key",
       Ash.Error.Page.InvalidKeyset.exception(value: "abc", key: :after),
       %{
         message: ~s(Invalid value provided as a keyset for after: "abc"),
         short_message: "Invalid keyset",
         type: "invalid_keyset",
         vars: %{},
         fields: [],
         path: [],
         without_details: %{message: "Invalid keyset"}
       }},
      {"InvalidKeyset without a key", Ash.Error.Page.InvalidKeyset.exception(value: "abc"),
       %{
         message: ~s(Invalid value provided as a keyset: "abc"),
         short_message: "Invalid keyset",
         type: "invalid_keyset",
         vars: %{},
         fields: [],
         path: [],
         without_details: %{message: "Invalid keyset"}
       }},
      {"InvalidPage", Ash.Error.Query.InvalidPage.exception(page: [limit: -1]),
       %{
         message: "[limit: -1] is not a valid page option",
         short_message: "Invalid pagination",
         type: "invalid_page",
         vars: %{},
         fields: [],
         path: [],
         without_details: %{message: "Invalid pagination"}
       }},
      {"InvalidSort", Ash.Error.Query.InvalidSort.exception(sort: %{"x" => 1}, path: [:sort]),
       %{
         message: "Invalid sort",
         short_message: "Invalid sort",
         type: "invalid_sort",
         vars: %{},
         fields: [],
         path: [:sort],
         details: %{
           expected:
             "A string or a list of strings, each a field name with an optional +, -, ++ or -- prefix"
         }
       }},
      {"InvalidCalculationArgument (load)",
       Ash.Error.Query.InvalidCalculationArgument.exception(
         calculation: :excerpt,
         field: :omission_text,
         message: "is invalid",
         value: "secret",
         path: [:load]
       ),
       %{
         message: "is invalid",
         short_message: "Invalid calculation argument",
         type: "invalid_calculation_argument",
         vars: %{field: :omission_text},
         fields: [:omission_text],
         path: [:load, :excerpt, :args]
       }},
      {"InvalidCalculationArgument (filter)",
       Ash.Error.Query.InvalidCalculationArgument.exception(
         calculation: :excerpt,
         field: :length,
         message: "is required",
         path: [:load, :comments, :filter]
       ),
       %{
         message: "is required",
         short_message: "Invalid calculation argument",
         type: "invalid_calculation_argument",
         vars: %{field: :length},
         fields: [:length],
         path: [:load, :comments, :filter, :excerpt, :input]
       }},
      {"InvalidCalculationArgument (a cast error string is not passed through)",
       Ash.Error.Query.InvalidCalculationArgument.exception(
         calculation: :excerpt,
         field: :omission_text,
         message: "secret-value is not allowed",
         path: [:load]
       ),
       %{
         message: "is invalid",
         short_message: "Invalid calculation argument",
         type: "invalid_calculation_argument",
         vars: %{field: :omission_text},
         fields: [:omission_text],
         path: [:load, :excerpt, :args]
       }},
      {"InvalidCalculationArgument (sort)",
       Ash.Error.Query.InvalidCalculationArgument.exception(
         calculation: :excerpt,
         field: :length,
         message: "is required",
         path: [:sort]
       ),
       %{
         message: "is required",
         short_message: "Invalid calculation argument",
         type: "invalid_calculation_argument",
         vars: %{field: :length},
         fields: [:length],
         path: [:sort, :excerpt]
       }},
      {"InvalidFilterValue",
       Ash.Error.Query.InvalidFilterValue.exception(
         value: "secret",
         message: "Could not cast secret as :integer",
         path: [:filter]
       ),
       %{
         message: "Invalid filter value",
         short_message: "Invalid filter value",
         type: "invalid_filter_value",
         vars: %{},
         fields: [],
         path: [:filter],
         details: %{}
       }},
      {"UnsortableField (Ash, to_many)",
       Ash.Error.Query.UnsortableField.exception(
         resource: AshRpc.Test.Post,
         field: :comments,
         reason: :to_many,
         path: [:sort]
       ),
       %{
         message: "Cannot sort on %{field}",
         short_message: "Unsortable field",
         type: "unsortable_field",
         vars: %{field: :comments},
         fields: [:comments],
         path: [:sort],
         details: %{reason: "to_many"}
       }},
      {"UnsortableField (no reason)",
       Ash.Error.Query.UnsortableField.exception(
         resource: AshRpc.Test.Post,
         field: "viewCount",
         path: [:sort]
       ),
       %{
         message: "Cannot sort on %{field}",
         short_message: "Unsortable field",
         type: "unsortable_field",
         vars: %{field: "viewCount"},
         fields: ["viewCount"],
         path: [:sort],
         details: %{}
       }},
      {"InvalidPrimaryKey",
       Ash.Error.Invalid.InvalidPrimaryKey.exception(resource: AshRpc.Test.Post, value: "nope"),
       %{
         message: ~s(invalid primary key "nope" provided),
         short_message: "Invalid primary key",
         type: "invalid_primary_key",
         vars: %{},
         fields: [],
         path: [],
         without_details: %{message: "Invalid primary key"}
       }},
      {"ReadActionRequiresActor", Ash.Error.Query.ReadActionRequiresActor.exception([]),
       %{
         message: "actor is required",
         short_message: "Authentication required",
         type: "forbidden",
         vars: %{},
         fields: [],
         path: []
       }}
    ]

    for {label, error, expected} <- @impl_cases do
      @error error
      @expected expected

      test "#{label} has its own impl" do
        assert AshRpc.Error.impl_for(@error) == Module.concat(AshRpc.Error, @error.__struct__)
        assert AshRpc.Error.to_error(@error) == @expected
      end
    end

    test "an InvalidQuery without a message gets a static one, not the inspected struct" do
      error = Ash.Error.Query.InvalidQuery.exception(field: :title, value: "private value")

      assert AshRpc.Error.to_error(error).message == "Invalid query"
    end
  end

  test "DefaultErrorHandler returns errors unchanged, placeholders included" do
    for error <- [
          %{
            message: "Field %{field} must be at least %{min} characters",
            short_message: "Too short",
            vars: %{field: "password", min: 8},
            type: "validation_error"
          },
          %{message: "Field %{field} is invalid", short_message: "Invalid", vars: %{}},
          %{message: "Simple error message", short_message: "Error"}
        ] do
      assert AshRpc.DefaultErrorHandler.handle_error(error, %{}) == error
    end
  end
end
