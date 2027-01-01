# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

if Code.ensure_loaded?(Phoenix.Channel) do
  defmodule AshRpc.Channel do
    @moduledoc """
    Injects RPC event handlers into a Phoenix channel:

        defmodule MyAppWeb.RpcChannel do
          use Phoenix.Channel
          use AshRpc.Channel, profile: MyApp.RpcProfile

          def join("rpc:" <> _, _payload, socket), do: {:ok, socket}
        end

    `profile:` is required and is the only option. `use Phoenix.Channel` must
    come first. The app owns `join/3`, topics and socket auth.

    Handles `"run"` and `"validate"`, always replying
    `{:reply, {:ok, result}, socket}`: success or failure is in the body, and
    an exception while handling the request becomes a wire error, logged with
    its stacktrace and `crash_reason` metadata. Any other event gets
    `{:error, %{reason: "Unknown event: …", payload: …}}`. Three things crash
    the channel instead: a manifest without `custom.ash_rpc` decoration (the
    `ArgumentError` from `AshRpc.run_action/4`), untyped data Jason can't
    encode, since Phoenix encodes the reply in the channel process, and any
    exception while handling the request under the profile's
    `c:AshRpc.Profile.rescue_exceptions?/0` `false`.

    Actor, tenant and Ash context come from the socket's `:ash_actor`,
    `:ash_tenant` and `:ash_context` assigns; a `tenant` param overrides the
    tenant.

    The injected `handle_in/3` includes a catch-all, so don't define further
    `handle_in/3` clauses. For extra events, skip the macro and call
    `run/3` / `validate/3` from your own `handle_in/3`.
    """

    defmacro __using__(opts) do
      profile = Keyword.fetch!(opts, :profile)

      quote do
        @impl true
        def handle_in("run", params, socket),
          do: {:reply, {:ok, AshRpc.Channel.run(unquote(profile), socket, params)}, socket}

        def handle_in("validate", params, socket),
          do: {:reply, {:ok, AshRpc.Channel.validate(unquote(profile), socket, params)}, socket}

        def handle_in(event, payload, socket),
          do: {:reply, {:error, %{reason: "Unknown event: #{event}", payload: payload}}, socket}
      end
    end

    @doc """
    Runs `params` with `AshRpc.run_action/4` for the socket's actor, tenant
    and context, and returns the response map.

        def handle_in("rpc_run", params, socket),
          do: {:reply, {:ok, AshRpc.Channel.run(MyApp.RpcProfile, socket, params)}, socket}
    """
    @spec run(module(), Phoenix.Socket.t(), map()) :: map()
    def run(profile, socket, params), do: AshRpc.run_action(profile, socket, params)

    @doc """
    Checks `params` with `AshRpc.validate_action/4` for the socket's actor,
    tenant and context, and returns the response map.

        AshRpc.Channel.validate(MyApp.RpcProfile, socket, params)
    """
    @spec validate(module(), Phoenix.Socket.t(), map()) :: map()
    def validate(profile, socket, params), do: AshRpc.validate_action(profile, socket, params)
  end
end
