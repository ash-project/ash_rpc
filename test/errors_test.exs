# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.ErrorsTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias AshRpc.{Errors, Runtime}

  # Splode errors with a class survive Ash.Error.to_error_class/1 unwrapped;
  # plain exceptions would be wrapped in Ash.Error.Unknown.UnknownError.
  defmodule CustomError do
    use Splode.Error, fields: [:text], class: :invalid
    def message(error), do: error.text
  end

  defmodule NoImplError do
    use Splode.Error, fields: [], class: :invalid
    def message(_error), do: "kaboom"
  end

  # Raised by one test only: the logs of async tests mix, and it checks that
  # this message isn't in them.
  defmodule UnloggedError do
    use Splode.Error, fields: [], class: :invalid
    def message(_error), do: "shown, not logged"
  end

  defimpl AshRpc.Error, for: CustomError do
    def to_error(e),
      do: %{
        message: e.text,
        short_message: "Custom",
        type: "custom",
        vars: %{},
        fields: [],
        path: []
      }
  end

  defmodule AtomVarError do
    use Splode.Error, fields: [:kind], class: :invalid
    def message(_error), do: "atom var"
  end

  defimpl AshRpc.Error, for: AtomVarError do
    def to_error(e),
      do: %{
        message: "Too %{kind}",
        short_message: "Atom var",
        type: "atom_var",
        vars: %{kind: e.kind},
        fields: [],
        path: []
      }
  end

  defmodule RaisingImplError do
    use Splode.Error, fields: [], class: :invalid
    def message(_error), do: "own message"
  end

  defimpl AshRpc.Error, for: RaisingImplError do
    def to_error(_error), do: raise("impl crashed")
  end

  defmodule DroppingProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def error_handler(_domain), do: {__MODULE__, :drop, []}
    def drop(_error, _context), do: nil
  end

  # Unwrapped into its `errors`, which may hold anything.
  defmodule WrappingError do
    use Splode.Error, fields: [:errors], class: :invalid
    def message(_error), do: "wrapping"
  end

  defmodule DefaultProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
  end

  defmodule RaisingDetailProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def show_raised_errors?, do: true
  end

  defmodule BreakdownProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def show_policy_breakdowns?, do: true
    @impl AshRpc.Profile
    def error_handler(_domain), do: {__MODULE__, :tag, []}
    def tag(error, _context), do: Map.put(error, :seen_message, error.message)
  end

  defmodule NotifyingProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def error_handler(_domain), do: {__MODULE__, :notify, []}

    def notify(error, _context) do
      send(self(), {:profile_handler_called, error})
      error
    end
  end

  defmodule ModuleHandler do
    def handle_error(error, context) do
      send(self(), {:module_handler_called, context})
      %{error | message: "Handled: " <> error.message}
    end
  end

  defmodule ModuleHandlerProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def error_handler(_domain), do: ModuleHandler
  end

  # Every development setting on, with a handler.
  defmodule DevelopmentProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def error_handler(_domain), do: ModuleHandler
    @impl AshRpc.Profile
    def show_raised_errors?, do: true
    @impl AshRpc.Profile
    def show_policy_breakdowns?, do: true
    @impl AshRpc.Profile
    def show_error_details?, do: true
  end

  defmodule NoHandlerProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def error_handler(_domain), do: nil
  end

  defmodule CustomHintProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def show_error_details?, do: true
    @impl AshRpc.Profile
    def stale_client_hint, do: "Regenerate the client."
  end

  defmodule CustomSuggestionProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def show_error_details?, do: true
    @impl AshRpc.Profile
    def action_not_found_suggestion, do: "Check the rpc block."
  end

  defmodule NoSuggestionProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def show_error_details?, do: true
    @impl AshRpc.Profile
    def action_not_found_suggestion, do: nil
  end

  defmodule NoHintProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def show_error_details?, do: true
    @impl AshRpc.Profile
    def stale_client_hint, do: nil
  end

  defmodule DroppingResource do
    def handle_rpc_error(_error, _context), do: nil
  end

  defmodule WrappingResource do
    def handle_rpc_error(error, _context), do: {:wrapped_by_resource, error}
  end

  defmodule RaisingResource do
    def handle_rpc_error(_error, _context), do: raise("resource handler crashed")
  end

  defmodule WrappingProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def error_handler(_domain), do: {__MODULE__, :wrap, []}
    def wrap(error, _context), do: {:ok, error}
  end

  defmodule StructReturningProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def error_handler(_domain), do: {__MODULE__, :wrap, []}
    def wrap(_error, _context), do: Date.utc_today()
  end

  defmodule RedactingProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def error_handler(_domain), do: {__MODULE__, :redact, []}
    def redact(error, _context), do: %{error | message: "redacted", vars: %{}}
  end

  defp policy_error do
    Ash.Error.Forbidden.Policy.exception(
      resource: AshRpc.Test.Post,
      action: :read,
      policies: [
        %Ash.Policy.Policy{
          description: "Only admins can read",
          condition: [{Ash.Policy.Check.Expression, [expr: true]}],
          policies: [],
          bypass?: false,
          access_type: :strict
        }
      ],
      facts: %{{Ash.Policy.Check.Expression, [expr: true]} => true},
      must_pass_strict_check?: false
    )
  end

  test "custom AshRpc.Error impls are used" do
    [error] =
      Errors.to_errors(Runtime.new(AshRpc.Test.Profile), CustomError.exception(text: "boom"))

    assert error.type == "custom"
  end

  describe "errors built from pipeline reasons skip the error handlers" do
    @pipeline_requests [
      # action_not_found
      %{"action" => "list_postz", "fields" => ["id"]},
      # unknown_field
      %{"action" => "list_posts", "fields" => ["id", "nope"]}
    ]

    test "a profile handler that drops or rewrites every error leaves them unchanged" do
      for profile <- [DroppingProfile, RedactingProfile], params <- @pipeline_requests do
        expected = AshRpc.run_action(NoHandlerProfile, %AshRpc.Context{}, params)
        assert %{"success" => false, "errors" => [%{"type" => type}]} = expected
        assert type in ["action_not_found", "unknown_field"]

        assert AshRpc.run_action(profile, %AshRpc.Context{}, params) == expected
      end

      # The handlers are live: an exception's error goes through them.
      boom = CustomError.exception(text: "boom")
      assert %{"errors" => []} = AshRpc.error_response(DroppingProfile, boom)

      assert %{"errors" => [%{"message" => "redacted"}]} =
               AshRpc.error_response(RedactingProfile, boom)
    end

    test "a resource handler that drops every error leaves them unchanged" do
      runtime = Runtime.new(NoHandlerProfile)

      scope = %{
        domain: AshRpc.Test.Domain,
        resource: DroppingResource,
        action: :read,
        context: %{}
      }

      for reason <- [
            {:action_not_found, "list_postz"},
            {:unknown_field, :nope, AshRpc.Test.Post, []}
          ] do
        assert %{type: type} = AshRpc.ErrorBuilder.build_error_response(runtime, reason, scope)
        assert type in ["action_not_found", "unknown_field"]

        assert AshRpc.ErrorBuilder.build_error_response(runtime, reason, scope) ==
                 AshRpc.ErrorBuilder.build_error_response(runtime, reason, nil)
      end

      assert AshRpc.ErrorBuilder.build_error_response(
               runtime,
               CustomError.exception(text: "boom"),
               scope
             ) == []
    end
  end

  test "a handler returning nil drops the error" do
    assert Errors.to_errors(
             Runtime.new(DroppingProfile),
             CustomError.exception(text: "boom"),
             AshRpc.Test.Domain
           ) == []
  end

  test "an error dropped by the resource handler skips the profile handler" do
    assert Errors.to_errors(
             Runtime.new(NotifyingProfile),
             CustomError.exception(text: "boom"),
             AshRpc.Test.Domain,
             DroppingResource
           ) == []

    refute_received {:profile_handler_called, _}
  end

  test "a module given as the handler is called as handle_error/2 with the context" do
    assert [%{type: "custom", message: "Handled: boom"}] =
             Errors.to_errors(
               Runtime.new(ModuleHandlerProfile),
               CustomError.exception(text: "boom"),
               AshRpc.Test.Domain,
               nil,
               nil,
               %{actor: :someone}
             )

    assert_received {:module_handler_called, %{actor: :someone}}
  end

  test "a nil handler leaves the error as the protocol built it" do
    assert Errors.to_errors(
             Runtime.new(NoHandlerProfile),
             CustomError.exception(text: "boom"),
             AshRpc.Test.Domain
           ) == [
             %{
               message: "boom",
               short_message: "Custom",
               type: "custom",
               vars: %{},
               fields: [],
               path: []
             }
           ]
  end

  test "an error var holding an atom is sent as a string" do
    assert [%{vars: %{kind: "long"}}] =
             Errors.to_errors(
               Runtime.new(AshRpc.Test.Profile),
               AtomVarError.exception(kind: :long)
             )
  end

  test "failure_response/3 sends the given error maps in the client format" do
    error = %{type: "not_found", message: "Not found", short_message: "Not found", vars: %{}}

    assert AshRpc.failure_response(AshRpc.Test.Profile, [error]) == %{
             "success" => false,
             "errors" => [
               %{
                 "type" => "not_found",
                 "message" => "Not found",
                 "shortMessage" => "Not found",
                 "vars" => %{}
               }
             ]
           }

    pascal = AshRpc.Test.ManifestBuilder.build(output_formatter: :pascal_case)

    assert %{"Success" => false, "Errors" => [%{"ShortMessage" => "Not found"}]} =
             AshRpc.failure_response(AshRpc.Test.Profile, [error], manifest: pascal)
  end

  test "unknown fields on non-resource types name the type kind" do
    rt = Runtime.new(AshRpc.Test.Profile)

    assert %{type: "unknown_field", vars: %{kind: "tuple"}, fields: ["stats.nope"]} =
             AshRpc.ErrorBuilder.build_error_response(
               rt,
               {:unknown_field, :nope, "tuple", [:stats]}
             )

    assert %{vars: %{kind: "field constrained"}} =
             AshRpc.ErrorBuilder.build_error_response(
               rt,
               {:unknown_field, :nope, "field_constrained_type", []}
             )
  end

  describe "action_not_found suggestion" do
    defp suggestion_details(profile),
      do:
        AshRpc.ErrorBuilder.build_error_response(Runtime.new(profile), {:action_not_found, "x"}).details

    test "defaults to the client-neutral suggestion" do
      assert suggestion_details(AshRpc.Test.Profile).suggestion ==
               AshRpc.Profile.default_action_not_found_suggestion()
    end

    test "comes from the profile" do
      assert suggestion_details(CustomSuggestionProfile).suggestion == "Check the rpc block."
    end

    test "is omitted when the profile returns nil" do
      refute Map.has_key?(suggestion_details(NoSuggestionProfile), :suggestion)
    end
  end

  describe "stale client hint" do
    defp build(profile, error),
      do: AshRpc.ErrorBuilder.build_error_response(Runtime.new(profile), error)

    test "comes from the profile on errors a stale client can cause" do
      assert build(AshRpc.Test.Profile, {:action_not_found, "x"}).details.hint ==
               AshRpc.Profile.default_stale_client_hint()

      assert build(CustomHintProfile, {:load_denied, ["secret"]}).details.hint ==
               "Regenerate the client."
    end

    test "is omitted when the profile returns nil" do
      refute Map.has_key?(build(NoHintProfile, {:action_not_found, "x"}).details, :hint)
    end

    test "is omitted on malformed requests a generated client never sends" do
      for error <- [
            {:invalid_input_format, "x"},
            {:invalid_pagination, "x"},
            {:invalid_fields_type, "x"}
          ] do
        refute Map.has_key?(build(CustomHintProfile, error).details, :hint)
      end
    end
  end

  describe "show_raised_errors? leaves an error with an impl alone" do
    defp errors_for(profile, error, resource \\ nil, action \\ nil) do
      Errors.to_errors(Runtime.new(profile), error, AshRpc.Test.Domain, resource, action)
    end

    test "a policy error and a custom error" do
      for {error, type} <- [
            {policy_error(), "forbidden"},
            {CustomError.exception(text: "custom text"), "custom"}
          ] do
        assert [%{type: ^type}] = shown = errors_for(RaisingDetailProfile, error)
        assert shown == errors_for(DefaultProfile, error)
      end
    end

    test "an error with vars, fields and a path, under their client names" do
      error =
        Ash.Error.Changes.InvalidAttribute.exception(
          field: :is_complete?,
          path: [:stats],
          message: "is invalid"
        )

      assert [
               %{
                 type: "invalid_attribute",
                 path: ["stats"],
                 fields: ["isComplete"],
                 vars: %{field: "isComplete"}
               }
             ] = shown = errors_for(RaisingDetailProfile, error, AshRpc.Test.Intake, :create)

      assert shown == errors_for(DefaultProfile, error, AshRpc.Test.Intake, :create)
    end

    test "the errors of a request with a missing input or a bad filter value" do
      for {params, type} <- [
            {%{"action" => "create_post", "input" => %{}, "fields" => ["id"]}, "required"},
            {%{
               "action" => "list_posts",
               "filter" => %{"title" => %{"in" => "x"}},
               "fields" => ["id"]
             }, "invalid_filter_value"}
          ] do
        shown = AshRpc.run_action(RaisingDetailProfile, %AshRpc.Context{}, params)
        assert %{"success" => false, "errors" => errors} = shown
        assert type in Enum.map(errors, & &1["type"])
        assert shown == AshRpc.run_action(DefaultProfile, %AshRpc.Context{}, params)
      end
    end

    test "with every development setting on, a policy error is 'forbidden' with its breakdown" do
      assert [%{type: "forbidden", short_message: "Forbidden", message: message}] =
               errors_for(DevelopmentProfile, policy_error())

      assert message =~ "Policy Breakdown"
    end
  end

  describe "show_raised_errors? shows the exception's message" do
    test "for an error without an impl, unlogged" do
      error = UnloggedError.exception(path: [:post])

      {errors, log} = with_log(fn -> errors_for(RaisingDetailProfile, error) end)

      assert errors == [
               %{
                 message: "shown, not logged",
                 short_message: "UnloggedError",
                 type: "unlogged_error",
                 vars: %{},
                 fields: [],
                 path: ["post"]
               }
             ]

      refute log =~ "shown, not logged"

      {errors, log} = with_log(fn -> errors_for(DefaultProfile, error) end)
      assert [%{type: "internal_error", path: ["post"]}] = errors
      assert log =~ ~r/Unhandled error in RPC.*shown, not logged/s
    end

    test "for an error whose impl raises, and the failure is logged" do
      error = RaisingImplError.exception(path: [:post])

      {errors, log} = with_log(fn -> errors_for(RaisingDetailProfile, error) end)

      assert errors == [
               %{
                 message: "own message",
                 short_message: "RaisingImplError",
                 type: "raising_impl_error",
                 vars: %{},
                 fields: [],
                 path: ["post"]
               }
             ]

      assert log =~ "Failed to transform error via protocol"
    end

    test "before the error handlers, which see and can change it" do
      assert [%{type: "no_impl_error", message: "Handled: kaboom"}] =
               errors_for(DevelopmentProfile, NoImplError.exception([]))

      assert_received {:module_handler_called, %{}}
    end

    @tag :capture_log
    test "but not for a term that isn't an exception, found inside an error" do
      error = WrappingError.exception(errors: [{:lock_timeout, "ledger 4711"}])

      assert [%{type: "internal_error", message: message}] =
               errors_for(RaisingDetailProfile, error)

      refute message =~ "ledger"
    end
  end

  test "policy errors are 'forbidden' unless the profile shows breakdowns" do
    assert [%{message: "forbidden"}] =
             Errors.to_errors(Runtime.new(AshRpc.Test.Profile), policy_error())

    [error] = Errors.to_errors(Runtime.new(BreakdownProfile), policy_error(), AshRpc.Test.Domain)
    assert error.message =~ "Policy Breakdown"
    assert error.message =~ "Only admins can read"
    assert error.seen_message == error.message
    assert error.short_message == "Forbidden"
    assert error.type == "forbidden"
  end

  test "the protocol impl itself never leaks a breakdown" do
    assert AshRpc.Error.to_error(policy_error()).message == "forbidden"
  end

  describe "error handler failures fail closed" do
    @secret "search backend unreachable at es.internal:9200 (token=S3cr3t-Pr0d-Pw)"

    defp handle(profile, error),
      do: Errors.to_errors(Runtime.new(profile), error, AshRpc.Test.Domain)

    defp secret_error,
      do: Ash.Error.Query.InvalidArgument.exception(field: :filter, message: @secret)

    defp assert_fails_closed(response) do
      assert response.type == "internal_error"
      assert response.short_message == "Internal error"
      assert is_binary(response.error_id)
      assert response.vars == %{}
      assert response.fields == []
      refute String.contains?(response.message, "S3cr3t-Pr0d-Pw")
      refute String.contains?(response.message, "es.internal")
      refute inspect(response) =~ "S3cr3t-Pr0d-Pw"
      refute inspect(response) =~ "es.internal"
    end

    test "an error class the handler matches is redacted" do
      error = Ash.Error.Changes.InvalidAttribute.exception(field: :email, message: @secret)

      [response] = handle(AshRpc.Test.PartialHandlerProfile, error)

      assert response.message == "Invalid value."
      refute String.contains?(response.message, "S3cr3t-Pr0d-Pw")
      refute inspect(response) =~ "S3cr3t-Pr0d-Pw"
    end

    @tag capture_log: true
    test "an error class the handler has no clause for returns a generic error, not the raw one" do
      [response] = handle(AshRpc.Test.PartialHandlerProfile, secret_error())

      assert_fails_closed(response)
    end

    @tag capture_log: true
    test "a handler that raises returns a generic error, not the raw one" do
      [response] = handle(AshRpc.Test.RaisingHandlerProfile, secret_error())

      assert_fails_closed(response)
    end

    @tag capture_log: true
    test "a handler that throws is treated the same as one that raises" do
      [response] = handle(AshRpc.Test.ThrowingHandlerProfile, secret_error())

      assert_fails_closed(response)
    end

    test "a handler that returns neither a map nor nil fails closed and logs the return" do
      {[response], log} =
        with_log(fn -> handle(WrappingProfile, secret_error()) end)

      assert_fails_closed(response)
      assert log =~ "Error handler failed"
      assert log =~ "Error ID: #{response.error_id}"
      assert log =~ "Failure: returned {:ok, %{"
    end

    test "a handler that returns a struct fails closed: a struct is not an error map" do
      {[response], log} =
        with_log(fn -> handle(StructReturningProfile, secret_error()) end)

      assert_fails_closed(response)
      assert log =~ "Failure: returned ~D["
    end

    test "a resource handler that returns neither a map nor nil fails closed, skipping the profile handler" do
      {[response], log} =
        with_log(fn ->
          Errors.to_errors(
            Runtime.new(NotifyingProfile),
            secret_error(),
            AshRpc.Test.Domain,
            WrappingResource
          )
        end)

      assert_fails_closed(response)
      assert log =~ "Failure: returned {:wrapped_by_resource, %{"
      refute_received {:profile_handler_called, _}
    end

    @tag capture_log: true
    test "a resource handler that raises fails closed, skipping the profile handler" do
      [response] =
        Errors.to_errors(
          Runtime.new(NotifyingProfile),
          secret_error(),
          AshRpc.Test.Domain,
          RaisingResource
        )

      assert_fails_closed(response)
      refute_received {:profile_handler_called, _}
    end

    @tag capture_log: true
    test "a handler returning neither a map nor nil fails closed on the wire, as JSON" do
      params = %{"action" => "create_post", "input" => %{}, "fields" => ["id"]}

      response = AshRpc.run_action(WrappingProfile, %AshRpc.Context{}, params)

      assert {:ok, _} = Jason.encode(response)
      assert %{"success" => false, "errors" => [_ | _] = errors} = response

      for error <- errors do
        assert %{"type" => "internal_error", "errorId" => error_id} = error
        assert is_binary(error_id)
        refute inspect(error) =~ "is required"
      end

      conn =
        :post
        |> Plug.Test.conn("/rpc", params)
        |> AshRpc.Plug.run(WrappingProfile)

      assert conn.status == 200
      assert %{"success" => false} = Jason.decode!(conn.resp_body)
    end

    @tag capture_log: true
    test "a raising handler fails closed on the wire" do
      params = %{"action" => "create_post", "input" => %{}, "fields" => ["id"]}

      assert %{"success" => false, "errors" => [_ | _] = errors} =
               AshRpc.run_action(AshRpc.Test.RaisingHandlerProfile, %AshRpc.Context{}, params)

      for error <- errors do
        assert %{"type" => "internal_error", "errorId" => error_id} = error
        assert is_binary(error_id)
        assert error["message"] =~ error_id
        assert error["fields"] == []
        refute inspect(error) =~ "is required"
      end
    end
  end

  describe "to_errors" do
    test "a single error is formatted for the client" do
      assert Errors.to_errors(
               Runtime.new(AshRpc.Test.Profile),
               %Ash.Error.Changes.Required{field: :email}
             ) == [
               %{
                 message: "%{field} is required",
                 short_message: "Required field",
                 type: "required",
                 vars: %{field: "email"},
                 fields: ["email"],
                 path: []
               }
             ]
    end

    test "bread crumbs never reach the client message" do
      error = %Ash.Error.Invalid.InvalidPrimaryKey{
        value: "abc",
        bread_crumbs: ["Returned from bulk update: AshRpc.Test.Post.update"]
      }

      assert [%{message: message}] = Errors.to_errors(Runtime.new(AshRpc.Test.Profile), error)
      assert message == Exception.message(%{error | bread_crumbs: []})
      refute message =~ "bulk update"
    end

    test "a missing tenant is tenant_required, not internal_error" do
      error = Ash.Error.Invalid.TenantRequired.exception(resource: AshRpc.Test.Post)

      assert Errors.to_errors(Runtime.new(AshRpc.Test.Profile), error) == [
               %{
                 message: "Tenant required",
                 short_message: "Tenant required",
                 type: "tenant_required",
                 vars: %{},
                 fields: [],
                 path: []
               }
             ]
    end
  end

  describe "lists of error classes" do
    test "every inner error of every class becomes one error, in order" do
      errors = [
        %Ash.Error.Invalid{
          class: :invalid,
          errors: [
            %Ash.Error.Changes.Required{field: :title},
            %Ash.Error.Changes.InvalidAttribute{field: :age}
          ]
        },
        %Ash.Error.Invalid{class: :invalid, errors: [%Ash.Error.Changes.Required{field: :email}]},
        %Ash.Error.Query.NotFound{}
      ]

      assert build(AshRpc.Test.Profile, errors) == [
               %{
                 message: "%{field} is required",
                 short_message: "Required field",
                 type: "required",
                 vars: %{field: "title"},
                 fields: ["title"],
                 path: []
               },
               %{
                 message: "Invalid value provided for age.\n",
                 short_message: "Invalid attribute",
                 type: "invalid_attribute",
                 vars: %{field: "age"},
                 fields: ["age"],
                 path: []
               },
               %{
                 message: "%{field} is required",
                 short_message: "Required field",
                 type: "required",
                 vars: %{field: "email"},
                 fields: ["email"],
                 path: []
               },
               %{
                 message: "record not found",
                 short_message: "Not found",
                 type: "not_found",
                 vars: %{},
                 fields: [],
                 path: []
               }
             ]
    end

    test "an empty list gives no errors" do
      assert build(AshRpc.Test.Profile, []) == []
    end
  end

  describe "fallback for errors without an impl" do
    @tag :capture_log
    test "is internal_error with an error_id and the exception's path" do
      [response] =
        Errors.to_errors(
          Runtime.new(AshRpc.Test.Profile),
          NoImplError.exception(path: [:post, :title])
        )

      assert %{error_id: error_id} = response
      assert is_binary(error_id)

      assert response == %{
               message: "Something went wrong. Unique error id: #{error_id}",
               short_message: "Internal error",
               type: "internal_error",
               vars: %{},
               fields: [],
               path: ["post", "title"],
               error_id: error_id
             }
    end
  end

  describe "path segments" do
    @describetag :capture_log

    defp path_of(error, resource, action) do
      rt = Runtime.new(AshRpc.Test.Profile)
      hd(Errors.to_errors(rt, error, AshRpc.Test.Domain, resource, action)).path
    end

    defp nested(path), do: NoImplError.exception(path: path)

    test "resource and nested type overrides are used as written" do
      assert path_of(nested([:is_active?]), AshRpc.Test.Intake, :create) == ["isActive"]

      assert path_of(nested([:stats, :is_complete?]), AshRpc.Test.Intake, :create) ==
               ["stats", "isComplete"]

      assert path_of(nested([:history, 1, :is_public?]), AshRpc.Test.Intake, :create) ==
               ["history", 1, "isPublic"]

      assert path_of(nested([:status, :active, :is_final?]), AshRpc.Test.Intake, :create) ==
               ["status", "active", "isFinal"]

      assert path_of(nested([:deep, :inner, :is_cached?]), AshRpc.Test.Intake, :create) ==
               ["deep", "inner", "isCached"]
    end

    test "an action argument uses its argument override" do
      assert path_of(nested([:include_deleted?]), AshRpc.Test.Intake, :search) ==
               ["includeDeleted"]

      assert path_of(nested([:input_data, :is_valid?]), AshRpc.Test.Intake, :process_data) ==
               ["inputData", "isValid"]
    end

    test "string segments are reported as sent and stop the walk" do
      assert path_of(nested([:settings, "theme_name", :is_x?]), AshRpc.Test.Intake, :create) ==
               ["settings", "theme_name", "isX?"]
    end

    test "outside decorated data the formatter applies" do
      assert path_of(nested([:post, :title]), nil, nil) == ["post", "title"]
      assert path_of(nested([:unknown_thing]), AshRpc.Test.Intake, :create) == ["unknownThing"]
      assert path_of(nested([:is_active?]), nil, nil) == ["isActive?"]
    end

    test "fields and vars.field are named against the node at the end of the path" do
      error =
        Ash.Error.Changes.InvalidAttribute.exception(
          field: :is_complete?,
          path: [:stats],
          message: "is invalid"
        )

      [e] =
        Errors.to_errors(
          Runtime.new(AshRpc.Test.Profile),
          error,
          AshRpc.Test.Domain,
          AshRpc.Test.Intake,
          :create
        )

      assert e.path == ["stats"]
      assert e.fields == ["isComplete"]
      assert e.vars.field == "isComplete"
    end

    test "with an empty path, fields are named against the root" do
      error = Ash.Error.Changes.InvalidAttribute.exception(field: :is_active?, message: "bad")

      [e] =
        Errors.to_errors(
          Runtime.new(AshRpc.Test.Profile),
          error,
          AshRpc.Test.Domain,
          AshRpc.Test.Intake,
          :create
        )

      assert e.path == []
      assert e.fields == ["isActive"]
    end
  end

  # An exception that isn't an Ash error, or a term, reaches the client wrapped
  # in Ash.Error.Unknown.UnknownError: logged under an error id, sent as
  # internal_error with only that id.
  describe "an unexpected exception or term" do
    defp run_step_error(inner) do
      Reactor.Error.Invalid.RunStepError.exception(
        error: inner,
        step: %Reactor.Step{name: :test_step}
      )
    end

    defp unexpected(profile \\ AshRpc.Test.Profile, error, domain \\ nil) do
      with_log(fn -> Errors.to_errors(Runtime.new(profile), error, domain) end)
    end

    defp assert_internal_error(response) do
      assert %{error_id: error_id} = response
      assert is_binary(error_id)

      assert response == %{
               message: "Something went wrong. Unique error id: #{error_id}",
               short_message: "Internal error",
               type: "internal_error",
               vars: %{},
               fields: [],
               path: [],
               error_id: error_id
             }

      error_id
    end

    test "a RunStepError wrapping a RuntimeError is logged under the id it sends" do
      {[response], log} =
        unexpected(run_step_error(RuntimeError.exception("ledger lock held by pid 4711")))

      error_id = assert_internal_error(response)
      assert log =~ ~r/Error ID: #{error_id}.*RuntimeError.*ledger lock held by pid 4711/s
    end

    test "a plain RuntimeError is logged under the id it sends" do
      {[response], log} = unexpected(RuntimeError.exception("database password is hunter2"))

      error_id = assert_internal_error(response)
      assert log =~ ~r/Error ID: #{error_id}.*RuntimeError.*database password is hunter2/s
    end

    test "a term inside a RunStepError is logged under the id it sends" do
      {[response], log} = unexpected(run_step_error({:lock_timeout, "ledger 4711", 3}))

      error_id = assert_internal_error(response)
      assert log =~ ~r/Error ID: #{error_id}.*\{:lock_timeout, "ledger 4711", 3\}/s
    end

    test "a RuntimeError raised from a generic action is logged under the id it sends" do
      {response, log} =
        with_log(fn ->
          AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
            "action" => "catalog_raise_unexpected"
          })
        end)

      assert %{"success" => false, "errors" => [error]} = response
      assert %{"type" => "internal_error", "errorId" => error_id} = error
      assert error["message"] == "Something went wrong. Unique error id: #{error_id}"
      refute inspect(response) =~ "catalog index corrupted"
      assert log =~ ~r/Error ID: #{error_id}.*RuntimeError.*catalog index corrupted at shard 7/s
    end

    test "show_raised_errors? shows the message of a RuntimeError raised from a generic action" do
      {response, _log} =
        with_log(fn ->
          AshRpc.run_action(RaisingDetailProfile, %AshRpc.Context{}, %{
            "action" => "catalog_raise_unexpected"
          })
        end)

      assert %{"success" => false, "errors" => [error]} = response
      assert %{"type" => "unknown_error", "shortMessage" => "UnknownError"} = error
      assert error["message"] =~ "catalog index corrupted at shard 7"
      refute Map.has_key?(error, "errorId")
    end

    test "show_raised_errors? still shows the wrapped message, unlogged" do
      for error <- [
            run_step_error(RuntimeError.exception("shown lock held by pid 4711")),
            RuntimeError.exception("shown lock held by pid 4711"),
            "shown lock held by pid 4711"
          ] do
        {[response], log} = unexpected(RaisingDetailProfile, error, AshRpc.Test.Domain)

        assert %{type: "unknown_error", short_message: "UnknownError", path: []} = response
        assert response.message =~ "shown lock held by pid 4711"
        refute Map.has_key?(response, :error_id)
        refute log =~ "shown lock held"
      end
    end
  end
end
