<!--
SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# Building an extension

This guide is for authors of extensions that expose Ash actions to a client
through ash_rpc. The [README](../README.md) shows the four wiring steps in
short. This guide explains each one and the parts of ash_rpc an extension
can build on. The [wire protocol](wire-protocol.md) describes what the
client sends and receives.

## Concepts

- **The manifest** is an `Ash.Info.Manifest`: the resources, types and action
  entrypoints of an app, as Ash's manifest generator describes them.
- **Decoration** writes ash_rpc's view of the manifest under
  `manifest.custom.ash_rpc`: every client name (forward and reverse), the wire
  entrypoints by name, the request vocabulary, and lookups by module. It is
  driven by the extension's mapping source. It runs once, when the extension
  builds its manifest, and is pure: manifest in, manifest out.
- **The runtime** (`AshRpc.Runtime`) is built per request from the profile's
  decorated manifest. Requests only read the decoration. The mapping source is
  never called per request, with one exception: its
  `c:AshRpc.MappingSource.type_field_names/1` is the fallback for a type
  missing from the manifest's type lookup, or decorated without overrides.

So everything client-specific is decided at decoration, and a request never
parses a client name with a formatter: names are matched exactly against the
decorated reverse maps.

## Writing a mapping source

An `AshRpc.MappingSource` answers these questions. Each callback's doc has
the details.

- `c:AshRpc.MappingSource.output_formatter/0`: how internal names become
  client names. `:camel_case`, `:snake_case`, `:pascal_case`, or
  `{module, fun}` / `{module, fun, extra_args}` returning a string. A custom
  formatter gets atoms and strings, and also runs on every request for the
  response and error keys.
- `c:AshRpc.MappingSource.exposed_resource?/1`: which resources are part of
  the client contract. Exposure is strict: a relationship to an unexposed
  resource can't be selected or filtered. Embedded resources the source
  doesn't expose are still decorated, with formatter-only names, so they stay
  selectable as attributes.
- `c:AshRpc.MappingSource.field_names/1`,
  `c:AshRpc.MappingSource.argument_names/2` and
  `c:AshRpc.MappingSource.type_field_names/1`: client-name overrides, used
  verbatim. Return only the overrides (`%{}`, or `nil` for a type without
  any); every other name comes from the output formatter. Use them for names
  the formatter can't produce, such as `is_active?: "isActive"`.
- `c:AshRpc.MappingSource.entrypoint/1`: the wire contract for one manifest
  entrypoint, as an `AshRpc.Entrypoint`, or `nil` to keep it off the wire.
