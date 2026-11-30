# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

# AshRpc.Error impls for AshAuthentication's errors. ash_authentication is an
# optional dependency: declaring it makes Mix compile it before ash_rpc in an
# app that has it, so these guards are true there and the impls exist.
if Code.ensure_loaded?(AshAuthentication.Errors.AuthenticationFailed) do
  defimpl AshRpc.Error, for: AshAuthentication.Errors.AuthenticationFailed do
    # The message is always "Authentication failed": `caused_by` is for
    # server-side debugging and would let a client tell why sign-in failed.
    def to_error(error) do
      %{
        message: Exception.message(error),
        short_message: "Authentication failed",
        vars: Map.new(error.vars || []),
        type: "authentication_failed",
        fields: List.wrap(error.field),
        path: error.path || []
      }
    end
  end
end

if Code.ensure_loaded?(AshAuthentication.Errors.InvalidToken) do
  defimpl AshRpc.Error, for: AshAuthentication.Errors.InvalidToken do
    def to_error(error) do
      %{
        message: Exception.message(error),
        short_message: "Invalid token",
        vars: Map.new(error.vars || []),
        type: "invalid_token",
        fields: List.wrap(error.field),
        path: error.path || []
      }
    end
  end
end
