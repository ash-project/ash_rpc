# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.ErrorHandler do
  @moduledoc """
  Behaviour for error handlers, which can rewrite or drop each error before it
  reaches the client. A profile picks one per domain with
  `c:AshRpc.Profile.error_handler/1`.

  ## Which errors reach a handler

  Ash errors and exceptions do, after the `AshRpc.Error` protocol has turned
  each into an error map. So do the errors ash_rpc finds inside a `filter` or
  `sort` value (top level or in a relationship's query options), because it
  adds them to the Ash query as Ash errors.

  The other errors ash_rpc builds from a problem in the request never do:
  `action_not_found`, `unknown_field`, `unknown_input` for an `input` key,
  `invalid_identity`, `load_denied` and the other types listed in
  `AshRpc.ErrorBuilder`. Don't rely on a handler to redact them.

  ## Order

  When the entrypoint's resource defines `handle_rpc_error/2`, it gets each
  error first, with the same arguments. The profile's handler then gets what
  it returns.
  Returning `nil` drops the error, and no later handler sees it.

  A handler that raises, throws or returns anything but a map or `nil` (a
  struct counts as anything else) fails closed: the client gets an `internal_error` with an `errorId` instead of the
  error, no later handler sees it, and the failure (or the returned value) is
  logged with that id.

  ## The error

  The map has atom keys (`:type`, `:message`, `:short_message`, `:vars`,
  `:fields`, `:path`, and sometimes `:details`). Names in `:fields` and
  `:path` are still internal field names: client names and key casing are
  applied after the handlers run. An error found inside a `filter` value is
  the exception: its `:path` already holds client names and the keys as the
  client sent them.

  The profile's error settings are already applied: unless
  `c:AshRpc.Profile.show_error_details?/0` is `true`, the handler gets the
  fixed message and no `details.suggestion`, `details.expected` or
  `details.hint`, and what it adds back reaches the client.

  ## Context

  The context passed to `handle_error/2` is the request's Ash context map
  (`%AshRpc.Context{}.context`: the `Ash.PlugHelpers` context on a conn, or
  the `ash_context` socket assign); the errors found inside a `filter` or
  `sort` value and the exceptions an action raises get it too. An exception
  raised while the request is parsed, and `AshRpc.error_response/3`, get `%{}`.

  The domain is not part of the context: the profile picks a handler per
  domain through `error_handler/1`.

  ## Example

      defmodule MyApp.CustomErrorHandler do
        @behaviour AshRpc.ErrorHandler
        require Logger

        @impl true
        def handle_error(error, _context) do
          Logger.error("RPC error: \#{inspect(error)}")

          Map.update(error, :message, "Error", &translate_message/1)
        end

        defp translate_message(message) do
          # Custom translation logic
          message
        end
      end
  """

  @doc """
  Returns the error map, changed or not, or `nil` to drop it.

  `error` is the map described in the module doc, and `context` the request's
  Ash context map.
  """
  @callback handle_error(error :: map(), context :: map()) :: map() | nil
end