- `c:AshRpc.MappingSource.custom_type_fields/1` and
  `c:AshRpc.MappingSource.custom_type_fields_hint/1` (optional): field
  declarations for custom `use Ash.Type` modules (see
  [Untyped structs and undeclared custom types](#untyped-structs-and-undeclared-custom-types)).

### Entrypoints

The manifest generator passes each action entrypoint's `config` through
untouched, so an extension puts its own settings there and reads them back in
`entrypoint/1`:

```elixir
@impl true
def entrypoint(%Ash.Info.Manifest.Entrypoint{config: %{my_ext: config}} = e) do
  %AshRpc.Entrypoint{
    name: config.name,
    domain: config.domain,
    resource: e.resource,
    action: e.action.name,
    get_by: Map.get(config, :get_by, []),
    load_restrictions: Map.get(config, :load_restrictions, :none)
  }
end

def entrypoint(_entrypoint), do: nil
```

The `AshRpc.Entrypoint` fields decide how the action is served: one record
or a list (`get?`, `get_by`), how an update or destroy finds its target
(`identities`, `read_action`), whether `filter` and `sort` are allowed,
which loads are allowed (`load_restrictions`), and which action metadata
the client may request. `domain` is passed to every Ash call the request
makes, and selects the profile's error handler. Wire names must be unique.

## Building and caching the manifest

```elixir
{:ok, manifest} =
  Ash.Info.Manifest.Generator.generate(
    otp_app: :my_app,
    action_entrypoints: [
      %{resource: MyApp.Blog.Post, action: :read, config: %{my_ext: %{name: "list_posts", domain: MyApp.Blog}}}
    ]
  )

manifest = AshRpc.Manifest.Decorator.decorate(manifest, MyExt.MappingSource)
```

`AshRpc.Manifest.Decorator.decorate/3` takes options for extensions whose
declarations need state: `:output_formatter`, `:custom_type_fields`,
`:custom_type_fields_hint` and `:extra_types`. It raises when the contract
can't be served:

- `AshRpc.Manifest.NameCollisionError` when two fields, inputs or metadata
  fields get the same client name.
- `AshRpc.Manifest.UntypedStructError` for an untyped struct or an
  undeclared map-like custom type (below).
- `ArgumentError` for a formatter that doesn't return a string, client-name
  overrides that aren't a map (or keyword list) of atoms to strings, an
  `entrypoint/1` return that isn't an `%AshRpc.Entrypoint{}` or `nil`, a
  wire entrypoint with a non-string or duplicate name, on an unexposed
  resource (generic actions excepted), with a malformed `load_restrictions`
  (an empty nested tree such as `[comments: []]` included) or with
  `exposed_metadata_fields` the action doesn't have, a `custom_type_fields:` option that isn't a 1-arity function,
  or an invalid custom type declaration.

Generating and decorating walks the whole app, so do it once and cache the
result. The profile reads the manifest on every request with
`AshRpc.Manifest.fetch!/1`, which takes either a module that exports
`manifest/0` (cache in `:persistent_term`, for example) or a Spark DSL module
that persists the decorated manifest under `:manifest` at compile time.

An extension that changes the decorated manifest itself (its own decoration
pass, say) must call `AshRpc.Manifest.put_lookups/1` afterwards, so the
lookups match. Types that never enter the manifest but whose input keys
should still resolve are decorated with
`AshRpc.Manifest.Decorator.decorate_type/4`.

## Profiles

An `AshRpc.Profile` is the runtime configuration. `use AshRpc.Profile,
manifest: MyExt.Manifest` defines every callback with its default, and each
can be overridden:

```elixir
defmodule MyExt.RpcProfile do
  use AshRpc.Profile, manifest: MyExt.Manifest

  @impl true
  def error_handler(MyApp.Accounts), do: MyApp.Accounts.RpcErrorHandler
  def error_handler(_domain), do: AshRpc.DefaultErrorHandler

  # Only sent when show_error_details?/0 is true.
  @impl true
  def stale_client_hint, do: "Generate the client again from the current manifest."
end
```

- `c:AshRpc.Profile.error_handler/1` gets the entrypoint's `domain` for
  errors from running or validating the action, returned or raised. It is for
  an app's own wording, translation or error codes, which can differ per
  domain; the defaults already keep internals from the client. It gets `nil`
  for an exception raised while the request is parsed, for
  `AshRpc.error_response/3` and for an entrypoint without a domain, so keep a
  clause for any other domain, as above.
  See `AshRpc.ErrorHandler` for which errors reach a handler: of the ones
  ash_rpc finds while parsing a request, only the errors inside a `filter`
  or `sort` value do, with the entrypoint's domain.
- `c:AshRpc.Profile.show_raised_errors?/0` (default `false`) sends the
  exception's own message for errors that are otherwise withheld: crashes and
  other unknown errors, Ash errors without an `AshRpc.Error` impl, and errors
  whose impl raises. Every other error is the same either way, so client code
  that checks `type` sees the same known errors in development and production.
- `c:AshRpc.Profile.show_policy_breakdowns?/0` (default `false`) makes a
  policy error's message Ash's policy breakdown.
- Both expose internals. Enable them in development only.
- `c:AshRpc.Profile.rescue_exceptions?/0` (default `true`) turns an
  exception raised while handling a request into a failure response.
  `AshRpc.Plug` sends that response with the exception's status
  (`Plug.Exception.status/1`, 500 for most) and then reraises the exception,
  so the app's error reporting still sees it; the channel and the direct calls
  log it, with `crash_reason` metadata, and return the response. When `false`,
  the exception propagates from every transport instead.
- `c:AshRpc.Profile.stale_client_hint/0` and
  `c:AshRpc.Profile.action_not_found_suggestion/0` are texts added to request
  errors when details are shown. The default hint assumes a client generated
  from the manifest; override it for hand-written clients, or return `nil` to
  leave it out.
- `c:AshRpc.Profile.show_error_details?/0` (default `false`) decides whether
  errors may carry developer text: `details.suggestion`, `details.expected`,
  `details.hint`, and Ash's own messages, which can name internal fields or
  echo the value sent. When `false`, those details are removed from every
  error and the built-in errors that would send Ash's message send a fixed
  one, such as `"%{field} is invalid"` or `"Not found"`. A message already set
  on an error is sent as it is: usually the app's, such as a validation's,
  though Ash sets a few itself for a misconfigured resource (a change that
  can't run atomically, say).

### Errors in development

The defaults show clients no implementation details
([CWE-209](https://cwe.mitre.org/data/definitions/209.html)). An app can show
more while developing, behind one switch of its own:

```elixir
defmodule MyApp.RpcProfile do
  use AshRpc.Profile, manifest: MyExt.Manifest

  @impl true
  def show_error_details?, do: debug_errors?()

  @impl true
  def show_policy_breakdowns?, do: debug_errors?()

  @impl true
  def show_raised_errors?, do: debug_errors?()

  # config/dev.exs: config :my_app, rpc_debug_errors?: true
  defp debug_errors?, do: Application.get_env(:my_app, :rpc_debug_errors?, false)
end
```

With the defaults a client gets each error's `type`, a fixed message or the
one set on the error (a validation's message, say), `vars`, `fields`, `path`,
and the `details` keys that are data, such as `reason` or `allowedFields`. An
`internal_error` keeps its `errorId` for support. The error handlers see the
reduced errors and may add details back.

An extension can define one profile and let apps override it, or ask each
app to define its own.

## Transports

- **Plug.** `AshRpc.Plug.run/2` and `AshRpc.Plug.validate/2` take the
  request from `conn.params`, so a JSON parser must have run. The actor,
  tenant and Ash context come from `Ash.PlugHelpers` (`set_actor/2`,
  `set_tenant/2`, `set_context/2`). They respond 200 with JSON, for
  failures too. They raise instead for untyped data that Jason can't encode,
  and for an undecorated manifest. An exception raised while handling the
  request is answered with its status (`Plug.Exception.status/1`, 500 for
  most) and its failure response, and then reraised, so `Plug.ErrorHandler`,
  Phoenix and error trackers see it without sending a second response (see
  `c:AshRpc.Profile.rescue_exceptions?/0`).
- **Phoenix channels.** `use AshRpc.Channel, profile: MyExt.RpcProfile`
  handles the `"run"` and `"validate"` events and replies `{:ok, response}`.
  The actor, tenant and context come from the `:ash_actor`, `:ash_tenant`
  and `:ash_context` socket assigns. The injected `handle_in/3` has a
  catch-all, so for other events call `AshRpc.Channel.run/3` from your own
  `handle_in/3` instead.
- **Direct calls.** `AshRpc.run_action/4` and `AshRpc.validate_action/4` take
  a conn, a socket or an `%AshRpc.Context{}`. Their options replace the
  profile's manifest (`:manifest`) or run an entrypoint the extension built
  itself (`:entrypoint`), for actions it serves without a wire name.

A `tenant` request param overrides the transport's tenant on every
transport. For errors raised outside a request (an auth step in the
endpoint, say), `AshRpc.error_response/3` and `AshRpc.failure_response/3`
build the same failure response.

## Untyped structs and undeclared custom types

A client can only select, name and filter what the manifest gives a shape.
Decoration therefore raises `AshRpc.Manifest.UntypedStructError` when a wire
entrypoint's inputs, return, records or exposed metadata reach:

- a `:struct` without field types: no `fields` constraint, or `fields: []`
  without an Ash type or resource as its `instance_of`;
- a map-like custom type (`storage_type :map`, or `composite?/1` true) whose
  fields nobody declared.

The fixes are on the app's side: an `Ash.TypedStruct`, a NewType over
`:struct` with `fields`, `instance_of` a resource, or an unconstrained
`:map`, which is sent as produced. The error message lists them.

For custom types the extension can help. Its
`c:AshRpc.MappingSource.custom_type_fields/1` (or `decorate/3`'s
`custom_type_fields:` option) returns field specs for a custom type module,
and decoration then treats the type as a typed map everywhere. Return `nil`
for types that need no declaration. `custom_type_fields_hint/1` adds the
extension's own advice to the error, such as where the app declares fields.

Entrypoints the extension serves itself (`entrypoint/1` returned `nil`) are
not checked by decoration. Check them with
`AshRpc.Manifest.Decorator.check_untyped_structs!/4`, and check other types
with `AshRpc.Introspection.find_untyped_struct/2`.
`AshRpc.Manifest.UntypedStructError.details/3` words the explanation for
the extension's own errors.

## Building on the toolkit

The "Extension toolkit" modules let an extension do what the pipeline does,
outside a request: in its own endpoints, push messages, or code generation.
Each takes a runtime, which `AshRpc.Runtime.from_manifest/2` builds from a
decorated manifest without a profile.

```elixir
runtime = AshRpc.Runtime.from_manifest(MyExt.Manifest.manifest())

# Format a value the way a response carries it: client names, declared
# fields only. Here a whole record; unloaded relationships become nil.
AshRpc.ValueFormatter.format(post, MyApp.Blog.Post, [], :output, runtime)

# Format client input for a type, with the rules action inputs follow
action = AshRpc.Introspection.get_action!(runtime, MyApp.Blog.Post, :create)
settings = Enum.find(action.inputs, &(&1.name == :settings))
{:ok, input} = AshRpc.ValueFormatter.format_input(%{"themeName" => "dark"}, settings.type, runtime)

# Resolve a client name to its internal atom
{:ok, :view_count} = AshRpc.ClientNames.resource_field(runtime, MyApp.Blog.Post, "viewCount")

# Check a stored field selection against the manifest
{:ok, {_select, _load, _template}} =
  AshRpc.RequestedFieldsProcessor.process(runtime, MyApp.Blog.Post, :read, ["id", %{"author" => ["name"]}])

# Walk a type tree with your own rule: the first union the input can reach
AshRpc.Introspection.find_type(settings.type, runtime, &(&1.kind == :union))

# The casing conversions the built-in formatters use
AshRpc.Case.snake_to_camel_case(:view_count)
#=> "viewCount"
```

- `AshRpc.ValueFormatter.format/5` on a whole record emits every
  relationship loaded on it, including relationships to resources the
  mapping source doesn't expose. Strict exposure applies only to field
  selection (`AshRpc.RequestedFieldsProcessor` and requests), so load only
  what the client may see before formatting a record.
- `AshRpc.Introspection` also answers pagination and metadata questions
  about an action, and the filter and sort rules a client generator must
  follow (`filter_value_kind/2`, `filter_operator_allowed?/3`,
  `sort_field_status/3`, `sortable_field?/3`).
- `AshRpc.Manifest` and `AshRpc.Manifest.Custom` read what decoration wrote:
  entrypoints, lookups, client names of resources and types.
- `AshRpc.FieldFormatter` formats a single name with a formatter.

## Testing an extension

Test the extension through its transport functions, and assert on the
response maps: they are what the client gets, before JSON encoding. Values
that encoding turns into strings are still Elixir terms here, such as a
page's `"type"`, which is the atom `:offset` or `:keyset`.

```elixir
test "lists posts with the selected fields" do
  params = %{"action" => "list_posts", "fields" => ["title"]}

  assert %{"success" => true, "data" => [%{"title" => "Hello"}]} =
           AshRpc.run_action(MyExt.RpcProfile, %AshRpc.Context{actor: user}, params)
end
```

- `AshRpc.validate_action/4` checks a request without running it. It can
  succeed where `run_action/4` fails (see its docs), so test both.
- `AshRpc.parse_action/4` runs only the request's first stage and returns
  the errors `run_action/4` would give for its shape (field selection,
  input keys, params). Use it to check that the requests a generated client
  allows are the ones the runtime accepts, without running actions.
- To vary the output formatter, decorate a fresh manifest with
  `output_formatter:`, or call `AshRpc.Manifest.redecorate/2` (which
  re-applies only that option), and pass it as the `:manifest` option.
  Don't change a cached manifest.
- Decoration errors are plain exceptions: build the manifest in the test and
  use `assert_raise AshRpc.Manifest.UntypedStructError, fn -> … end`.
- An `AshRpc.Error` impl defined in a test file (`.exs`) is only used when
  protocols aren't consolidated in tests:
  `consolidate_protocols: Mix.env() != :test` in `mix.exs`.
