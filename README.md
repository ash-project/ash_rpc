<!--
SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# AshRpc

Client-agnostic RPC runtime for [Ash](https://hexdocs.pm/ash).

An extension decorates an `Ash.Info.Manifest` with `AshRpc.Manifest.Decorator`
(driven by an `AshRpc.MappingSource`), defines an `AshRpc.Profile`, and mounts
an endpoint that calls `AshRpc.run_action/4` / `AshRpc.validate_action/4`, or
uses `AshRpc.Plug` / `AshRpc.Channel`.

`plug`, `phoenix` and `ash_authentication` are optional; `AshRpc.Plug`,
`AshRpc.Channel` and the `AshRpc.Error` impls for AshAuthentication's errors
only compile when they are available.
