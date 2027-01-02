<!--
SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# AshRpc

A client-agnostic RPC runtime for [Ash](https://hexdocs.pm/ash). It turns a
wire request (`%{"action" => …, "input" => …, "fields" => …}`) into an Ash
action call and returns a response map formatted for the client. It has no
code generation and no DSL. It is built for extensions that expose Ash
resources to a client, for example a generator of typed client code.

## Who this is for

ash_rpc is for extension authors. An extension decides which actions go on
the wire and what the client calls them. ash_rpc then runs the requests:
field selection, filtering, sorting, pagination, input validation and error
formatting.

App developers normally get ash_rpc through such an extension, and configure
the extension instead.

## Installation

Add `ash_rpc` to your dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:ash_rpc, "~> 0.5.0"}
  ]
end
```

The transports and some error mappings need optional dependencies (see
[Optional dependencies](#optional-dependencies)).

> #### Versions before 0.2.0 {: .warning}
>
> `ash_rpc` 0.1.0 to 0.1.3 on Hex are an earlier, unrelated package (a tRPC
> integration for Ash) whose name was handed over to this library. This
> library starts at 0.2.0 and shares no code or API with them. If you depend
> on 0.1.x, pin `~> 0.1.0` so that `mix deps.update` doesn't move you to this
> library.

## Wiring an extension

An extension wires ash_rpc in four steps. The
[extension guide](documentation/building-an-extension.md) covers each one in
depth.

**1. A mapping source** (`AshRpc.MappingSource`) gives the client-facing
names, which resources are exposed, and which manifest entrypoints go on the
wire. ash_rpc calls it while it decorates the manifest.

```elixir
defmodule MyExt.MappingSource do
  @behaviour AshRpc.MappingSource

  @impl true
  def output_formatter, do: :camel_case

  @impl true
  def exposed_resource?(resource), do: MyExt.Resource in Spark.extensions(resource)

  # Client-name overrides only; every other name comes from the output formatter.
  @impl true
  def field_names(_resource), do: %{}

  @impl true
  def argument_names(_resource, _action), do: %{}

  @impl true
  def type_field_names(_type), do: nil

  # One wire entrypoint per manifest entrypoint, or nil to keep it off the wire.
  @impl true
  def entrypoint(%Ash.Info.Manifest.Entrypoint{config: %{my_ext: %{name: name}}} = e) do
    %AshRpc.Entrypoint{name: name, resource: e.resource, action: e.action.name}
  end

  def entrypoint(_entrypoint), do: nil
end
```

**2. A decorated manifest.** Generate an `Ash.Info.Manifest` and decorate it
with `AshRpc.Manifest.Decorator.decorate/3`. Decoration computes every client
name once, and raises `AshRpc.Manifest.NameCollisionError` or
`AshRpc.Manifest.UntypedStructError` when the contract can't be served.

```elixir
defmodule MyExt.Manifest do
  def manifest do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        {:ok, manifest} =
          Ash.Info.Manifest.Generator.generate(
            otp_app: :my_app,
            action_entrypoints: [
              %{resource: MyApp.Blog.Post, action: :read, config: %{my_ext: %{name: "list_posts"}}}
            ]
          )

        manifest = AshRpc.Manifest.Decorator.decorate(manifest, MyExt.MappingSource)
        :persistent_term.put(__MODULE__, manifest)
        manifest

      manifest ->
        manifest
    end
  end
end
```

**3. A profile** (`AshRpc.Profile`) names the manifest and holds the runtime
settings: error handlers, whether error details, raised errors and policy
breakdowns are shown, and the hint texts. Every callback has a default.

```elixir
defmodule MyExt.RpcProfile do
  use AshRpc.Profile, manifest: MyExt.Manifest
end
```

**4. A transport.** Call `AshRpc.run_action/4` and `AshRpc.validate_action/4`
with the profile, or use the Plug and channel adapters:

```elixir
# A Phoenix controller (the params must already be parsed)
def run(conn, _params), do: AshRpc.Plug.run(conn, MyExt.RpcProfile)
def validate(conn, _params), do: AshRpc.Plug.validate(conn, MyExt.RpcProfile)

# A Phoenix channel that handles the "run" and "validate" events
defmodule MyAppWeb.RpcChannel do
  use Phoenix.Channel
  use AshRpc.Channel, profile: MyExt.RpcProfile

  def join("rpc:" <> _, _payload, socket), do: {:ok, socket}
end

