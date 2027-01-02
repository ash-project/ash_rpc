<!--
SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# Errors

Every failure leaves ash_rpc as `%{"success" => false, "errors" => [error, …]}`.
There are two sources of error maps:

- **Pipeline reasons** (tuples such as `{:action_not_found, name}` or
  `{:load_not_allowed, paths}`) returned or thrown by the pipeline stages.
  `AshRpc.ErrorBuilder` turns these into error maps.
- **Ash errors and other exceptions** from running the action, from native
  validation (`AshRpc.Validation`) or raised inside the request. These go
  through `AshRpc.Errors.to_errors/6`: the `AshRpc.Error` protocol, then the
  handlers.

Both paths end in `AshRpc.ErrorFormatter`, which applies the output
formatter's casing. Exceptions raised anywhere inside `AshRpc.run_action/4` or
`validate_action/4` are rescued and returned as failure responses too, except
those from building the runtime (an undecorated manifest, a raising
`manifest/0`), which raise (see [pipeline](pipeline.md)). `AshRpc.Plug`
reraises a rescued exception after sending its response with the exception's
`Plug.Exception.status/1`, and a profile's
`rescue_exceptions?/0` `false` rescues nothing.

## Wire error shape

| Key | Content |
|-----|---------|
| `type` | Machine-readable type, e.g. `"load_not_allowed"`, `"required"`, `"not_found"` |
| `message` | Full message. A template: `%{name}` placeholders are left in and filled from `vars` by the client |
| `shortMessage` | Short title |
| `vars` | Placeholder values |
| `fields` | Affected client field names (dotted for nested paths) |
| `path` | Client path to the error location: atom segments take the decorated client name of the node they are on (see step 7 and [field-selection paths](#field-selection-paths)), string segments are reported as sent |
| `details` | Optional extras: `suggestion`, `expected`, `hint` (see [stale-client hint](#stale-client-hint)) and reason-specific keys. Those three are only there when the profile shows details (see [Internal names and developer details](#internal-names-and-developer-details)) |
| `errorId` | Only on `internal_error`: the id that is also logged server-side |

Interpolation is left to the client on purpose so messages can be localized.
Example, `test/load_restrictions_test.exs` "load_not_allowed carries the
disallowed paths" (entrypoint `list_posts_allow_author`, which allows only
`author`):

```elixir
AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
  "action" => "list_posts_allow_author",
  "fields" => ["id", %{"comments" => ["id"]}]
})
#=> %{"success" => false, "errors" => [%{
#     "type" => "load_not_allowed",
#     "message" => "Loading the following fields is not allowed: %{fields}",
#     "shortMessage" => "Load not allowed",
#     "fields" => ["comments"],
#     "path" => [],
#     "vars" => %{"fields" => "comments"},
#     "details" => %{"disallowedPaths" => ["comments"], "suggestion" => …, "hint" => …}
#   }]}
```

## The `AshRpc.Error` protocol

`AshRpc.Error.to_error/1` turns one exception into a map with `message`,
`short_message`, `type`, `vars`, `fields`, `path` and optionally `details`.
Built-in impls live in `lib/ash_rpc/error.ex`:

| Exception | `type` |
|-----------|--------|
| `Ash.Error.Changes.InvalidChanges` | `invalid_changes` |
| `Ash.Error.Query.InvalidQuery` | `invalid_query` |
| `Ash.Error.Query.NotFound` | `not_found` |
| `Ash.Error.Changes.Required`, `Ash.Error.Query.Required` | `required` |
| `Ash.Error.Forbidden.Policy` | `forbidden` |
| `Ash.Error.Forbidden.ForbiddenField` | `forbidden_field` |
| `Ash.Error.Changes.InvalidAttribute` | `invalid_attribute` |
| `Ash.Error.Changes.InvalidArgument`, `Ash.Error.Query.InvalidArgument`, `Ash.Error.Action.InvalidArgument` | `invalid_argument` |
| `Ash.Error.Page.InvalidKeyset` | `invalid_keyset` |
| `Ash.Error.Query.InvalidPage` | `invalid_page` |
| `Ash.Error.Invalid.TenantRequired` | `tenant_required` |
| `Ash.Error.Invalid.InvalidPrimaryKey` | `invalid_primary_key` |
| `Ash.Error.Query.ReadActionRequiresActor` | `forbidden` |
| `Ash.Error.Invalid.NoSuchInput` | `unknown_input` |
| `Ash.Error.Query.NoSuchField` | `unknown_field` |
| `Ash.Error.Query.NoSuchFilterPredicate` | `unknown_filter_operator` |
| `Ash.Error.Query.InvalidSort` | `invalid_sort` |
| `Ash.Error.Query.InvalidCalculationArgument` | `invalid_calculation_argument` |
| `Ash.Error.Query.InvalidFilterValue` | `invalid_filter_value` |
| `Ash.Error.Query.UnsortableField` | `unsortable_field` |
| `Ash.Error.Unknown.UnknownError` | `internal_error` (logged under its `errorId`) |
| `AshAuthentication.Errors.AuthenticationFailed` | `authentication_failed` |
| `AshAuthentication.Errors.InvalidToken` | `invalid_token` |

The two AshAuthentication impls are in `lib/ash_rpc/ash_authentication_errors.ex`,
behind `Code.ensure_loaded?/1` like the transports: `ash_authentication` is an
optional dependency, so they exist only in an app that has it. The guards
run when ash_rpc compiles, so an app that adds `ash_authentication` later
needs `mix deps.compile ash_rpc --force`. The table above is also in the
`AshRpc.Error` moduledoc ("Built-in impls"); keep the two in step.

Behaviour worth knowing (`test/error_protocol_test.exs` unless noted):

- No built-in impl puts a module name into the `message`, `short_message` or
  `vars` it builds. `TenantRequired` sends `"Tenant required"` and
  `ForbiddenField` `"Forbidden field %{field}"` (the client name in
  `vars.field`), because Ash's messages inspect the resource. A `message`
  already set on the error is passed through. `describe "built-in impls"`
  walks every impl compiled from `lib/` (found with
  `Protocol.extract_impls/2`, since test builds don't consolidate) with a
  resource module and field names set, so a new impl is covered without being
  listed.
- Changeset and query variants share one impl ("changeset and query Required
  share one impl", "changeset, query and action InvalidArgument share one impl").
- `unknown_input` (an input the action doesn't accept, a private
  `public? false` argument included) names the input as the client sent it in
  `fields` and `vars.field`, with `path` `[]`; `AshRpc.Errors` adds the
  stale-client hint ("NoSuchInput is unknown_input naming the input as sent,
  with no path"; `test/field_name_translation_test.exs` "a rejected private
  argument is unknown_input under its client name").
- ash_rpc raises the same `unknown_input` itself, before Ash runs, for an
  `input` key that isn't one of the action's client input names (another
  casing, a misspelling, or a private argument): `ErrorBuilder`'s
  `{:unknown_input, key}` clause, one error per key, in both `run_action` and
  `validate_action`. Its wire map equals the `NoSuchInput` impl's
  (`test/error_builder_golden_test.exs` "unknown_input is the wire error Ash's
  NoSuchInput maps to"). Ash's `NoSuchInput` still applies to keys Ash rejects
  itself.
- A nested `input` key that isn't a client name of its type (typed map,
  keyword, tuple, TypedStruct, embedded resource, union member value) is
  `{:unknown_input, key, path}`: the same wire map, with `path` the parent
  keys as sent plus array indexes, e.g. `["history", 1]` or
  `["attachments", 0, "file"]`. Every miss in the input is reported, top-level
  and nested together (`test/complex_input_test.exs` "strict nested input
  keys"; golden case `unknown_input_nested`). An embedded resource the mapping
  source doesn't expose is strict too, under formatter-only names
  (`test/unexposed_embedded_test.exs`). A node without decorated names (a type
  that never went through the decorator) keeps its keys as sent, and
  unconstrained maps and undeclared scalar custom types are verbatim (an
  undeclared map-like custom type can't be on the wire).
- `AshRpc.FilterInput` reports a filter or sort name that isn't a client name
  of the resource as Ash's `NoSuchField` (path where the field sits:
  `["sort"]`, `["filter"]`, or the filter path to its parent, keys as sent:
  `["filter", "author", "posts"]`) and an unknown filter operator as
  `NoSuchFilterPredicate` (path the field's, keys as sent:
  `["filter", "viewCount"]`; `input` on a field that isn't a calculation is
  one too). They become
  `unknown_field` and `unknown_filter_operator`, name the field or operator as
  the client sent it, and carry the stale-client hint
  (`test/filter_sort_test.exs` "unknown names" describe). Before these impls
  existed, both fell through to `unknown_error` with a "no protocol
  implementation" warning.
- An operator value `AshRpc.FilterInput` rejects (an unknown key, a malformed
  union) is an `AshRpc.FilterInput.InvalidValue` carrying the
  `format_input/3` reason and the filter path as sent (`[:filter, "stats",
  "eq"]`, relationships, `and`/`or`/`not` and list indexes included).
  `AshRpc.Errors` renders it with `ErrorBuilder`, whatever
  `show_raised_errors?/0` says: an unknown key is `unknown_input` with the
  stale-client hint, `path` the filter path plus the key's parents in the value
  (`["filter", "stats", "eq"]`), `fields` the key as sent
  (`test/filter_sort_test.exs` "an unknown key in a filter value"). A
  calculation `input` argument name that isn't a client name is the same
  `unknown_input` at `["filter", "excerpt", "input"]`, and an argument value's
  unknown key carries the argument too (`["filter", "echoStats", "input",
  "probe"]`); a bare `eq` value's path ends at the field. A malformed
  statement (`:invalid_filter_statement`, wire `invalid_filter`) and a
  non-map calculation `input` (`:invalid_calculation_input`, wire
  `invalid_calculation_args`) are `InvalidValue`s too, without the hint
  (`test/filter_sort_test.exs` "invalid filter shapes").
- A calculation argument value in field selection that `format_input/3`
  rejects is the pipeline reason `{:invalid_calculation_arg_value, reason,
  calc_path, key}`, rendered as the reason's own error (`unknown_input`,
  `invalid_union_input`) with `path` through the calculation, `args` and the
  argument: `["posts", "echoStats", "args", "probe"]`
  (`test/calculations_test.exs` "structured calculation arguments"; golden
  cases `invalid_calculation_arg_value`, `invalid_calculation_arg_value_union`).
- `Ash.Error.Query.InvalidCalculationArgument` (Ash rejects an argument
  value in field selection, or a required one is missing) is
  `invalid_calculation_argument`: a fixed message (`is required`, otherwise
  `is invalid`, never Ash's, since a type's cast error could echo the value),
  `fields` / `vars.field` the argument's client name, `path` through the
  calculation to its `args`: `["excerpt", "args"]`,
  `["post", "excerpt", "args"]` (`test/calculations_test.exs`
  "invalid_calculation_argument"). In filters `AshRpc.FilterInput` checks the
  arguments itself (required, cast, constraints), so Ash never reports them
  with its path-less `[:filter]`: the `InvalidValue` reason
  `{:invalid_calculation_argument, client_name, :required | :invalid}` gives
  the same wire map with the full path to the calculation's `input`, sent or
  not: `["filter", "post", "excerpt", "input"]`,
  `["filter", "or", 0, "excerpt", "input"]` (`test/filter_sort_test.exs`
  "calculation arguments in filters"). A calculation with required arguments
  in a `sort` is `unsortable_field` (below).
- `AshRpc.FilterInput` rejects an operator value of the wrong shape as the
  `InvalidValue` reason `{:invalid_filter_value, expected}` (wire
  `invalid_filter_value`, path at the operator): a list operator (`in`)
  given a non-list (`details.expected` `A list`), or a value an operator's
  concrete right-hand type can't cast (`isNil` → `A boolean value`,
  `contains` → `A string value`), a value the field's type can't cast (a
  list for a string, `"abc"` for an integer), or a structured one whose
  constraints fail (`A value of the field's type`), and a union value of
  a member that is a record (`A value of a union member that is not a
  record`). An operator a field's values can't be compared with (anything but
  `isNil` on a record, ordering on a structured value;
  `AshRpc.Introspection.filter_operator_allowed?/3`) is
  `unknown_filter_operator` at the field. A boolean statement (the filter, a
  list entry, an `and`/`or`/`not` operand, a relationship's condition) is
  `invalid_filter` at its path. An `Ash.Error.Query.InvalidFilterValue` Ash
  still raises is rendered with a fixed message, no `details.expected` and
  Ash's `["filter"]` path; Ash's message names internals and echoes the value
  (`test/error_protocol_test.exs`, case `InvalidFilterValue`).
- A sort on a relationship (`details.reason` `relationship`), on a
  calculation with required arguments (`requires_arguments`) or on a field
  the manifest marks unsortable is `Ash.Error.Query.UnsortableField` from
  `AshRpc.FilterInput`, wire `unsortable_field` (`Cannot sort on %{field}`,
  the field as sent, `path` `["sort"]` or `["comments", "sort"]`). A
  relationship to an unexposed resource is `unknown_field`, as in filters.
  Ash's own `UnsortableField` gets the same type, its `reason` (`type`,
  `to_many`) in `details.reason` (`test/filter_sort_test.exs` "unsortable
  fields").
- Errors from a nested load's query carry Ash's `[:load, relationship]`
  prefix. `AshRpc.ClientPath` drops `:load` and walks the relationship to its
  destination, so the client sees `["author", "posts", "filter", "viewCount"]`
  or `["comments", "sort"]` (`test/filter_sort_test.exs` "errors in nested
  query options"). A field Ash reports at a union attribute without its member
  (a cast error inside `content.data`) is named against the member types
  (`test/field_name_translation_test.exs` "cast errors inside a union
  member").
- `unknown_field` from field selection carries no `vars.resource`: the
  message is `Unknown field %{field}` and `path` locates the field.
- A sort that isn't a string or a list of strings (or a list entry that isn't
  a string) is `Ash.Error.Query.InvalidSort`, rendered as `invalid_sort` with
  `path` `["sort"]` and `details.expected`; the rejected value isn't echoed
  (`test/filter_sort_test.exs` "invalid sort shapes").
- `AshRpc.Errors` formats atom field names for the client and leaves string
  ones as sent: a string in `fields` or `vars.field` is a name the client sent.
- A `required` message is a template naming the field through `vars.field`,
  prefixed with Ash's field type: `"attribute %{field} is required"`,
  `"argument %{field} is required"`, `"relationship %{field} is required"`, or
  `"%{field} is required"` when Ash gives no type ("a Required message names the
  field type Ash gives", "changeset and query Required share one impl").
- A Reactor `RunStepError` inside an error class (what a Reactor-run generic
  action returns) is replaced by its inner error before any impl runs ("a
  RunStepError inside an error class is built from the inner error").
- <a id="field-selection-paths"></a>Field-selection errors (`unknown_field`,
  `requires_field_selection`, `invalid_field_selection`, the query-option
  errors on relationships, …) name their `path` and dotted `fields` /
  `vars.field` with the same walk, from the selection root that the pipeline
  puts in the error scope as `selection:`: a generic action's decorated
  `returns`, otherwise the entrypoint's resource. Reason tuples don't change
  shape. `AshRpc.error_response/3` and other callers without a scope fall back
  to the formatter for atoms (`test/field_selector_test.exs` `describe
  "field-selection error paths use decorated client names"`).
- Fixed-vocabulary paths are client-cased strings: `invalid_identity` and
  `missing_identity` use `["identity"]`, the getBy errors `["getBy"]`,
  `invalid_pagination` `["page"]` and `unknown_metadata_fields`
  `["metadataFields"]` under camelCase (`test/get_actions_test.exs`, `test/error_builder_golden_test.exs`).
- `unknown_metadata_fields` is one error for every `metadataFields` entry that
  isn't the client name of an exposed metadata field: `fields` and
  `vars.fields` name the misses as sent, `details.allowedFields` the exposed
  client names (`test/action_metadata_test.exs`; golden case
  `unknown_metadata_fields`).
- Bread crumbs (`"Returned from bulk update: …"`) are cleared before any impl
  runs, so they never reach a message (`test/errors_test.exs` "bread crumbs
  never reach the client message"; `test/field_name_translation_test.exs` "an
  update error on run_action has the same message and path as on
  validate_action").
- An `InvalidQuery` without a message gets the static `"Invalid query"`:
  `Exception.message/1` on it would inspect the struct, value included ("an
  InvalidQuery without a message gets a static one, not the inspected struct").
- An impl that raises falls back to a generic `type: "error"`, `"something went
  wrong"` map that keeps the exception's path ("a raising AshRpc.Error impl"
  describe), or to the exception's own message under `show_raised_errors?/0`.
- A Splode/Ash-class exception with no impl becomes `internal_error` with a
  fresh `errorId`; the full exception is only logged (`test/errors_test.exs`
  "for an error without an impl, unlogged"). A
  plain exception (e.g. `RuntimeError`, raised or inside a Reactor
  `RunStepError`) is first wrapped by `Ash.Error.to_error_class/1` in
  `UnknownError`, whose impl (`Errors.unknown_error/1`) logs the wrapped
  error with its module and message under a fresh `errorId` and gives
  `internal_error` with only that id (`test/errors_test.exs` "an unexpected
  exception or term"). The wrapped message never reaches the client.
- `Ash.Error.to_error_class/1` wraps non-exception terms, so a non-exception
  struct becomes `internal_error` the same way and never reaches an impl
  ("non-exception structs are wrapped as unknown errors and never reach an
  impl").
- An unrecognised pipeline reason (a non-map term without an `ErrorBuilder`
  clause, including a bare `{atom, term}` tuple, a binary, or each element of
  a keyword list) becomes `internal_error` with a fresh `errorId`. The term is
  logged server-side under that id and never inspected into the response
  (`test/error_redaction_test.exs`). A plain map, a non-exception struct, or
  a term inside a Reactor `RunStepError` goes through `Errors.to_errors/6`
  instead and becomes `internal_error` through `UnknownError` (see above),
  equally without the term. A return type without a name is reported
  as `"unknown"` in `invalid_field_selection`'s `vars.returnType`.
- The `Forbidden.Policy` impl always says `"forbidden"`; it never leaks a
  breakdown (`test/errors_test.exs` "the protocol impl itself never leaks a
  breakdown").
- `authentication_failed` always says `"Authentication failed"`; its
  `caused_by` (why sign-in failed) never reaches the client, so the response
  can't tell an unknown account from a wrong password. `invalid_token`'s
  message names the token type and, when there is one, the reason
  (`"Invalid confirmation token: expired"`). Both name their `field` for the
  client like any other error: a failed action argument takes its client name
  (`test/ash_authentication_errors_test.exs`, rows `sign_in_account` and
  `confirm_account`).
- An extension or app adds its own impls with `defimpl AshRpc.Error, for: …`
  (`test/errors_test.exs` "custom AshRpc.Error impls are used").

## `AshRpc.Errors.to_errors/6`

`to_errors(runtime, errors, domain \\ nil, resource \\ nil, action \\ nil, context \\ %{})`
returns a list of error maps. For pipeline execution errors and validation
errors, `domain` is `entrypoint.domain`, `resource` and `action` come from the
request and `context` is the request's Ash context. That includes the errors
found inside a `filter` or `sort` value: `parse_request` keeps them in
`query_errors`, and they reach `to_errors/6` from stage 2, scoped to the
request. So do exceptions raised once the request is parsed: `AshRpc`
rescues `run_action`'s stages 2-4 and `validate_action`'s `AshRpc.Validation`
with the request's scope.
Exceptions raised while parsing, or passed to `error_response/3`, get `nil`
for all of them (and `%{}` context), so the profile sees `error_handler(nil)`.
So does an exception from handling an error under that scope (a profile's
`error_handler/1` that raises for the domain), which the outer
rescue answers (`test/run_action_test.exs` "exceptions raised while handling a
request"). No other `parse_request` failure reaches `to_errors/6`: its reasons
are built by `ErrorBuilder` and skip the handlers.
The order is:

1. `Ash.Error.to_error_class/1`.
2. Unwrap nested `errors` lists into single errors.
3. Per error: an `AshRpc.FilterInput.InvalidValue` is rendered by
   `ErrorBuilder` from its reason, whatever the profile says. Otherwise the
   protocol. When the profile's `show_raised_errors?/0` is true, the errors
   whose details it would withhold get the raw exception message instead:
   `UnknownError` (every non-Ash exception or term, wrapped by step 1), an
   exception without an impl, and one whose impl raises. Their `type` is the
   underscored name of the unwrapped error, so `unknown_error` for the first,
   `fields` is empty and `path` is the exception's. `UnknownError`'s impl
   isn't called then: it logs the error under an id this map doesn't carry.
4. The unknown-name errors get the stale-client hint. Then
   `Errors.apply_details_setting/2`: unless the profile's optional
   `show_error_details?/0` is true, the map's `without_details` keys replace
   its own and `details.suggestion` / `details.expected` / `details.hint` are
   dropped; `without_details` is removed either way. Then, if the source is
   `Ash.Error.Forbidden.Policy` and the profile's
   `show_policy_breakdowns?/0` is true, `message` becomes the policy
   breakdown.
5. The resource handler: `handle_rpc_error(error, context)` on the resource
   module, if exported.
6. The profile handler: `error_handler(domain)` returns a module (its
   `handle_error/2` is called), an `{m, f, a}` tuple (called as
   `apply(m, f, [error, context | a])`), or `nil` (skipped). The default is
   `AshRpc.DefaultErrorHandler`, which returns the error unchanged.
7. `path` is walked through the decorated manifest (`AshRpc.ClientPath`),
   starting at the action and resource. The first atom segment is an action
   input when the action declares it (argument overrides apply), else a
   resource field or relationship. Later segments descend: resources through
   their `field_names` into the field's type or the relationship's destination,
   typed containers through `type_field_names`, unions through
   `type_member_names` into the member's type, arrays to their items, and
   `:type_ref`s through the type lookup. Integers keep the current node. A
   string segment is a name the client sent, so it is reported as sent and ends
   the walk. Once the path leaves decorated data (a miss, an undecorated node,
   an unconstrained map, no resource), atoms use the output formatter.
   With a non-empty `path`, atom `fields` and `vars.field` are named against
   the node the path ends at. With an empty path they are named against the
   root: the action's `argument_names` overrides, then the resource's field
   names, then the formatter. String fields are reported as sent. Values are
   made JSON-safe (unknown structs are reduced to their module name so their
   fields are not disclosed). Tests: `test/errors_test.exs` `describe "path
   segments"` ("resource and nested type overrides are used as written", "an
   action argument uses its argument override", "string segments are reported
   as sent and stop the walk", "outside decorated data the formatter applies",
   "fields and vars.field are named against the node at the end of the path",
   "with an empty path, fields are named against the root").

A handler returning `nil` drops the error and the remaining handlers are
skipped. A handler that raises, throws or returns anything but a map or `nil`
(`{:ok, error}` or a struct, say) fails closed: the error becomes a generic
`internal_error` ("Something went wrong. Unique error id: …") with an
`errorId`, never the unredacted original, and the remaining handlers are
skipped. The failure, or the returned value, is logged under that id, never
sent.

Asserted in `test/errors_test.exs`:

- "a handler returning nil drops the error"
- "an error dropped by the resource handler skips the profile handler"
- `describe "error handler failures fail closed"` (raises, throws, a return
  that is neither a map nor `nil`, a struct, on the wire as JSON and through
  `AshRpc.Plug`, and the profile handler skipped after a resource handler
  fails)
- `describe "show_raised_errors? leaves an error with an impl alone"` (the
  same map with the setting on and off)
- `describe "show_raised_errors? shows the exception's message"` and "an
  unexpected exception or term" (the withheld errors)
- "policy errors are 'forbidden' unless the profile shows breakdowns" (the
  profile handler sees the breakdown message, so breakdowns are applied before
  handlers)
- "the protocol impl itself never leaks a breakdown"

## `AshRpc.ErrorHandler`

```elixir
@callback handle_error(error :: map(), context :: map()) :: map() | nil
```

`error` is the atom-keyed map from the protocol (before client formatting).
`context` is the request's Ash context map (`%AshRpc.Context{}.context`, from
`Ash.PlugHelpers` on a conn or the `ash_context` socket assign), or `%{}` for
errors without a scope (see above). Handlers only see Ash errors and
exceptions: pipeline reasons built by `ErrorBuilder` (`action_not_found`,
`load_denied`, `filter_not_supported`, `invalid_query_opts`, …) never pass
through them. The errors found inside a `filter` or `sort` value
(`InvalidValue`, `NoSuchField`, `InvalidSort`, …) are Ash errors on the query,
so they do. `test/errors_test.exs` pins the bypass. The handler chooses per
domain through the profile:

```elixir
defmodule MyExt.ErrorHandler do
  @behaviour AshRpc.ErrorHandler

  @impl true
  def handle_error(%{type: "internal_error"}, _context), do: nil
  def handle_error(error, _context), do: Map.put(error, :message, "Request failed")
end

defmodule MyExt.RpcProfile do
  use AshRpc.Profile, manifest: MyExt.Manifest

  @impl AshRpc.Profile
  def error_handler(_domain), do: MyExt.ErrorHandler
end
```

## Pipeline reasons: `AshRpc.ErrorBuilder`

`AshRpc.ErrorBuilder.build_error_response(runtime, reason, scope \\ nil)`
(`@doc false`; the module stays public as the error-type catalogue) returns
one error map for a tuple reason, and a list for a list, an exception or a
map. `scope` is `nil` or
`%{domain:, resource:, action:, context:}`. Each `build/2` clause handles one
reason shape. Lists (e.g. bulk results) are built element by element, and any
exception or Ash error is passed to `AshRpc.Errors.to_errors/6` with the
scope, so domain handlers apply to execution errors too.

The `AshRpc.ErrorBuilder` moduledoc ("Error types") lists every `type` a
pipeline reason produces, with its cause. `test/error_builder_golden_test.exs`
"the moduledoc's Error types section lists exactly the pipeline reason types"
keeps that list in step with `error_cases.ex`, so a new clause needs a bullet
there too.

`test/support/error_cases.ex` holds one representative reason per clause,
keyed by a label. `test/error_builder_golden_test.exs` snapshots the wire output
of `AshRpc.error_response(AshRpc.Test.Profile, reason)` for each case in its
`@golden` map, and "the snapshot covers every case" fails when a case has no
snapshot entry. Any diff there is a wire change for clients:

- Update a snapshot entry only for an intentional wire change.
- When adding a `build/2` clause, add a case to `error_cases.ex` and its
  expected output to `@golden`.

## Stale-client hint

Some request errors happen when a client was built against an older manifest
than the running backend has: unknown fields or actions, missing inputs,
disabled filter/sort, denied loads, and so on. `ErrorBuilder` puts the
profile's `stale_client_hint/0` into `details.hint` on those. The default is
`AshRpc.Profile.default_stale_client_hint/0`. The hint is only sent when the
profile's `show_error_details?/0` is true. It is omitted when the
callback returns `nil`, and on malformed requests a conforming client never
sends (`invalid_input_format`, `invalid_pagination`, `invalid_fields_type`, …).
See `test/errors_test.exs` "stale client hint" describe. The Ash errors that
carry it are `unknown_input`, `unknown_field` and `unknown_filter_operator`
(`NoSuchInput`, `NoSuchField`, `NoSuchFilterPredicate`), added by
`AshRpc.Errors` after the protocol impl. The union-input
multiple-member-keys error carries no hint either
(`test/error_builder_golden_test.exs` "invalid_union_input_multiple_member_keys").

`action_not_found` also carries `details.suggestion` from the profile's
`action_not_found_suggestion/0` (default
`AshRpc.Profile.default_action_not_found_suggestion/0`). It is omitted when the
callback returns `nil`, and only sent when `show_error_details?/0` is true. See
`test/errors_test.exs` "action_not_found suggestion".

## Internal names and developer details

Clients get no implementation details by default (CWE-209). Built for 0.3.0,
the default since 0.4.0; tests in `test/error_details_test.exs` unless noted.

- **No module names in built-in messages, always** (see "Behaviour worth
  knowing" under the protocol). Shipped as breaking commits
  (`fix(errors)!:`), so the changelog names the old messages for clients
  that match on text.
- **`show_error_details?/0`, an optional profile callback, default `false`**
  (`true` in 0.3.0), so an app that sets nothing exposes nothing and turns
  details on for development. Optional (`@optional_callbacks`; `Errors` reads
  it through `function_exported?/3`, `use AshRpc.Profile` defines it), and
  taken as `false` for a `@behaviour`-only profile without it
  (`test/profile_test.exs` "a profile that doesn't define
  show_error_details?/0 hides details") and for a runtime without a profile.
  `AshRpc.Test.Profile` returns `true`, so the suite checks the full errors.
  Chosen over routing `ErrorBuilder` errors through the handlers: one switch
  covers both error sources, and handlers keep seeing only Ash errors and
  exceptions.
- **One function applies it: `Errors.apply_details_setting/2`.** `to_errors/6`
  calls it after the protocol (or `raised_error/1`) and the hint, before the
  policy breakdown and the handlers; `ErrorBuilder.build_error_response/3`
  calls it on the map it builds (a list from `to_errors/6` already went
  through it, and a handler's additions must survive).
  `ErrorBuilder.input_error_at/3` doesn't: its one caller, the filter-value
  errors in `to_errors/6`, applies it after.
- **With `false`, `details.suggestion`, `details.expected` and `details.hint`
  are dropped from every map**, built-in or from an app's own impl, before
  the handlers (which may add one back). That includes the `action_not_found`
  suggestion when `action_not_found_suggestion/0` returns text, the
  `expected` on `invalid_filter_value`, `invalid_sort` and the param type
  errors, and the stale-client hint. Data keys stay (`reason`,
  `allowedFields`, `expectedMembers`, …): a generated client already has those
  names. "every pipeline reason loses its suggestion, expected and hint" runs
  every `ErrorCases` reason under both settings and checks nothing else changes.
- **With `false`, the `Exception.message/1` fallbacks become fixed
  messages.** The protocol only receives the exception, so an impl returns
  both: `message` as before plus `without_details`, a map of keys that
  replace the map's own (`nil` replaces nothing). `InvalidAttribute` and the
  three `InvalidArgument`s without a message: `"%{field} is invalid"`;
  `InvalidChanges` without one: `"Invalid changes"`, or `"%{field} is
  invalid"` with `vars.field` its first field when it has fields; `NotFound`
  `"Not found"`; `InvalidKeyset` `"Invalid keyset"`; `InvalidPage` `"Invalid
  pagination"`; `InvalidPrimaryKey` `"Invalid primary key"`; AshAuthentication's
  `InvalidToken` `"Invalid token"` (its reason names server params and
  internal actions; `test/ash_authentication_errors_test.exs`). A message set
  on the error is sent as it is (`without_details` is `nil`): usually the
  app's, but Ash sets some developer messages itself (a change that can't run
  atomically, an `InvalidQuery` from a type), only reachable through a
  misconfigured resource, so they are left as they are. App impls may set
  `without_details` too; it is documented in the protocol's "Error Format".
  Rejected: templates keyed by error type in `AshRpc.Errors` (a second list
  to keep in step) and `to_error/2` (breaks every app impl).
- **Each development setting has one job.** `show_error_details?/0` adds
  developer text to known errors, `show_policy_breakdowns?/0` the breakdown to
  policy errors, and `show_raised_errors?/0` the message of errors that are
  otherwise withheld. An app can put all three behind one switch without any
  known error changing its `type`. Before 0.5.0
  `show_raised_errors?/1` replaced the `type`, `message` and `vars` of every
  exception, so client code that checks `type` behaved differently in
  development.
- **`show_raised_errors?/0` is profile-wide; `error_handler/1` is per domain.**
  Who may see internals depends on the user or the endpoint, which can have
  its own profile, not on the domain. Keeping internals from the client is the
  defaults' job. The handler is for an app's own wording, translation or error
  codes, which can differ per domain, and its context doesn't name the domain,
  so it keeps its argument.

Docs: the `AshRpc.Profile` callback, the `AshRpc.Error` "Error Format", the
`AshRpc.ErrorBuilder` "Error handlers" section, `AshRpc.ErrorHandler` "The
error", the guide's "Errors in development" section
(`documentation/building-an-extension.md`), `usage-rules.md` and the wire
protocol's `details` row.

## `AshRpc.ErrorFormatter`

`AshRpc.ErrorFormatter.format(error, formatter)` formats every key of an error
map with the output formatter. Because `message`, `shortMessage` and the
strings in `details` are templates, it also rewrites `%{name}` placeholders to
match the renamed `vars`/`details` keys, so `"%{action_name}"` becomes
`"%{actionName}"` under `:camel_case`. Values inside `vars` are data: their
placeholders are not rewritten, but the keys of maps inside them are
formatted like every other key. Anything that is not a plain map is returned
unchanged. The pipeline applies it to every error in a failure response.

## Building responses by hand

- `AshRpc.error_response(profile, reason, opts \\ [])`: a client-formatted
  failure response for a pipeline reason or an exception (runs `ErrorBuilder`
  with no scope).
- `AshRpc.failure_response(profile, errors, opts \\ [])`: a client-formatted
  failure response for error maps you already built.

Both accept the `manifest:` option, like `run_action/4`. See
[decoration](decoration.md) for varying the formatter.
