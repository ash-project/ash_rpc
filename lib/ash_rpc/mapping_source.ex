# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.MappingSource do
  @moduledoc """
  Compile-time source of one extension's client-facing contract: client
  names, which resources are exposed, which manifest entrypoints go on the
  wire (as `AshRpc.Entrypoint`s), and field declarations for custom types.

  `AshRpc.Manifest.Decorator.decorate/3` calls these callbacks while the
  extension builds its manifest and precomputes the results under
  `custom.ash_rpc`. The runtime never calls them, with one exception:
  `c:type_field_names/1` is the fallback for type modules that aren't in the
  manifest's type lookup, or that are in it without decorated overrides
  (declared custom types excepted). See
  `AshRpc.Introspection.type_field_name_overrides/2`.

  `c:custom_type_fields/1` and `c:custom_type_fields_hint/1` are optional. An
  extension whose declarations need state passes
  `AshRpc.Manifest.Decorator.decorate/3`'s `custom_type_fields:` and
  `custom_type_fields_hint:` options instead, which replace the callbacks
  (the hint option takes any `t:AshRpc.Manifest.UntypedStructError.hint/0`).
  """

  @typedoc """
  How internal names become client names: a built-in casing, or
  `{module, fun}` / `{module, fun, extra_args}`, called with a name (then
  `extra_args`) and returning a string. The name is an atom or a string: the
  formatter names the manifest at decoration, and also the response and
  error keys on every request, so it must accept both.
  """
  @type formatter ::
          :camel_case
          | :snake_case
          | :pascal_case
          | {module(), atom()}
          | {module(), atom(), list()}

  @doc """
  The output formatter for every client name. Read once, at decoration;
  `AshRpc.Manifest.Decorator.decorate/3`'s `:output_formatter` option
  overrides it. A formatter that returns a non-string or raises fails
  decoration with `ArgumentError`.
  """
  @callback output_formatter() :: formatter()

  @doc """
  Whether `resource` is part of the client contract. It is asked for every
  domain and embedded resource in the manifest. Only exposed resources get
  `c:field_names/1` / `c:argument_names/2` overrides and can be reached
  through relationships. Unexposed embedded resources, and unexposed
  resources an entrypoint takes as a struct input, get formatter-only names.
  A wire entrypoint (`c:entrypoint/1`) on an unexposed resource raises
  `ArgumentError` at decoration, unless its action is a generic action.
  """
  @callback exposed_resource?(resource :: module()) :: boolean()

  @doc """
  Client-name overrides for an exposed resource's fields and relationships,
  used verbatim; unlisted names use the output formatter. Not called for
  unexposed resources. An entry that doesn't map an atom to a string raises
  `ArgumentError` at decoration; an entry for a name that isn't one of the
  resource's fields in the manifest is ignored.
  """
  @callback field_names(resource :: module()) :: %{atom() => String.t()}

  @doc """
  Client-name overrides for an action's inputs (arguments and accepted
  attributes), used verbatim. They win over a same-named field's client
  name. Called for each manifest entrypoint action of an exposed resource.
  An entry that doesn't map an atom to a string raises `ArgumentError` at
  decoration.
  """
  @callback argument_names(resource :: module(), action :: atom()) :: %{atom() => String.t()}

  @doc """
  Client-name overrides for the fields of a named type module (a NewType, a
  TypedStruct, or the like); unlisted fields use the output formatter. Return
  `nil`, not `%{}`, when the type has none. It is not asked about declared
  custom types, which are named by their field specs. It is called at
  decoration and, as a fallback, at runtime (see the module doc). At
  decoration, an entry that doesn't map an atom to a string raises
  `ArgumentError`.
  """
  @callback type_field_names(type :: module()) :: %{atom() => String.t()} | nil

  @doc """
  Builds the wire contract for one manifest entrypoint, called once for each.
  Set `resource: e.resource, action: e.action.name` and a unique string
  `name`. Return `nil` to keep it off the wire. An extension that serves it
  itself then checks it with
  `AshRpc.Manifest.Decorator.check_untyped_structs!/4`.

  Decoration raises `ArgumentError` for a return that is neither an
  `%AshRpc.Entrypoint{}` nor `nil`, and for a wire entrypoint whose `name`
  isn't a string or is taken, whose resource isn't exposed
  (`c:exposed_resource?/1`) when its action isn't a generic action, whose
  `load_restrictions` are malformed, whose `exposed_metadata_fields` aren't
  the action's metadata names, or whose `metadata_field_names` aren't a map
  (or keyword list) of atoms to strings (see `AshRpc.Entrypoint`).
  """
  @callback entrypoint(Ash.Info.Manifest.Entrypoint.t()) :: AshRpc.Entrypoint.t() | nil

  @typedoc """
  `{field_name, opts}`, in the format of a typed map's `fields` constraint:
  `type:` (required), `constraints:`, `allow_nil?:` (default `true`),
  `description:`, plus `client_name:` (a string), the field's client name.
  Two fields with one client name raise
  `AshRpc.Manifest.NameCollisionError`. A field without one is named by the
  output formatter. A declared type's names come from its specs alone, and
  `c:type_field_names/1` isn't read for it.
  """
  @type field_spec :: {atom(), keyword()}

  @doc """
  Fields for a custom `use Ash.Type` module (a `kind: :unknown` node in the
  manifest), or `nil` when it declares none. Decoration makes a declared
  module a named `kind: :map` type and its uses `:type_ref`s to it.

  It is asked once per module, for every custom type module decoration
  meets, so return `nil` for types that need no declaration. `[]`, a
  malformed spec or a field declared twice raises `ArgumentError`.
  `AshRpc.Manifest.Decorator.decorate/3`'s `custom_type_fields:` option
  replaces this callback.
  """
  @callback custom_type_fields(module()) :: [field_spec()] | nil

  @doc """
  Extra text appended to the `AshRpc.Manifest.UntypedStructError` raised for
  an undeclared map-like custom type `module` on a wire entrypoint; `nil`
  adds none.
  """
  @callback custom_type_fields_hint(module()) :: String.t() | nil

  @optional_callbacks custom_type_fields: 1, custom_type_fields_hint: 1
end
