# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.ErrorDetailsTest do
  @moduledoc false
  # The profile's `show_error_details?/0`: with `false`, Exception.message/1
  # fallbacks become fixed templates and `details.suggestion`,
  # `details.expected` and `details.hint` are removed from every error, before
  # the handlers.
  use ExUnit.Case, async: true

  alias AshRpc.{ErrorBuilder, Errors, Runtime}
  alias AshRpc.Test.ErrorCases

  # The default is `false`.
  defmodule HiddenProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
  end

  defmodule HiddenSeeingProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def show_error_details?, do: false
    @impl AshRpc.Profile
    def error_handler(_domain), do: {__MODULE__, :handle, []}

    def handle(%{type: "invalid_sort"} = error, _context) do
      send(self(), {:handler_saw, error})
      put_in(error, [:details, :suggestion], "Sort by title")
    end

    def handle(error, _context) do
      send(self(), {:handler_saw, error})
      error
    end
  end

  defmodule HiddenRaisingProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def show_error_details?, do: false
    @impl AshRpc.Profile
    def show_raised_errors?(_domain), do: true
  end

  defmodule AppError do
    use Splode.Error, fields: [], class: :invalid
    def message(_error), do: "app error"
  end

  defimpl AshRpc.Error, for: AppError do
    def to_error(_error),
      do: %{
        message: "App error",
        short_message: "App error",
        type: "app_error",
        vars: %{},
        fields: [],
        path: [],
        details: %{
          suggestion: "Try again",
          expected: "Something else",
          hint: "Ask support",
          reason: "busy"
        }
      }
  end

  defp errors(profile, error, resource \\ AshRpc.Test.Post),
    do: Errors.to_errors(Runtime.new(profile), error, nil, resource)

  defp hidden(error, resource \\ AshRpc.Test.Post) do
    [built] = errors(HiddenProfile, error, resource)
    built
  end

  defp shown(error, resource \\ AshRpc.Test.Post) do
    [built] = errors(AshRpc.Test.Profile, error, resource)
    built
  end

  describe "fixed messages with show_error_details? false" do
    test "InvalidAttribute without a message is \"%{field} is invalid\"" do
      error = Ash.Error.Changes.InvalidAttribute.exception(field: :title)

      assert %{message: "%{field} is invalid", vars: %{field: "title"}, fields: ["title"]} =
               hidden(error)

      assert shown(error).message == Exception.message(error)
    end

    test "the three InvalidArguments without a message are \"%{field} is invalid\"" do
      for module <- [
            Ash.Error.Changes.InvalidArgument,
            Ash.Error.Query.InvalidArgument,
            Ash.Error.Action.InvalidArgument
          ] do
        error = module.exception(field: :title)

        assert %{message: "%{field} is invalid", vars: %{field: "title"}} = hidden(error)
        assert shown(error).message == Exception.message(error)
      end
    end

    test "InvalidChanges without a message is \"Invalid changes\", or names its first field" do
      error = Ash.Error.Changes.InvalidChanges.exception([])
      assert %{message: "Invalid changes", vars: vars} = hidden(error)
      refute Map.has_key?(vars, :field)
      assert shown(error).message == Exception.message(error)

      error = Ash.Error.Changes.InvalidChanges.exception(fields: [:title, :body])

      assert %{message: "%{field} is invalid", vars: %{field: "title"}, fields: ["title", "body"]} =
               hidden(error)

      assert %{message: message, vars: vars} = shown(error)
      assert message == Exception.message(error)
      refute Map.has_key?(vars, :field)
    end

    test "NotFound, InvalidKeyset, InvalidPage and InvalidPrimaryKey have fixed messages" do
      for {error, message} <- [
            {Ash.Error.Query.NotFound.exception(resource: AshRpc.Test.Post), "Not found"},
            {Ash.Error.Page.InvalidKeyset.exception(value: "abc"), "Invalid keyset"},
            {Ash.Error.Query.InvalidPage.exception(page: [limit: -1]), "Invalid pagination"},
            {Ash.Error.Invalid.InvalidPrimaryKey.exception(
               resource: AshRpc.Test.Post,
               value: "x"
             ), "Invalid primary key"}
          ] do
        assert hidden(error).message == message
        assert shown(error).message == Exception.message(error)
      end
    end

    test "a message the app set is sent as it is" do
      for error <- [
            Ash.Error.Changes.InvalidAttribute.exception(field: :title, message: "too long"),
            Ash.Error.Changes.InvalidArgument.exception(field: :title, message: "too long"),
            Ash.Error.Changes.InvalidChanges.exception(fields: [:title], message: "too long")
          ] do
        assert hidden(error).message == "too long"
      end
    end

    test "the replacement keys never reach the client or a handler" do
      error = Ash.Error.Query.NotFound.exception(resource: AshRpc.Test.Post)

      for profile <- [AshRpc.Test.Profile, HiddenProfile] do
        [built] = errors(profile, error)
        refute Map.has_key?(built, :without_details)
      end

      [_] = errors(HiddenSeeingProfile, error)
      assert_received {:handler_saw, %{message: "Not found"} = seen}
      refute Map.has_key?(seen, :without_details)
    end

    test "show_raised_errors? still sends the exception's own message" do
      error = Ash.Error.Query.NotFound.exception(resource: AshRpc.Test.Post)
      [built] = errors(HiddenRaisingProfile, error)
      assert built.message == Exception.message(error)
    end

    test "a request through the pipeline gets the fixed message" do
      params = %{
        "action" => "catalog_find_post_via_reactor",
        "input" => %{"postId" => Ash.UUID.generate()}
      }

      assert %{"errors" => [%{"type" => "not_found", "message" => "Not found"}]} =
               AshRpc.run_action(HiddenProfile, %AshRpc.Context{}, params)
    end
  end

  describe "details with show_error_details? false" do
    test "every pipeline reason loses its suggestion, expected and hint" do
      runtime = Runtime.new(HiddenProfile)
      shown_runtime = Runtime.new(AshRpc.Test.Profile)

      stripped =
        for {label, reason} <- ErrorCases.cases(),
            {hidden, shown} <-
              Enum.zip(List.wrap(build(runtime, reason)), List.wrap(build(shown_runtime, reason))) do
          details = Map.get(hidden, :details, %{})
          refute Map.has_key?(details, :suggestion), "#{label} kept details.suggestion"
          refute Map.has_key?(details, :expected), "#{label} kept details.expected"
          refute Map.has_key?(details, :hint), "#{label} kept details.hint"

          shown_details = Map.get(shown, :details, %{})
          assert details == Map.drop(shown_details, [:suggestion, :expected, :hint]), label

          # An exception's message may become a fixed one; error ids are random.
          if not is_exception(reason) and not is_list(reason) and shown.type != "internal_error",
            do: assert(Map.delete(hidden, :details) == Map.delete(shown, :details), label)

          Map.has_key?(shown_details, :suggestion) or Map.has_key?(shown_details, :expected)
        end

      assert Enum.count(stripped, & &1) > 10
    end

    test "the Ash errors a stale client causes lose the hint" do
      for error <- [
            Ash.Error.Invalid.NoSuchInput.exception(input: "titel", inputs: []),
            Ash.Error.Query.NoSuchField.exception(resource: AshRpc.Test.Post, field: "titel"),
            Ash.Error.Query.NoSuchFilterPredicate.exception(key: "nope", resource: "x")
          ] do
        refute Map.has_key?(Map.get(hidden(error), :details, %{}), :hint)
        assert shown(error).details.hint == AshRpc.Profile.default_stale_client_hint()
      end
    end

    test "a runtime without a profile hides details" do
      runtime = Runtime.from_manifest(AshRpc.Test.ManifestBuilder.manifest())
      assert build(runtime, {:action_not_found, "x"}).details == %{}
    end

    test "an app's own impl loses them too, and keeps its other details" do
      assert hidden(AppError.exception([])).details == %{reason: "busy"}
      assert shown(AppError.exception([])).details.suggestion == "Try again"
    end

    test "they are removed before the handlers, which may add one back" do
      error = Ash.Error.Query.InvalidSort.exception(sort: :nope)
      [built] = errors(HiddenSeeingProfile, error)

      assert_received {:handler_saw, %{details: seen}}
      assert seen == %{}
      assert built.details == %{suggestion: "Sort by title"}
    end

    test "a filter value error through the pipeline has no expected" do
      response =
        AshRpc.run_action(HiddenProfile, %AshRpc.Context{}, %{
          "action" => "list_posts",
          "filter" => %{"title" => %{"in" => "x"}},
          "fields" => ["title"]
        })

      assert %{"errors" => [%{"type" => "invalid_filter_value", "details" => details}]} =
               response

      assert details == %{}
    end
  end

  defp build(runtime, reason) do
    {result, _log} =
      ExUnit.CaptureLog.with_log(fn -> ErrorBuilder.build_error_response(runtime, reason) end)

    result
  end
end
