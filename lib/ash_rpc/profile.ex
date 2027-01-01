# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Profile do
  @moduledoc """
  Runtime configuration for one extension's RPC endpoint.

      defmodule MyApp.RpcProfile do
        use AshRpc.Profile, manifest: MyApp.Manifest
      end

  `manifest:` names a module whose manifest `AshRpc.Manifest.fetch!/1` reads.
  Omit it and define `manifest/0` yourself to get the manifest another way.

  `use AshRpc.Profile` defines every callback, and each can be overridden:

    * `error_handler/1` returns `AshRpc.DefaultErrorHandler`.
    * `show_raised_errors?/0` and `show_policy_breakdowns?/0` return `false`.
    * `rescue_exceptions?/0` returns `true`.
    * `stale_client_hint/0` returns `default_stale_client_hint/0`.
    * `action_not_found_suggestion/0` returns
      `default_action_not_found_suggestion/0`.
    * `show_error_details?/0` returns `false`.

  A module that only declares `@behaviour AshRpc.Profile` must define the
  first seven; `show_error_details?/0` is optional and taken as `false` when
  it isn't defined.

  `error_handler/1` receives the entrypoint's domain for errors from running
  or validating the action, including the errors found inside a `filter` or
  `sort` value, which surface when the action runs. An exception raised while
  `validate_action/4` builds the query or changeset is also reported with the
  entrypoint's domain. It receives `nil` for exceptions that escape the
  request's handling to `AshRpc.run_action/4` or `AshRpc.validate_action/4`,
  and for `AshRpc.error_response/3`. The other errors found while parsing the
  request never reach a handler (see `AshRpc.ErrorHandler`).
  """

  @doc """
  The decorated manifest. It is called once per request, so a hand-written
  one should return a manifest built ahead of time. An exception it raises
  propagates from `AshRpc.run_action/4` and `AshRpc.validate_action/4`
  instead of becoming a wire error.
  """
  @callback manifest() :: Ash.Info.Manifest.t()

  @doc """
  The error handler for errors from `domain`, or `nil` for none.

  A module is called as `module.handle_error(error, context)`, and
  `{module, function, args}` as `apply(module, function, [error, context | args])`.
  See `AshRpc.ErrorHandler` for which errors reach it.
  """
  @callback error_handler(domain :: module() | nil) :: {module(), atom(), list()} | module() | nil

  @doc """
  When `true`, an error whose details would be withheld from the client is
  sent with the exception's own message:

    * an exception that isn't an Ash error (a crash), or another term, such as
      an action's `{:error, "boom"}`. Its `type` is `unknown_error`, without
      an `errorId`, instead of `internal_error`.
    * an Ash error without an `AshRpc.Error` impl. Its `type` is its
      underscored module name instead of `internal_error`.
    * an error whose impl raises. Its `type` is its underscored module name
      instead of `error`.

  Every other error is the same either way: its impl builds it, and
  `c:show_error_details?/0` and `c:show_policy_breakdowns?/0` decide how much
  it says.

  For development: it can expose internals.
  """
  @callback show_raised_errors?() :: boolean()

  @doc """
  When `true`, a policy error's `message` is Ash's policy breakdown instead of
  `"forbidden"`.
  """
  @callback show_policy_breakdowns?() :: boolean()

  @doc """
  Whether an exception raised while handling a request becomes a wire error.

  When `true` (the default), the client gets a failure response for it
  (`internal_error` for an exception that isn't an Ash error), and the
  exception still reaches the app's own error reporting:

    * `AshRpc.Plug` sends that response with the exception's
      `Plug.Exception.status/1` (500 for most), then reraises the exception
      with its stacktrace, so `Plug.ErrorHandler`, Phoenix and error trackers
      that wrap the endpoint (such as `Sentry.PlugCapture`) see it. They don't
      send a second response: the connection is already sent.
    * `AshRpc.run_action/4`, `AshRpc.validate_action/4`,
      `AshRpc.parse_action/4` and `AshRpc.Channel` log it with its stacktrace,
      and as `crash_reason` metadata, and return the response, so a channel
      keeps running.

  When `false`, nothing is rescued: the exception propagates from all of
  them, and a channel process crashes.
  """
  @callback rescue_exceptions?() :: boolean()

  @doc """
  `details.hint` on request errors that a client generated from an older
  manifest could cause: unknown actions, fields or inputs, a missing `fields`
  or `identity`, disabled filter or sort, denied loads, … (the types marked
  *(hint)* in `AshRpc.ErrorBuilder`). Only sent when
  `c:show_error_details?/0` is `true`. Return `nil` to omit the hint.
  """
  @callback stale_client_hint() :: String.t() | nil

  @doc """
  The default for `c:stale_client_hint/0`. It names no client, but assumes
  one generated from the manifest; override the callback for hand-written
  clients.
  """
  @spec default_stale_client_hint() :: String.t()
  def default_stale_client_hint do
    "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes."
  end

  @doc """
  `details.suggestion` on `action_not_found` errors. Only sent when
  `c:show_error_details?/0` is `true`. Return `nil` to omit it.
  """
  @callback action_not_found_suggestion() :: String.t() | nil

  @doc "The default for `c:action_not_found_suggestion/0`."
  @spec default_action_not_found_suggestion() :: String.t()
  def default_action_not_found_suggestion,
    do: "Check that the action name matches a configured entrypoint"

  @doc """
  Whether error responses may carry developer text. Defaults to `false`,
  which keeps everything but the error itself from the client:

    * `details.suggestion`, `details.expected` and `details.hint` are removed
      from every error, including those from the app's own `AshRpc.Error`
      impls, the `action_not_found` suggestion of
      `c:action_not_found_suggestion/0` and the hint of
      `c:stale_client_hint/0`. Other `details` keys stay.
    * Built-in impls that would build their message from the exception
      (`Exception.message/1`) send a fixed one instead: `"%{field} is invalid"`
      for `Ash.Error.Changes.InvalidAttribute` and the `InvalidArgument`
      errors, `"Invalid changes"` for `Ash.Error.Changes.InvalidChanges` (or
      `"%{field} is invalid"`, naming its first field, when it has fields),
      `"Not found"`, `"Invalid keyset"`, `"Invalid pagination"`,
      `"Invalid primary key"` and, with AshAuthentication, `"Invalid token"`.
      A `message` already set on the error is sent as it is: usually the
      app's (a validation's message), but Ash sets some itself, such as the
      one for a change that can't run atomically.

  Both happen before the error handlers run, so a handler sees the result
  and may add details back. `c:show_policy_breakdowns?/0` `true` still sends
  the policy breakdown, and `c:show_raised_errors?/0` `true` the message of an
  error that would otherwise be withheld.

  Return `true` to send both, usually in development only:

      def show_error_details?, do: Application.get_env(:my_app, :rpc_debug_errors?, false)
  """
  @callback show_error_details?() :: boolean()

  @optional_callbacks show_error_details?: 0

  defmacro __using__(opts) do
    manifest_module = Keyword.get(opts, :manifest)

    quote do
      @behaviour AshRpc.Profile

      if unquote(manifest_module) do
        @impl AshRpc.Profile
        def manifest, do: AshRpc.Manifest.fetch!(unquote(manifest_module))
        defoverridable manifest: 0
      end

      @impl AshRpc.Profile
      def error_handler(_domain), do: AshRpc.DefaultErrorHandler

      @impl AshRpc.Profile
      def show_raised_errors?, do: false

      @impl AshRpc.Profile
      def show_policy_breakdowns?, do: false

      @impl AshRpc.Profile
      def rescue_exceptions?, do: true

      @impl AshRpc.Profile
      def stale_client_hint, do: AshRpc.Profile.default_stale_client_hint()

      @impl AshRpc.Profile
      def action_not_found_suggestion, do: AshRpc.Profile.default_action_not_found_suggestion()

      @impl AshRpc.Profile
      def show_error_details?, do: false

      defoverridable error_handler: 1,
                     show_raised_errors?: 0,
                     show_policy_breakdowns?: 0,
                     rescue_exceptions?: 0,
                     stale_client_hint: 0,
                     action_not_found_suggestion: 0,
                     show_error_details?: 0
    end
  end
end
