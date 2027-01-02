<!--
SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# Request Pipeline

How a wire request becomes an Ash call and a client-formatted response: entry
points, the threaded `AshRpc.Runtime`, the transport-independent
`AshRpc.Context`, the four stages, native validation, transports, the `tenant`
param, top-level `filter`/`sort`/`page`, and get-style reads and identities.

What the decoration step puts in the manifest (entrypoints, client names,
formatters) is in [decoration](decoration.md). Field selection inside stage 1
is in [field selection](field-selection.md), value formatting in stage 4 is in
[formatting](formatting.md), and error maps are in [errors](errors.md).

## Entry points

| Function | Purpose |
|----------|---------|
| `AshRpc.run_action(profile, source, params, opts \\ [])` | Full four-stage run |
| `AshRpc.validate_action(profile, source, params, opts \\ [])` | Stage 1 plus native validation; nothing executes |
| `AshRpc.parse_action(profile, source, params, opts \\ [])` | Stage 1 only, in run mode (`fields` required as in `run_action`); `%{"success" => true}` or `run_action`'s failure response. For tests and tooling that check a client's request shapes (`test/parse_action_test.exs`) |
| `AshRpc.error_response(profile, reason, opts \\ [])`, `AshRpc.failure_response(profile, errors, opts \\ [])` | Failure envelopes for a pipeline reason / prebuilt error maps (see [errors](errors.md)) |

- `source` is a `Plug.Conn`, a `Phoenix.Socket` or an `%AshRpc.Context{}`.
  `AshRpc.Context.from_source/1` turns it into a context.
- `opts` (`@type opts` in `lib/ash_rpc.ex`):
  - `manifest:` a decorated `%Ash.Info.Manifest{}` that replaces the profile's
    manifest for this call (e.g. from `AshRpc.Manifest.redecorate/2`).
  - `entrypoint:` an `%AshRpc.Entrypoint{}` used instead of looking up
    `params["action"]`. This is how an extension runs a preset query that has
    no wire action (see `preset_fields` in [decoration](decoration.md)).
- Responses are always maps, never tuples: `%{"success" => true, "data" => …}`
  or `%{"success" => false, "errors" => [...]}`. Key casing comes from the
  output formatter. Mutations with exposed metadata add a `"metadata"` key
  ([action metadata](action-metadata.md)).
