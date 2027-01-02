# Change Log

All notable changes to this project will be documented in this file.
See [Conventional Commits](Https://conventionalcommits.org) for commit guidelines.

<!-- changelog -->

## [v0.6.0](https://github.com/ash-project/ash_rpc/compare/v0.5.0...v0.6.0) (2027-01-02)

**Security:** up to 0.5.0, a relationship selected with query options (`filter`,
`sort`, `page`, `limit`, `offset`) was read without the request's actor. In a
domain with `authorize :when_requested` it wasn't authorized at all, so a client
could get past the related resource's policies by adding an option. In other
domains its policies ran without an actor. Upgrade if you serve relationships to
resources with policies.

Such a relationship is now read as one selected with a plain field list:

- Ash prepares its query, with the request's actor, tenant, shared context and
  domain, and the relationship's own read action and arguments. Before,
  `read_action_arguments` weren't passed, a `through` path could be read with
  the wrong action, and a resource without a domain failed.
- If a preparation of its read action sets a limit or an offset, that now
  replaces the client's `limit` or `offset`. The client's `sort` now goes before
  one a preparation sets.
- `page` is now `pagination_not_supported` on manual, `no_attributes?` and
  `through` path relationships. Ash ignores it there, so a client got the whole
  list. `AshRpc.Manifest.Custom.relationship_pagination/1` returns `:none` for
  them, so regenerate a client built from it.
- An error a preparation of its read action adds now comes after a create,
  update or destroy has run, as with a plain field list. Filter and sort errors
  still refuse the request first.

`AshRpc.validate_action/4` now handles an exception raised while building the
action, by a change for example, as `run_action/4` does. It is logged,
`AshRpc.Plug` answers with the exception's status (500 for most) instead of 200
and reraises it, and it propagates when `rescue_exceptions?/0` is `false`.

### Breaking Changes:

* validation: handle an exception from building an action as run_action does by [@Torkan](https://github.com/Torkan)

* relationships: refuse `page` on a relationship Ash never pages by [@Torkan](https://github.com/Torkan)

* relationships: read a relationship with query options as a plain selection by [@Torkan](https://github.com/Torkan)



### Bug Fixes:

* manifest: decorate a `through` relationship with the read action its path ends in by [@Torkan](https://github.com/Torkan)

## [v0.5.0](https://github.com/ash-project/ash_rpc/compare/v0.4.0...v0.5.0) (2027-01-02)

`show_raised_errors?` is now set for the whole profile, and only affects errors
whose details are otherwise withheld. An exception an action raises is handled
like an error it returns:

- Rename `show_raised_errors?/1` to `show_raised_errors?/0` and drop its
  argument. `error_handler/1` still gets the domain.
- A profile that still defines `show_raised_errors?/1` isn't asked. With
  `use AshRpc.Profile` the setting is then `false`, and the compiler warns if
  the function has `@impl`. A profile with only `@behaviour AshRpc.Profile` must
  define `show_raised_errors?/0`.
- With the setting on, errors with an `AshRpc.Error` impl now keep their `type`,
  `message` and `vars`: a policy error is `forbidden`, no longer `policy`.
  Crashes and other unknown errors, errors without an impl, and errors whose
  impl raises still show the exception's own message. That now includes crashes
  inside an action, which a profile that answered per domain missed.
- When an action raises, `error_handler/1` now gets the entrypoint's domain
  instead of `nil`, the resource's `handle_rpc_error/2` runs too, and both get
  the request's Ash context. A handler that drops errors it doesn't recognise
  now drops these as well, which leaves the client an empty `errors` list.
- `path` and `fields` of an Ash error an action raises now use the client names
  of the action and resource, as for a returned one.

### Breaking Changes:

* errors: handle an exception an action raises with the request's domain by [@Torkan](https://github.com/Torkan)

* profile: show raised errors profile-wide, only when otherwise withheld by [@Torkan](https://github.com/Torkan)



## [v0.4.0](https://github.com/ash-project/ash_rpc/compare/v0.3.0...v0.4.0) (2027-01-01)

Error responses no longer carry text for developers by default, and an
exception over HTTP is no longer answered with 200:

- `show_error_details?/0` now defaults to `false`, also for a profile that
  doesn't define it. `details.suggestion` and `details.expected` are left out,
  and Ash's own messages are replaced with fixed ones, such as "Not found". To
  keep these in responses, return `true` from it, usually in development only.
- `false` now also removes `details.hint`, so the `stale_client_hint/0` text is
  only sent when details are shown.
- `AshRpc.Plug` answers an exception raised while handling a request with its
  `Plug.Exception.status/1`, 500 for most. The body is the same failure
  response as before, so a client should read it whatever the status. Errors
  an action returns are still sent with 200.

ash_rpc now requires Ash 3.43.3 or later, which fixes several security
advisories. Since Ash 3.43, keysets sorted by private or policy-protected
fields no longer contain those values. Set Ash's `:keyset_signing_secret`
config to have keysets encrypted instead.

### Breaking Changes:

* profile: hide error details from clients by default by [@Torkan](https://github.com/Torkan)

* plug: answer a raised exception with its Plug.Exception status by [@Torkan](https://github.com/Torkan)



### Features:

* log rescued exceptions with crash_reason metadata by [@Torkan](https://github.com/Torkan)

### Bug Fixes:

* errors: keep fields and path with show_raised_errors? by [@xantrac](https://github.com/xantrac) [(#13)](https://github.com/ash-project/ash_rpc/pull/13)

* errors: send a Regex in error vars as its source pattern by [@danielschnee](https://github.com/danielschnee) [(#12)](https://github.com/ash-project/ash_rpc/pull/12)

## [v0.3.0](https://github.com/ash-project/ash_rpc/compare/v0.2.0...v0.3.0) (2026-12-14)

Error messages no longer name resource modules. Clients that match on an
error's `message` need these changes; matching on `type` keeps working,
except for the second case:

- `tenant_required`: was "Queries against the <Resource> resource require a
  tenant to be specified", now "Tenant required".
- A create, update or destroy without a tenant: was `invalid_changes` with
  "<Resource> changesets require a tenant to be specified", now
  `tenant_required` with "Tenant required".
- `forbidden_field`: was "Forbidden: cannot access <field> on <Resource>",
  now "Forbidden field %{field}", with the field's client name in
  `vars.field`.

The new `show_error_details?/0` profile callback defaults to `true`, so no
other response changes unless a profile returns `false`.

### Breaking Changes:

* errors: send a changeset's missing tenant as tenant_required without the resource module by [@Torkan](https://github.com/Torkan)

* errors: send fixed TenantRequired and ForbiddenField messages without the resource module by [@Torkan](https://github.com/Torkan)



### Features:

* profile: add show_error_details?/0 to keep developer text out of client errors by [@Torkan](https://github.com/Torkan)

### Bug Fixes:

* errors: send a fixed InvalidToken message when the profile hides details by [@Torkan](https://github.com/Torkan)

## [v0.2.0](https://github.com/ash-project/ash_rpc/tree/v0.2.0) (2026-12-10)

The first release of this library. `ash_rpc` 0.1.0 to 0.1.3 on Hex are an
earlier, unrelated package (a tRPC integration for Ash) whose name was handed
over to this project; 0.2.0 shares no code or API with them. If you depend on
0.1.x, pin `~> 0.1.0`. The breaking changes and fixes below are relative to
this library's unreleased development history.

### Breaking Changes:

* errors: log unknown_error failures and send them as internal_error by [@Torkan](https://github.com/Torkan)

* filter: reject filter values the field's type can't cast, and boolean statements by [@Torkan](https://github.com/Torkan)

* filter: cast structured filter values and reject operators their values can't take by [@Torkan](https://github.com/Torkan)

* pipeline: reject unknown metadataFields entries by [@Torkan](https://github.com/Torkan)

* resolve client names by exact lookup and reject unknown input keys by [@Torkan](https://github.com/Torkan)



### Features:

* profile: add rescue_exceptions?/0, and reraise from AshRpc.Plug by [@Torkan](https://github.com/Torkan)

* accept "page": false to turn off optional pagination by [@Torkan](https://github.com/Torkan)

* add AshRpc.parse_action/4 by [@Torkan](https://github.com/Torkan)

* introspection: add sort_field_status/3 and sortable_field?/3 by [@Torkan](https://github.com/Torkan)

* errors: map AshAuthentication's AuthenticationFailed and InvalidToken errors by [@Torkan](https://github.com/Torkan)

* filter: expose the operator value type and sort modifier rules by [@Torkan](https://github.com/Torkan)

* introspection: add filter_value_kind/2 and filter_operator_allowed?/3 by [@Torkan](https://github.com/Torkan)

* introspection: add find_type/4 for extensions' type-tree checks by [@Torkan](https://github.com/Torkan)

* manifest: reject map-like custom types without declared fields by [@Torkan](https://github.com/Torkan)

* value-formatter: output only declared fields of typed maps and structs by [@Torkan](https://github.com/Torkan)

* manifest: decorate declared custom types as named typed maps by [@Torkan](https://github.com/Torkan)

* introspection: reject untyped structs inside composite custom types by [@Torkan](https://github.com/Torkan)

* manifest: reject untyped structs at decoration and send untyped data as produced by [@Torkan](https://github.com/Torkan)

* introspection: find untyped structs in manifest type trees by [@Torkan](https://github.com/Torkan)

* manifest: add forward readers for type, union member and metadata client names by [@Torkan](https://github.com/Torkan)

* manifest: decorate unexposed embedded resources with formatter-only names by [@Torkan](https://github.com/Torkan)

* value_formatter: add format_input/3 for formatting one typed input value by [@Torkan](https://github.com/Torkan)

* let the profile set the action_not_found suggestion by [@Torkan](https://github.com/Torkan)

* transport: add optional Plug and Phoenix channel adapters by [@Torkan](https://github.com/Torkan)

* rpc: add profile, runtime and pipeline behind run_action/validate_action by [@Torkan](https://github.com/Torkan)

* fields: add field selection, load restrictions and result processing by [@Torkan](https://github.com/Torkan)

* errors: add error protocol, builder and pluggable error handlers by [@Torkan](https://github.com/Torkan)

* format: add field name, value, input and output formatters by [@Torkan](https://github.com/Torkan)

* manifest: add mapping source behaviour and manifest decorator by [@Torkan](https://github.com/Torkan)

### Bug Fixes:

* decorator: reference declared custom types on unexposed resources by [@Torkan](https://github.com/Torkan)

* reject malformed wire input and selections that can't be loaded by [@Torkan](https://github.com/Torkan)

* errors: fail closed on any bad handler result, build the runtime before rescuing by [@Torkan](https://github.com/Torkan)

* decoration: validate mapping-source returns and wire entrypoints by [@Torkan](https://github.com/Torkan)

* input: locate union input errors and keep earlier misses by [@Torkan](https://github.com/Torkan)

* result: extract selections nested into tuple elements by [@Torkan](https://github.com/Torkan)

* decorator: reject malformed load_restrictions and custom_type_fields by [@Torkan](https://github.com/Torkan)

* manifest: raise in fetch!/1 when a Spark module persists no manifest by [@Torkan](https://github.com/Torkan)

* introspection: let an argument_names entry win over a same-named field by [@Torkan](https://github.com/Torkan)

* introspection: report a default limit only when the action sets one by [@Torkan](https://github.com/Torkan)

* fields: load calculations through union values, reject them under typed values by [@Torkan](https://github.com/Torkan)

* filter: coerce scalar filter values as Ash does by [@Torkan](https://github.com/Torkan)

* introspection: read :same as the element type when the field side is an array by [@Torkan](https://github.com/Torkan)

* fields: reject calculations selected in an aggregate's value by [@Torkan](https://github.com/Torkan)

* pipeline: pass the entrypoint's domain to read, create and generic actions by [@Torkan](https://github.com/Torkan)

* translate client names and reject malformed shapes across requests, output and errors by [@Torkan](https://github.com/Torkan)

* filter: translate client names in filter operator values by [@Torkan](https://github.com/Torkan)

* errors: name getBy and identity by their client names in error text by [@Torkan](https://github.com/Torkan)

* pipeline: read input and identity request keys through the output formatter by [@Torkan](https://github.com/Torkan)

* preserve mapped metadata field names in mutation responses by [@Torkan](https://github.com/Torkan)

* formatting: normalize scalar, resource and union values on unextracted output by [@Torkan](https://github.com/Torkan)

* pipeline: return not_found when destroying a missing record by [@Torkan](https://github.com/Torkan)

* fields: reject field selection on generic actions without returns by [@Torkan](https://github.com/Torkan)

* errors: stop inspecting unrecognised error terms into responses by [@Torkan](https://github.com/Torkan)

* result-processor: read typed-map fields by their string keys too by [@Torkan](https://github.com/Torkan)

* manifest: name declared custom types by their specs and keep them on redecorate by [@Torkan](https://github.com/Torkan)

* introspection: treat a field-bearing struct without instance_of as field-selectable by [@Torkan](https://github.com/Torkan)

* errors: resolve error paths and field names through decorated client names by [@Torkan](https://github.com/Torkan)

* manifest: decorate unexposed struct-input resources and name map_with_tag tags by member by [@Torkan](https://github.com/Torkan)

* errors: report unknown sort/filter names and operators as client errors by [@Torkan](https://github.com/Torkan)

* errors: send client-cased string paths and reasons in pipeline errors by [@Torkan](https://github.com/Torkan)

* errors: template required messages and unwrap nested reactor step errors by [@Torkan](https://github.com/Torkan)

* errors: name arguments as sent and keep Ash internals out of errors by [@Torkan](https://github.com/Torkan)

* input: let Ash report a failed struct argument cast as invalid_argument by [@Torkan](https://github.com/Torkan)

* fields: reject an empty selection on a complex union member by [@Torkan](https://github.com/Torkan)

* log exceptions rescued in run_action and validate_action by [@Torkan](https://github.com/Torkan)

* report bad generic-action arguments and unknown calculation args keys as client errors by [@Torkan](https://github.com/Torkan)

* return wire errors for exceptions raised in run_action and validate_action by [@Torkan](https://github.com/Torkan)

* pipeline: format pages and bulk results against the resource by [@Torkan](https://github.com/Torkan)

* correct Request typespec and redundant guard flagged by dialyzer by [@Torkan](https://github.com/Torkan)
