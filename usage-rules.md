<!--
SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# AshRpc Usage Rules

## Quick Reference

AshRpc is a runtime for extensions that expose Ash actions to a client. It has
no DSL and no code generation. An extension wires it in four steps:

1. **Mapping source**: a module with `@behaviour AshRpc.MappingSource`
   (`output_formatter/0`, `exposed_resource?/1`, `field_names/1`,
   `argument_names/2`, `type_field_names/1`, `entrypoint/1`). It is called
   when the manifest is decorated, not per request, except
   `type_field_names/1`: the runtime falls back to it for a type missing from
   the type lookup or decorated without overrides.
2. **Manifest**: `Ash.Info.Manifest.Generator.generate/1`, then
   `AshRpc.Manifest.Decorator.decorate(manifest, MyExt.MappingSource)`. Build
   it once and cache it; a module exporting `manifest/0` serves it.
3. **Profile**: `use AshRpc.Profile, manifest: MyExt.Manifest`, overriding
   `error_handler/1`, `show_raised_errors?/1`, `show_policy_breakdowns?/0`,
   `rescue_exceptions?/0`, `stale_client_hint/0`,
   `action_not_found_suggestion/0` or `show_error_details?/0` as needed.
4. **Transport**: `AshRpc.Plug.run/2` / `validate/2` in a controller,
   `use AshRpc.Channel, profile: MyExt.RpcProfile` in a channel, or
   `AshRpc.run_action/4` / `AshRpc.validate_action/4` with an
   `%AshRpc.Context{}`.

Responses are always maps, never tuples:
`%{"success" => true, "data" => …}` or `%{"success" => false, "errors" => [...]}`,
with keys under the output formatter. `AshRpc.Plug` sends both with status 200;
only an exception raised while handling the request gets its own status
(`Plug.Exception.status/1`, 500 for most) and is reraised after the response.

## Do

- Send client names only: the output formatter's form of each name, or the
  mapping source's override. Names are matched exactly, so `view_count` under
  `:camel_case` is an unknown field.
- Return `%Ash.Union{type: member, value: value}` from a generic action whose
  return is a union (or an array of unions). A bare member value is an
  `invalid_union_return` error.
- Convert untyped data that Jason can't encode (structs, tuples, keyword
  lists, `Duration`) in the action, or give the return a type (a resource, an
  `Ash.TypedStruct`, a typed map). An unconstrained `:map` or `:term` is sent
  as the action produced it.
- Mark secret attributes `sensitive?: true`. When untyped data fails to
  encode, the error message `inspect`s the value, private attributes
  included unless they are sensitive.
- Declare fields for map-like custom types with `custom_type_fields/1`.
  Decoration raises `AshRpc.Manifest.UntypedStructError` for one that a wire
  entrypoint reaches undeclared.
- Check entrypoints your extension serves itself with
  `AshRpc.Manifest.Decorator.check_untyped_structs!/4`.
- Call `AshRpc.Manifest.put_lookups/1` after changing a decorated manifest
  yourself.
- Recompile ash_rpc (`mix deps.compile ash_rpc --force`) after adding `plug`,
  `phoenix` or `ash_authentication`.

## Don't

- Don't pass an undecorated manifest to the runtime: `AshRpc.Runtime.new/2`
  and the `run_action` family raise `ArgumentError`.
- Don't rely on an error handler to redact the errors ash_rpc builds from a
  malformed request (`action_not_found`, `unknown_field`, `unknown_input` for
  an `input` key, `load_denied`, …): they skip the handlers. Only the errors
  inside a `filter` or `sort` value reach them, with Ash errors and
  exceptions (see `AshRpc.ErrorHandler`).
- Don't treat `load_restrictions` as authorization. Ash policies still run on
  every load.
- Don't parse client names with a formatter. Resolve them with
  `AshRpc.ClientNames`.
- Don't change a cached manifest in tests. Decorate a fresh one, or use
  `AshRpc.Manifest.redecorate/2`, and pass it as the `:manifest` option.
- Don't enable `show_raised_errors?/1` or `show_policy_breakdowns?/0` in
  production: they expose internals. The same goes for
  `show_error_details?/0`, which sends text for developers. All three default
  to `false`.