- Both functions build the runtime first (`Runtime.new/2`, the one
  `manifest/0` call of the request), then `rescue` the rest: they log the
  exception with its stacktrace, and as the `crash_reason` metadata error
  reporters look for, and return it as an `internal_error` failure
  response built from that runtime, so a crash inside the pipeline is still a
  wire error (`test/run_action_test.exs` "exceptions raised while handling a
  request"). The profile's `rescue_exceptions?/0` (default `true`) turns this
  off: under `false` nothing is rescued, and the exception propagates
  unlogged. `AshRpc.Plug` takes the rescued exception instead of the
  stacktrace log line and reraises it after responding (below); for an
  exception that isn't an Ash error, the `UnknownError` impl still logs its
  error id line. An undecorated manifest, or
  an exception from `manifest/0`, raises from the call itself, unlogged ("an
  undecorated manifest raises once, without logging it", "the manifest is
  read once for a request whose handling raises").

## `AshRpc.Runtime`

`AshRpc.Runtime.new(profile, opts \\ [])` resolves everything a request needs
once, and the struct is threaded through every stage on `Request.runtime`.
Runtime code never reads globals or app env (see `AGENTS.md` Rule 3).

| Field | Source |
|-------|--------|
| `profile` | The profile module (`nil` from `from_manifest/2`) |
| `manifest` | `opts[:manifest]`, else `profile.manifest/0` |
| `mapping_source`, `output_formatter`, `vocabulary` | `manifest.custom.ash_rpc` |
| `resource_lookup`, `type_lookup`, `action_lookup` | `manifest.custom.ash_rpc.lookups` |
| `entrypoints` | `manifest.custom.ash_rpc.entrypoints`, keyed by wire name |

- `new/2` raises `ArgumentError` naming the profile when the manifest has no
  `custom.ash_rpc` decoration (`test/runtime_test.exs` "an undecorated profile
  manifest raises ArgumentError naming the profile").
- `new/2` snapshots profile, formatters and lookups (`test/runtime_test.exs`
  "new/2 snapshots profile, formatters and lookups"); `manifest:` overrides the
  profile's manifest ("manifest: option overrides the profile's manifest").
- `AshRpc.Runtime.from_manifest(manifest, profile \\ nil)` builds one without a
  profile, for callers that only need lookups and formatters
  (`test/runtime_test.exs` "from_manifest/2 works without a profile").

## `AshRpc.Context`

Actor, tenant and Ash context for one call, independent of transport.

| Field | Default |
|-------|---------|
| `actor` | `nil` |
| `tenant` | `nil` |
| `context` | `%{}` |
| `transport` | `:direct` (`:http` from a conn, `:channel` from a socket) |

- `from_source/1` passes a context through and dispatches conns and sockets.
- `from_conn/1` reads `Ash.PlugHelpers.get_actor/1`, `get_tenant/1` and
  `get_context/1`.
- `from_socket/1` reads `socket.assigns[:ash_actor | :ash_tenant | :ash_context]`
  (context defaults to `%{}`).
- `put_tenant_param/2` overrides the tenant; `nil` keeps it.

`from_conn/1` and `from_socket/1` only exist when plug / phoenix are loaded.
`from_conn/1`, `from_socket/1` and `put_tenant_param/2` are covered in
`test/context_test.exs`; `from_source/1` is exercised through every
`run_action` call.

## The four stages

`lib/ash_rpc/pipeline.ex`. `run_action/4` runs all four; any `{:error, reason}`
short-circuits into `Pipeline.error_response/3`, which builds the error maps
(`AshRpc.ErrorBuilder` for pipeline reasons, `AshRpc.Errors` for Ash errors)
and formats them like a normal response.

### 1. `Pipeline.parse_request(runtime, ctx, params, opts \\ [])`

Returns `{:ok, %AshRpc.Request{}}` or `{:error, reason}`. The steps run in
order, and the first one that fails ends the parse, with two exceptions:
`input` errors (key misses and malformed union values) are collected into one
response, and `filter`/`sort` errors are collected on `Request.query_errors`
and reported when the query runs (step 9). Params that aren't a map (or are
a struct) fail before step 1 with `{:invalid_request_format, params}`, since a
channel payload can be any JSON value; nothing is logged. Its
`vars.received` is the value inspected, or only `%Module{}` for a struct (which
only a server-side caller can pass), so struct fields never reach the client.
In order:

1. Resolves every param key through the `:params` vocabulary (`getBy` →
   `:get_by`, `metadataFields` → `:metadata_fields` under `:camel_case`;
   `Input`, `Identity` under `:pascal_case`). A key that isn't a client name
   is dropped, like any unknown key; a missing input defaults to `%{}`.
2. Resolves the entrypoint: the `entrypoint:` option if given, else
   `runtime.entrypoints[params["action"]]`. A missing or empty action is
   `{:missing_required_parameter, :action}`; an unknown name is
   `{:action_not_found, name}`; an action that is not a string (a number, a
   list, a map, `true` or `false`) is `{:invalid_action_type, value}`. Other
   atoms are names from server-side callers.
3. Checks the `tenant` param (a string, integer or atom other than `true` and
   `false`, else `{:invalid_tenant_type, value}`) and applies it with
   `AshRpc.Context.put_tenant_param/2`.
4. Reads the action with `AshRpc.Introspection.get_action!(runtime, resource,
   action)`, then `augment_action/2` sets `action.get?` to true when the
   entrypoint has `get?: true` or a non-empty `get_by`.
5. Normalizes `entrypoint.load_restrictions` with
   `AshRpc.LoadRestrictions.normalize/1`.
6. Checks `fields`: required (`missing_required_parameter`,
   `invalid_fields_type`, `empty_fields_array`) for reads and for generic
   actions with a typed return; not required for create/update/destroy,
   generic actions returning an unconstrained map, or in validation mode,
   but `invalid_fields_type` there too when it is sent and is not a list.
7. Checks top-level `filter` / `sort` / `page` (see
   [below](#filter-sort-and-page)).
8. Processes fields with `AshRpc.RequestedFieldsProcessor.process/5`
   (atomize, select, build the extraction template, enforce load restrictions
   and nested filter/sort flags). Skipped in validation mode when no fields are
   sent. See [field selection](field-selection.md).
9. Formats `input` with `AshRpc.InputFormatter` ([formatting](formatting.md)):
   a key that isn't one of the action's client input names is
   `{:unknown_input, key}`, and a nested key that isn't a client name of its
   type is `{:unknown_input, key, path}`; all of them are collected, one error
   per key, before Ash runs (in `validate_action` too). Then resolves `getBy` keys (misses join
   `unexpected_get_by_fields`, reported as sent; a `getBy` that is not a map
   is `{:invalid_get_by_format, value}`, wire `invalid_get_by`), `page` keys (misses are
   `unknown_page_keys`, as sent), rewrites `filter` and `sort` with
   `AshRpc.FilterInput` (misses become `NoSuchField`/`NoSuchFilterPredicate`,
   rejected operator values `AshRpc.FilterInput.InvalidValue`, all on
   `Request.query_errors`, added to the read query), and resolves
   `metadataFields` through the entrypoint's `client_metadata_field_names`
   against `entrypoint.exposed_metadata_fields` (a non-list is
   `invalid_metadata_fields_type`; a `null`, boolean or number entry is an
   `unknown_metadata_fields` miss). A `getBy` sent to an entrypoint without
   `get_by` fields is `get_by_not_supported` (details below).

### 2. `Pipeline.execute_ash_action(request)`

Runs the Ash call with the request's actor, tenant and context, and the
entrypoint's domain (for a resource that names none itself), and returns the
raw Ash result (`{:ok, result}` or `{:error, error}`).

| Action type | What runs |
|-------------|-----------|
| `:read`, `action.get?` | `Ash.read_one/1` with select/load and the `getBy` filter. A nil result is `Ash.Error.Query.NotFound` unless `entrypoint.not_found_error?` is false |
| `:read` | `Ash.read/1` with select/load, `filter` (`Ash.Query.filter_input/2`), `sort` (`Ash.Query.sort_input/2`) and `page` |
| `:create` | `Ash.Changeset.for_create/4` with select/load, `Ash.create/1` |
| `:update` / `:destroy` | `Ash.bulk_update/4` / `Ash.bulk_destroy/4` over a query narrowed by the identity and limited to 1, with `read_action: entrypoint.read_action` when set. Zero matched records is `not_found` for both. Ash's batch-index prefix on bulk error paths (`[0]`) is dropped, so an update error has the same `path` as on `validate_action` |
| `:action` | `Ash.run_action/1`; a resource-returning action gets the requested loads applied with `Ash.load/3`; a bare `:ok` becomes `%{}` |

A create, update, destroy or generic action whose `request.load` carries
filter or sort errors on a relationship's load query (nested query options,
however deep, a calculation's nested load included) is refused before it runs:
Ash would see them only after the action's side effects. The errors get the
path a read reports them under, so the client sees the same `unknown_field`,
`unknown_filter_operator`, … with the same `path` (`test/filter_sort_test.exs`
"errors in nested query options outside a read").

Identity errors (`missing_identity`, `invalid_identity`) come from this stage,
when the bulk target query is built.

### 3. `Pipeline.process_result(ash_result, request)`

Returns `{:ok, data}` or passes `{:error, error}` through.

- Untyped generic returns (`Introspection.untyped_data_type?/2` on `returns`):
  the value as produced, with no field selection and no normalization.
- Typed-map generic returns: extracted against `action.returns` with the
  template.
- Everything else (records, lists, offset/keyset pages): `AshRpc.ResultProcessor.process/4`
  with the extraction template.
- Mutations with no fields: `%{}`, plus metadata when requested.
- Action metadata is merged in last ([action metadata](action-metadata.md)).

### 4. `Pipeline.format_output(%{success: true, data: data}, request)`

Formats values with `AshRpc.ValueFormatter` (`:output`) against the resource,
or the generic action's `returns`, and formats the envelope keys (`success`,
`data`, `metadata`) with the output formatter. Page maps keep their page keys
(formatted); only `results` are formatted against the resource. Untyped data
passes through untouched (`ValueFormatter` leaves an unconstrained `:map` and
`Ash.Type.Term` alone). See [formatting](formatting.md).

## `AshRpc.Request`

`lib/ash_rpc/request.ex`. Built by stage 1, read by stages 2–4.

| Field | Content |
|-------|---------|
| `resource` | The entrypoint's resource |
| `action` | `%Ash.Info.Manifest.Action{}` from the action lookup, after `augment_action/2` |
| `entrypoint` | The resolved `%AshRpc.Entrypoint{}` |
| `tenant`, `actor`, `context` | From the context, after the `tenant` param |
| `select` | Attributes to select |
| `load` | Relationships, calculations and aggregates to load |
| `extraction_template` | Template consumed by `ResultProcessor` |
| `input` | Formatted action input (internal names) |
| `identity` | The raw `identity` param, for update/destroy |
| `get_by` | Parsed `getBy` map (internal names), or `nil` |
| `filter` | Parsed filter (internal names), or `nil` |
| `sort` | Sort string with internal names, or `nil` |
| `pagination` | Parsed page map, `false` (no pagination), or `nil` |
| `runtime` | The `%AshRpc.Runtime{}` |
| `show_metadata` | Metadata fields to return (default `[]`) |
| `query_errors` | Errors found inside the `filter` and `sort` values (default `[]`), added to the query when a read runs (see [Filter](#filter)) |

There is no primary-key field: update/destroy use `identity`, get-style reads
use `get_by`.

## `validate_action` and native validation

`AshRpc.validate_action/4` runs stage 1 with `validation_mode?: true` (fields
optional), then `AshRpc.Validation.validate/1`, which builds the query,
changeset or action input without executing it and sends its errors through
`AshRpc.Errors` (no AshPhoenix). Covered in `test/validation_test.exs`:

- A missing required input is type `required`, `fields: ["title"]` ("create: a
  missing required attribute is a native 'required' error"). The message is a
  template, `"attribute %{field} is required"` (`"argument %{field} …"` for an
  argument), filled from `vars.field`, the client name.
- A valid create returns `%{"success" => true}` and persists nothing
  ("create: nothing is persisted").
- Update/destroy read the target with `Ash.read_one/2` from the query
  `run_action` narrows (`Pipeline.target_query/2`: identity keys by client
  name, `entrypoint.identities`, scalar values, actor-scoped `identities: []`),
  with the entrypoint's `read_action` (primary read when unset), so records
  hidden by it look missing and `missing_identity` / `invalid_identity` match
  `run_action`'s ("the read_action used for the lookup is the entrypoint's",
  "update: unknown identity is not_found", describe "update/destroy targets
  resolve like run_action"). Existing records validate and stay unchanged.
- A bad argument cast is `invalid_argument` for every action type: the
  changeset, query and generic-action `InvalidArgument` errors share one impl
  (`test/error_protocol_test.exs` "changeset, query and action InvalidArgument
  share one impl", `test/run_action_test.exs` "a bad argument cast on a generic
  action is invalid_argument"). Its `fields` and `vars.field` name the input
  the way the client sent it: resource fields take their field-name
  overrides, action arguments their `argument_names` overrides (`word_count`'s
  `text` comes back as `body`; `test/field_name_translation_test.exs` "a
  missing required mapped argument is reported under its client name").
- Atomic validations on update/destroy only run during `run_action`, so
  `validate_action` can succeed where `run_action` fails.
- Filter, sort and nested query-option errors are not applied either.
  `AshRpc.FilterInput` collects its errors (unknown filter/sort names,
  rejected operator values and calculation arguments, invalid sorts) on
  `Request.query_errors`, or on a relationship's load query for nested
  options, and both are only added to what `run_action` executes; Ash's own
  filter, load and page checks only run then too. So such a request can
  validate and fail in `run_action`. Errors stage 1 returns directly (field
  selection when `fields` is sent, envelope shapes, `getBy`, `input` keys),
  and identity errors, are reported by both.
- `fields` is optional, so a read or typed generic action that `run_action`
  rejects for a missing or empty `fields` validates.
- An exception raised while building (by a change or preparation) isn't
  rescued here: `AshRpc` handles it as one from `run_action`
  (`test/run_action_test.exs` "from building an action, …").
- These limitations are documented on `AshRpc.validate_action/4`
  (`AshRpc.Validation`, `AshRpc.Pipeline` and `AshRpc.Request` are
  `@moduledoc false`; their explanations are `#` comments).

## Transports

Both are optional and wrapped in `Code.ensure_loaded?/1`; they only exist when
plug / phoenix are in the consumer's deps.

- **`AshRpc.Plug.run(conn, profile)` / `validate(conn, profile)`** call the
  entry points with `conn.params` and respond 200 with a JSON body, failures
  the action returned included
  (`test/plug_test.exs` "run/2 responds 200 with the JSON envelope"), or
  raise when untyped data can't be encoded (a 500 under Phoenix or
  `Plug.ErrorHandler`; "untyped data Jason can't encode raises, and Plug
  answers 500"). They call `AshRpc.handle_run/4` / `handle_validate/4`
  (`@doc false`), which return a rescued exception beside its response
  instead of logging it: the Plug sends the response with the exception's
  `Plug.Exception.status/1` (500 unless it declares another), then reraises the
  exception with its stacktrace, so `Plug.ErrorHandler`, Phoenix and error
  trackers see it and send no second response ("an exception raised while
  handling the request"). Under the profile's `rescue_exceptions?/0` `false`
  the exception propagates before any response.
- **`use AshRpc.Channel, profile: MyExt.RpcProfile`** injects
  `handle_in("run" | "validate", …)`, replying `{:ok, result}`, and a catch-all
  replying `{:error, %{reason: "Unknown event: …", payload: …}}`. Because of the
  catch-all, define no further `handle_in/3` clauses. For extra events, skip
  `use AshRpc.Channel` and call `AshRpc.Channel.run/3` / `validate/3` from
  your own `handle_in/3`
  (`test/channel_test.exs`). Phoenix encodes the reply in the channel
  process, so untyped data Jason can't encode crashes the channel.

```elixir
defmodule MyExt.RpcChannel do
  use Phoenix.Channel
  use AshRpc.Channel, profile: MyExt.RpcProfile

  @impl true
  def join("rpc:" <> _, _payload, socket), do: {:ok, socket}
end
```

## `tenant` param

A `tenant` request param overrides the conn, socket or context tenant. It must
be a string, an integer or an atom (what `Ash.ToTenant` converts) other than
`true` and `false`, which JSON booleans decode to; anything else (a map, a
list, a float, a boolean) is `invalid_tenant_type` with `path` the formatted
`tenant` key. Its message asks for "a string or an integer", since other atoms
come only from server-side callers. Its value is otherwise passed to Ash
unchecked, and the transport tenant is not checked at all. Covered in
`test/multitenancy_test.exs` with the attribute-multitenant `AshRpc.Test.Note`:

```elixir
AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{tenant: "w1"}, %{
  "action" => "list_notes",
  "fields" => ["title"],
  "tenant" => "w2"
})
# => %{"success" => true, "data" => [%{"title" => "two"}]}   (only w2's notes)
```

- "overrides the context tenant", "overrides the conn tenant", and
  `AshRpc.MultitenancyChannelTest` "a tenant param overrides the socket tenant".
- Without any tenant, a multitenant read is `tenant_required` ("a read is
  tenant_required"), and so is a create ("a create is tenant_required,
  without the resource module").
- A non-multitenant resource accepts the param and runs normally ("is accepted
  and the action runs").
- Nested envelopes stay inside the tenant ("a paged replies envelope stays
  inside the tenant").
- A non-scalar or boolean tenant param is rejected, a string, integer or
  other atom one reaches the request, and a transport tenant is never checked
  ("a tenant param that is not a scalar" describe).

## `filter`, `sort` and `page`

### Sort

Sort strings are rewritten to internal names by
`AshRpc.FilterInput.parse_sort/3` and applied with
`Ash.Query.sort_input/2`. A string or a list of strings
(`test/filter_sort_test.exs` "sort strings", "sort lists"):

| Form | Meaning |
|------|---------|
| `"title"`, `"+title"` | Ascending |
| `"-title"` | Descending |
| `"++slug"` | Ascending, nils first |
| `"--slug"` | Descending, nils last |
| `"viewCount,-title"`, `["-viewCount", "title"]` | In order; client (camelCase) names |

A name that isn't a client name (`"-view_count"` under `:camel_case`) is
dropped and reported as Ash's unknown-field error, the same as a misspelled
name (`test/filter_sort_test.exs` "strict client names"). Any other sort (a
map, a number), and a list entry that isn't a string, is `invalid_sort`, at the
top level and in a relationship's query options (describe "invalid sort
shapes"). A relationship, a calculation with required arguments (a sort
can't carry them) and a field the manifest marks unsortable are
`unsortable_field` with `details.reason` `relationship` /
`requires_arguments`; a relationship to an unexposed resource is
`unknown_field`, as in filters (describe "unsortable fields").

### Filter

Filter keys and operators are rewritten to internal names by
`AshRpc.FilterInput.parse/3` (field names per resource, recursing through
relationships; operator and function names and `and`/`or`/`not` through the
`:filter_ops` vocabulary; calculation `input` keys through the calculation's
argument names) and applied with `Ash.Query.filter_input/2`. A relationship to
a resource the mapping source doesn't expose is `unknown_field`, as in field
selection. Each operator
value is formatted as client input (`AshRpc.ValueFormatter.format_input/3`)
with the type the field's operator takes, read from the manifest field's
`filter_operators` / `filter_functions` `rhs`: `:same` / `:any` is the field's
type (the element type for `has`), `{:array, rhs}` an array of it (`in`),
`{:concrete, mod}` is left as sent once `mod` casts it
(`AshRpc.Introspection.filter_operator_value_type/2`, public so client
generators read the same rule). So a typed map or struct, keyword, tuple or
union value takes internal keys:
`%{"stats" => %{"eq" => %{"isFeatured" => true}}}` becomes
`%{stats: %{eq: %{is_featured?: true}}}`. A bare value on a field
(`%{"attachments" => [%{"url" => "https://a.example"}]}`) is `eq` and is
formatted the same way.

Which operators a field takes follows
`AshRpc.Introspection.filter_value_kind/2` (`filter_operator_allowed?/3`): a
record (a resource or embedded resource, anything containing one, or a union
of only those) takes `isNil` only, since a record sent over the wire gets its
own generated keys and defaults and never equals a stored one; a structured
value (map, struct, keyword, tuple, union, not a declared custom type, or an
array of one) takes no ordering operator. Any other operator is
`NoSuchFilterPredicate` at the field. A structured value is then cast and its
constraints applied (`Ash.Type.cast_input/3`, `apply_constraints/3`, a list
item by item with its `nil`s kept), because Ash's `==` and `has` compare the
value as given: a union value becomes an `%Ash.Union{}`, a keyword a keyword
list, a tuple a tuple, as the same action input is stored; an unconstrained map
keeps its keys as sent, and `eq` on an array takes the whole array, in order
(`test/structured_filter_test.exs` describe "unconstrained maps";
`test/filter_sort_test.exs` "eq takes the whole array, in order"). A value that fails,
or a union value of a member that is a record, is `invalid_filter_value` at the
operator (`test/structured_filter_test.exs`). A scalar is coerced as Ash
coerces filter values (`Ash.Type.coerce/3`): no constraints, a NewType's
included (`gt: -1` on a `min: 0` field stays valid), and a string on an atom
field stays a string, so no atom is created. So `"2"` matches an integer `2`,
and `"abc"` for an integer, a list for a string, or a value whose cast raises
is `invalid_filter_value` at the operator (`test/filter_sort_test.exs`
describes "invalid filter values" and "filter value casting"; the describes
cited below are in the same file). Calculation `input` values are formatted
with each argument's type.
A field miss is dropped and reported as `NoSuchField` (`path` where it sits,
e.g. `["filter", "author", "posts"]`), an operator miss as
`NoSuchFilterPredicate` (`input` on a field that isn't a calculation
included). An `in` given a non-list, or a `{:concrete, mod}` value `mod` can't
cast (`isNil` takes a boolean, `contains` a string), is `invalid_filter_value`
at the operator; Ash's error for these names internals (describe "invalid
filter values"). A calculation's arguments are checked here too (required,
cast, constraints), so a missing or rejected one is
`invalid_calculation_argument` with the full path to its `input`, sent or not
(describe "calculation arguments in filters"). A rejected operator value drops that operator (the
field, for a bare value) and is reported as `AshRpc.FilterInput.InvalidValue`
(see [errors](errors.md)); so is a calculation `input` argument name that isn't
a client name, or a rejected argument value, which drop the whole field; a
calculation `input` that is not a map is `invalid_calculation_args` at
`[filter, calc, input]`. A statement (the filter, a list entry, an
`and`/`or`/`not` operand, a relationship's condition) that is a string,
number or boolean, a list entry, operand or condition that is null, and an
empty `and`/`or`, is dropped and reported as an `InvalidValue` rendered
`invalid_filter` at its path ("invalid filter shapes"). A null `filter` param
counts as absent ("an absent or nil filter is allowed").
Example: e.g. `%{"slug" => %{"isNil" => true}}`, also inside
`and` / `or` ("filter with isNil"; "filter and sort reach the request with
internal names" shows `request.filter == %{slug: %{is_nil: true}}`).

### When `filter` / `sort` / `page` are rejected

`validate_top_level_query_params/3` checks each param that is present. An
empty map or string still counts as present; absent or `nil` never errors.

| Situation | Error | `details.reason` |
|-----------|-------|------------------|
| Non-list action (any non-read action, or a read made single by `get?` / `get_by`) with `filter` or `sort` | `filter_not_supported` / `sort_not_supported` | `"unsupported"` |
| List read, `entrypoint.enable_filter?: false` with `filter` | `filter_not_supported` | `"disabled"` |
| List read, `entrypoint.enable_sort?: false` with `sort` | `sort_not_supported` | `"disabled"` |
| `page` on a non-list action, or a `page` map on a read without pagination | `pagination_not_supported` | `"unsupported"` |
| `"page": false` on a read whose pagination is `required?` | `pagination_required` | none |

- `details.reason` is always a string; the pipeline reason tuple keeps the atom.
- Filter is checked before sort, so a request breaking both reports only
  `filter_not_supported` ("filter is checked before sort").
- Disabling one flag leaves the other, and `input`/`page`, unaffected ("sort
  still works", "filter still works", "input and pagination are unaffected").
- Wire rows: `list_posts_no_filter`, `list_posts_no_sort`,
  `list_posts_no_filter_no_sort` in `test/support/manifest_builder.ex`;
  "a filter on a get entrypoint is unsupported, not disabled" uses `get_post`.
- The same flags gate `filter`/`sort` inside nested relationship envelopes
  ([field selection](field-selection.md)).

### Page

Allowed keys are `limit`, `offset`, `count`, `after`, `before`
(`test/nested_query_opts_test.exs` "top-level pagination"):

- `"page" => %{"limit" => 2, "offset" => 0, "count" => true}` on a paginated
  read returns the page shape, keys `count hasMore limit offset results type`
  ("a page on a paginated read returns the offset page shape").
- A bare `limit` on a read that allows both offset and keyset pagination
  follows `config :ash, :default_page_type`: `:keyset` gives a keyset page
  (`test/default_page_type_test.exs`).
- `"page": false` turns pagination off: `Ash.Query.page(query, false)`, so
  the result is a plain list even on a read with `paginate_by_default?`
  (fixture `list_comments_paged_by_default`). It is accepted on any list
  read, a no-op where the action has no pagination, and is
  `pagination_required` where pagination is `required?`
  (`list_comments_page_required`). Only the top-level `page` takes `false`;
  a nested envelope's `page` must be a map. Tests: `test/filter_sort_test.exs`
  `describe "page: false"`.
- Bare top-level `limit` / `offset` without `page` are ignored and the result
  is a plain list ("top-level limit/offset without page are ignored and return
  a plain list").
- An unknown page key is `invalid_pagination` with `path: ["page"]` ("an
  unknown page key is invalid_pagination on the page path"); a non-map `page`
  is `invalid_pagination` too.

## Get actions and identities

Covered in `test/get_actions_test.exs`; wire rows in `manifest_builder.ex`.

### Get-style reads

- **`get?: true`** (`get_post`): returns a single map, not a list; no record is
  `not_found` (describe "get? entrypoint").
- **`get_by: [...]`** (`get_post_by_slug`, `get_post_by_slug_and_title`): the
  `getBy` param carries exactly those fields under client names (describe
  "getBy").
  - A missing key is `missing_required_input` ("a missing getBy key is
    missing_required_input").
  - An extra key is `unexpected_get_by_fields` with `details.allowedFields`.
  - An operator map or a list as a value is `invalid_get_by`; lookups are
    equality-only (describe "non-scalar lookup values"). So is a `getBy` that
    is not a map (`test/run_action_test.exs` "malformed request params").
- **`not_found_error?: false`** (`get_post_by_slug_nullable`): no match is
  `%{"success" => true, "data" => nil}` (describe "not_found_error?: false").
- An entrypoint without `get_by` fields (`get_post`, `list_posts`) rejects a
  `getBy` param that is present, an empty map or a non-map included, as
  `get_by_not_supported` (`details.reason` `unsupported`, `path`
  `["getBy"]`) instead of ignoring it; `null` is absent (describe "getBy on
  an entrypoint without get_by").

```elixir
AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
  "action" => "get_post_by_slug",
  "getBy" => %{"slug" => "wanted"},
  "fields" => ["id", "title"]
})
```

### Identities (update / destroy)

`entrypoint.identities` lists what the `identity` param may be
(describe "identities", "missing_identity", "actor-scoped entrypoints"):

- `:_primary_key` (the default): the primary key as a scalar (`update_author`
  with `"identity" => author.id`). Composite keys are a map; a scalar for one
  is `invalid_identity` naming every key part in `details.expectedKeys`,
  never a match on the first part (`update_post_tag`; describe "composite
  primary key identity").
- A named identity (`update_post_by_slug`, identity `:unique_slug`;
  `update_author_by_identity`, `[:_primary_key, :name_active]`): a map with
  client field names, e.g. `%{"name" => …, "isActive" => true}`. The keys
  must be exactly one identity's: an extra key, or one in another casing
  (`is_active?`), is `invalid_identity`.
- A non-matching value is `not_found` and changes nothing, for update and
  destroy alike ("destroying a missing record is not_found and destroys
  nothing").
- `invalid_identity`: a scalar when the primary key isn't allowed, keys that
  match no listed identity (with `details.providedKeys` as sent and
  `expectedKeys` in client names), an empty map, or a non-scalar value
  (`fields` / `vars.fields` name the keys by client name; `invalid_get_by`
  does the same for `getBy`).
- `missing_identity`: no `identity` param when `identities` is non-empty;
  `details.expectedKeys` lists every accepted key.
- `identities: []` is actor-scoped: no identity is read, and the target comes
  from `read_action` (`update_me` / `destroy_me` with `read_action: :me`).
  When `read_action` matches no record (an actor with no stored record), the
  result is `not_found` too.

## Calling stages directly

For tests or custom handling, the stages compose the same way `run_action/4`
does. Errors are turned into a response with `AshRpc.error_response/3`.

```elixir
alias AshRpc.Pipeline

runtime = AshRpc.Runtime.new(AshRpc.Test.Profile)
params = %{"action" => "list_posts", "fields" => ["id", "title"]}

{:ok, request} = Pipeline.parse_request(runtime, %AshRpc.Context{}, params)
{:ok, ash_result} = Pipeline.execute_ash_action(request)
{:ok, processed} = Pipeline.process_result(ash_result, request)

Pipeline.format_output(%{success: true, data: processed}, request)
# => %{"success" => true, "data" => [%{"id" => …, "title" => "Hello"}]}
```

Parse-only tests use the first line alone and match `{:error, reason}`
(e.g. `parse/1` in `test/filter_sort_test.exs`).
