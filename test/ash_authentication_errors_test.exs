# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.AshAuthenticationErrorsTest do
  use ExUnit.Case, async: true

  alias AshAuthentication.Errors.{AuthenticationFailed, InvalidToken}

  defmodule HiddenProfile do
    use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder
    @impl AshRpc.Profile
    def show_error_details?, do: false
  end

  describe "AshRpc.Error impls" do
    test "AuthenticationFailed is authentication_failed, naming its field" do
      error = AuthenticationFailed.exception(field: :password, strategy: :password)

      assert AshRpc.Error.to_error(error) == %{
               message: "Authentication failed",
               short_message: "Authentication failed",
               type: "authentication_failed",
               vars: %{},
               fields: [:password],
               path: []
             }
    end

    test "AuthenticationFailed never sends what caused it" do
      # caused_by is for server-side debugging: a client that saw it could tell
      # an unknown account from a wrong password.
      error =
        AuthenticationFailed.exception(
          caused_by:
            InvalidToken.exception(type: :magic_link, reason: "Token did not pass verification")
        )

      assert AshRpc.Error.to_error(error) == %{
               message: "Authentication failed",
               short_message: "Authentication failed",
               type: "authentication_failed",
               vars: %{},
               fields: [],
               path: []
             }
    end

    test "InvalidToken is invalid_token, its message naming the token type and reason" do
      error =
        InvalidToken.exception(
          type: :magic_link,
          field: :token,
          reason: "Token did not pass verification"
        )

      assert AshRpc.Error.to_error(error) == %{
               message: "Invalid magic_link token: Token did not pass verification",
               short_message: "Invalid token",
               type: "invalid_token",
               vars: %{},
               fields: [:token],
               path: [],
               without_details: %{message: "Invalid token"}
             }
    end

    test "InvalidToken's reason isn't sent when the profile hides details" do
      # AshAuthentication's reasons name server params and internal actions.
      error =
        InvalidToken.exception(
          type: :magic_link,
          field: :token,
          reason:
            "Token in token param was for action sign_in_internal, " <>
              "expected it to be for sign_in_with_magic_link"
        )

      assert [%{type: "invalid_token", message: "Invalid token"} = sent] =
               AshRpc.Errors.to_errors(AshRpc.Runtime.new(HiddenProfile), error)

      refute Map.has_key?(sent, :without_details)
    end

    test "InvalidToken without a reason or field names only the token type" do
      assert AshRpc.Error.to_error(InvalidToken.exception(type: :confirmation)) == %{
               message: "Invalid confirmation token",
               short_message: "Invalid token",
               type: "invalid_token",
               vars: %{},
               fields: [],
               path: [],
               without_details: %{message: "Invalid token"}
             }
    end
  end

  describe "over the wire" do
    # AshAuthentication's errors have the :forbidden class, so the action fails
    # with them wrapped in an Ash.Error.Forbidden.
    test "a failed sign-in is authentication_failed under the argument's client name" do
      response = run("sign_in_account", %{"oneTimeCode" => "123456"})

      assert response == %{
               "success" => false,
               "errors" => [
                 %{
                   "type" => "authentication_failed",
                   "message" => "Authentication failed",
                   "shortMessage" => "Authentication failed",
                   "vars" => %{},
                   "fields" => ["oneTimeCode"],
                   "path" => []
                 }
               ]
             }

      assert {:ok, _} = Jason.encode(response)
    end

    test "an invalid token is invalid_token under the argument's client name" do
      response = run("confirm_account", %{"confirmationToken" => "abc"})

      assert response == %{
               "success" => false,
               "errors" => [
                 %{
                   "type" => "invalid_token",
                   "message" => "Invalid confirmation token: expired",
                   "shortMessage" => "Invalid token",
                   "vars" => %{},
                   "fields" => ["confirmationToken"],
                   "path" => []
                 }
               ]
             }

      assert {:ok, _} = Jason.encode(response)
    end
  end

  defp run(action, input) do
    AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
      "action" => action,
      "input" => input
    })
  end
end