# A direct call, with the actor (and tenant, if any) set explicitly
AshRpc.run_action(MyExt.RpcProfile, %AshRpc.Context{actor: user}, params)
```

## The wire contract

A request is a map whose keys are client names under the output formatter:
`action`, `input`, `fields`, `identity`, `getBy`, `filter`, `sort`, `page`,
`tenant` and `metadataFields` (shown here under `:camel_case`).

```json
{
  "action": "list_posts",
  "fields": ["id", "title", {"author": ["name"]}],
  "filter": {"viewCount": {"greaterThan": 10}},
  "sort": "-viewCount,title",
  "page": {"limit": 20, "offset": 0}
}
```

The response is always a map, never a tuple, with keys under the output
formatter:

```json
{
  "success": true,
  "data": {
    "results": [{"id": "…", "title": "Hello", "author": {"name": "Ann"}}],
    "hasMore": false,
    "limit": 20,
    "offset": 0,
    "count": null,
    "type": "offset"
  }
}
```

```json
{
  "success": false,
  "errors": [
    {
      "type": "action_not_found",
      "message": "RPC action %{actionName} not found",
      "shortMessage": "Action not found",
      "vars": {"actionName": "list_postz"},
      "fields": [],
      "path": [],
      "details": {}
    }
  ]
}
```

A `message` is a template: the client fills its `%{name}` placeholders from
`vars`. `AshRpc.Plug` responds 200 in both cases, and a channel replies
`{:ok, response}`. Only an exception raised while handling the request gets
another status from `AshRpc.Plug`, usually 500. The
[wire protocol](documentation/wire-protocol.md) page describes every param,
the field selection syntax, the response shapes and the error object.

## Errors

- Ash errors become error maps through the `AshRpc.Error` protocol. ash_rpc
  implements it for the Ash errors a request commonly causes; implement it
  for your own exceptions.
- A profile can pick an `AshRpc.ErrorHandler` per domain to rewrite or drop
  errors. `AshRpc.DefaultErrorHandler` returns them unchanged. The errors
  ash_rpc builds from a malformed request skip the handlers, apart from
  those inside a `filter` or `sort` value (see `AshRpc.ErrorHandler`).
- `AshRpc.ErrorBuilder` lists the error types ash_rpc returns for a request
  it rejects.
- An exception raised while handling a request becomes a failure response
  (`internal_error` with an `errorId`, logged server-side, unless it's an Ash
  error). `AshRpc.Plug` sends it with the exception's status, 500 for most,
  then reraises it, so the app's error reporting sees it; the channel and
  direct calls log it, with `crash_reason` metadata.
  A profile's `rescue_exceptions?/0` returning `false` lets it propagate
  instead.
- Errors carry no text for developers by default. A profile's
  `show_error_details?/0` returning `true` adds suggestions, hints and Ash's
  own messages, for development.

## Optional dependencies

`plug`, `phoenix` and `ash_authentication` are optional. These parts of
ash_rpc only compile when the dependency is present:

- `AshRpc.Plug` and `AshRpc.Context.from_conn/1` need `plug`.
- `AshRpc.Channel` and `AshRpc.Context.from_socket/1` need `phoenix`.
- The `AshRpc.Error` impls for AshAuthentication's `AuthenticationFailed`
  and `InvalidToken` errors need `ash_authentication`.

After adding one of them to a project that has already compiled ash_rpc,
recompile it with `mix deps.compile ash_rpc --force`.

## Where to go next

- [Building an extension](documentation/building-an-extension.md): the
  wiring in depth, transports, untyped structs, and the toolkit.
- [Wire protocol](documentation/wire-protocol.md): what a client sends and
  receives.
- Running requests: `AshRpc`, `AshRpc.Plug`, `AshRpc.Channel`,
  `AshRpc.Context`.
- Extension behaviours: `AshRpc.MappingSource`, `AshRpc.Profile`,
  `AshRpc.Entrypoint`.
- Manifest decoration: `AshRpc.Manifest.Decorator`, `AshRpc.Manifest`,
  `AshRpc.Manifest.Custom`.
- Extension toolkit, for extensions that build their own endpoints or
  generate client code: `AshRpc.Runtime`, `AshRpc.Introspection`,
  `AshRpc.ClientNames`, `AshRpc.FieldFormatter`, `AshRpc.ValueFormatter`,
  `AshRpc.RequestedFieldsProcessor`, `AshRpc.FilterInput`,
  `AshRpc.ResultProcessor` and `AshRpc.Case`.

## License

MIT. See `LICENSES/MIT.txt`.
