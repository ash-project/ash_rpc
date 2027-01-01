# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.ProfileTest do
  use ExUnit.Case, async: true

  defmodule Defaults do
    use AshRpc.Profile
    @impl AshRpc.Profile
    def manifest, do: AshRpc.Test.ManifestBuilder.manifest()
  end

  defmodule WithManifestOption do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
  end

  test "use AshRpc.Profile provides spec defaults" do
    assert Defaults.error_handler(nil) == AshRpc.DefaultErrorHandler
    assert Defaults.show_raised_errors?(AshRpc.Test.Domain) == false
    assert Defaults.show_policy_breakdowns?() == false
    assert Defaults.rescue_exceptions?() == true
    assert Defaults.stale_client_hint() == AshRpc.Profile.default_stale_client_hint()

    assert Defaults.action_not_found_suggestion() ==
             AshRpc.Profile.default_action_not_found_suggestion()

    assert Defaults.show_error_details?() == false
  end

  defmodule BehaviourOnly do
    @behaviour AshRpc.Profile
    @impl true
    def manifest, do: AshRpc.Test.ManifestBuilder.manifest()
    @impl true
    def error_handler(_domain), do: nil
    @impl true
    def show_raised_errors?(_domain), do: false
    @impl true
    def show_policy_breakdowns?, do: false
    @impl true
    def rescue_exceptions?, do: true
    @impl true
    def stale_client_hint, do: "Update the client."
    @impl true
    def action_not_found_suggestion, do: "Check the name."
  end

  test "a profile that doesn't define show_error_details?/0 hides details" do
    response = AshRpc.error_response(BehaviourOnly, {:action_not_found, "x"})
    assert [%{"type" => "action_not_found", "details" => details}] = response["errors"]
    assert details == %{}

    error = Ash.Error.Query.NotFound.exception(resource: AshRpc.Test.Post)

    assert [%{message: "Not found"}] =
             AshRpc.Errors.to_errors(AshRpc.Runtime.new(BehaviourOnly), error)
  end

  test "manifest: option resolves through AshRpc.Manifest.fetch!/1" do
    assert WithManifestOption.manifest() == AshRpc.Test.ManifestBuilder.manifest()
  end

  test "AshRpc.Manifest.fetch!/1 raises for a Spark DSL module that persists no manifest" do
    assert_raise ArgumentError,
                 "AshRpc.Test.Domain is a Spark DSL module that persists no :manifest",
                 fn -> AshRpc.Manifest.fetch!(AshRpc.Test.Domain) end
  end
end
