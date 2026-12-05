# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Context do
  @moduledoc """
  Actor, tenant and Ash context for one RPC call, independent of transport.

  Build one yourself, or let `from_source/1` read it from a `Plug.Conn` or a
  `Phoenix.Socket`:

      %AshRpc.Context{actor: current_user, tenant: "org_1", context: %{source: :job}}

  `transport` records where it came from: `:http`, `:channel`, or `:direct`
  (the default) for one built by hand.

  A `tenant` request param overrides this tenant on every transport. A param
  that isn't a string, an integer or an atom, or is `true` or `false` (JSON
  booleans), is rejected (`invalid_tenant_type`). A string, an integer or
  another atom (from a server-side caller) goes to Ash unchecked, so an
  invalid or unauthorized tenant surfaces as a normal Ash or policy error.
  The transport's own tenant isn't checked.

  `from_conn/1`, `from_socket/1` and the conn and socket clauses of
  `from_source/1` exist only when plug or phoenix is a dependency.
  """

  @typedoc "The actor, tenant and Ash context of one request, and the transport it came from."
  @type t :: %__MODULE__{
          actor: term(),
          tenant: term(),
          context: map(),
          transport: :http | :channel | :direct
        }
  defstruct [:actor, :tenant, context: %{}, transport: :direct]

  @doc """
  The context for a `Plug.Conn`, a `Phoenix.Socket` or an `AshRpc.Context`
  (returned as is).

      AshRpc.Context.from_source(conn)
      #=> %AshRpc.Context{actor: …, tenant: …, context: …, transport: :http}
  """
  @spec from_source(t() | struct()) :: t()
  def from_source(%__MODULE__{} = ctx), do: ctx

  if Code.ensure_loaded?(Plug.Conn) do
    def from_source(%Plug.Conn{} = conn), do: from_conn(conn)
  end

  if Code.ensure_loaded?(Phoenix.Socket) do
    def from_source(%Phoenix.Socket{} = socket), do: from_socket(socket)
  end

  if Code.ensure_loaded?(Plug.Conn) do
    @doc """
    Reads the actor, tenant and context `Ash.PlugHelpers` set on `conn`
    (`get_actor/1`, `get_tenant/1`, `get_context/1`).

        AshRpc.Context.from_conn(Ash.PlugHelpers.set_actor(conn, user)).actor
        #=> user
    """
    @spec from_conn(Plug.Conn.t()) :: t()
    def from_conn(%Plug.Conn{} = conn) do
      %__MODULE__{
        actor: Ash.PlugHelpers.get_actor(conn),
        tenant: Ash.PlugHelpers.get_tenant(conn),
        context: Ash.PlugHelpers.get_context(conn) || %{},
        transport: :http
      }
    end
  end

  if Code.ensure_loaded?(Phoenix.Socket) do
    @doc """
    Reads the socket's `:ash_actor`, `:ash_tenant` and `:ash_context` assigns.

        AshRpc.Context.from_socket(assign(socket, :ash_actor, user)).actor
        #=> user
    """
    @spec from_socket(Phoenix.Socket.t()) :: t()
    def from_socket(%Phoenix.Socket{assigns: assigns}) do
      %__MODULE__{
        actor: assigns[:ash_actor],
        tenant: assigns[:ash_tenant],
        context: assigns[:ash_context] || %{},
        transport: :channel
      }
    end
  end

  @doc false
  # Applies a request's `tenant` param (already checked by the pipeline); `nil`
  # keeps the transport's tenant.
  @spec put_tenant_param(t(), term()) :: t()
  def put_tenant_param(%__MODULE__{} = ctx, nil), do: ctx
  def put_tenant_param(%__MODULE__{} = ctx, tenant), do: %__MODULE__{ctx | tenant: tenant}
end
