# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

if Code.ensure_loaded?(Plug.Conn) do
  defmodule AshRpc.Plug do
    @moduledoc """
    Runs an RPC request from a `Plug.Conn` and sends the JSON response, for
    example from Phoenix controller actions:

        def run(conn, _params), do: AshRpc.Plug.run(conn, MyApp.RpcProfile)
        def validate(conn, _params), do: AshRpc.Plug.validate(conn, MyApp.RpcProfile)

    The request is `conn.params`, so they must already be parsed (for example
    by `Plug.Parsers` with `:json`). Actor, tenant and Ash context come from
    `Ash.PlugHelpers` (`set_actor/2`, `set_tenant/2` and `set_context/2`
    earlier in the pipeline); a `tenant` param overrides the tenant.

    Responds with `application/json`, and 200 unless an exception was raised:
    success or failure is in the body, for an error the action returned too.
    Untyped data (an unconstrained `:map` or `:term`) is sent as the
    action produced it, so a value Jason can't encode raises from
    `Jason.encode_to_iodata!/1` (`Protocol.UndefinedError`, or
    `Jason.EncodeError` for a string that is not valid UTF-8). Under Phoenix or
    `Plug.ErrorHandler` that's a 500. So is a manifest without `custom.ash_rpc`
    decoration (the `ArgumentError` from `AshRpc.run_action/4`).

    An exception raised while handling the request is answered with its
    `Plug.Exception.status/1` and its failure response, as
    `AshRpc.run_action/4` returns it. The status is 500 unless the exception
    declares another, such as the 404 that `ash_phoenix` gives a record that
    wasn't found. The exception is then reraised with its stacktrace, so the
    app's error reporting (`Plug.ErrorHandler`, Phoenix, `Sentry.PlugCapture`)
    sees it; they find the response already sent and send no other. Its
    stacktrace isn't logged here: whatever catches it logs it. Only one line
    is, linking the two: the response's `errorId` with the exception's module
    and message. Under the profile's `c:AshRpc.Profile.rescue_exceptions?/0`
    `false`, it propagates before any response is sent.

    To pass options such as `:manifest` or `:entrypoint`, call
    `AshRpc.run_action/4` yourself and send its result.
    """

    @doc """
    Runs `conn.params` with `AshRpc.run_action/4` and sends the response.

        AshRpc.Plug.run(conn, MyApp.RpcProfile)
    """
    @spec run(Plug.Conn.t(), module()) :: Plug.Conn.t()
    def run(conn, profile), do: respond(conn, AshRpc.handle_run(profile, conn, conn.params, []))

    @doc """
    Checks `conn.params` with `AshRpc.validate_action/4` and sends the response.

        AshRpc.Plug.validate(conn, MyApp.RpcProfile)
    """
    @spec validate(Plug.Conn.t(), module()) :: Plug.Conn.t()
    def validate(conn, profile),
      do: respond(conn, AshRpc.handle_validate(profile, conn, conn.params, []))

    defp respond(conn, {:ok, body}), do: send_json(conn, 200, body)

    defp respond(conn, {:raised, body, exception, stacktrace}) do
      send_json(conn, Plug.Exception.status(exception), body)
      reraise exception, stacktrace
    end

    defp send_json(conn, status, body) do
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(status, Jason.encode_to_iodata!(body))
    end
  end
end
