# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Entrypoint do
  @moduledoc """
  The neutral, per-action contract an extension exposes through ash_rpc.

  Wire entrypoints are built at decoration by
  `c:AshRpc.MappingSource.entrypoint/1` and stored under
  `manifest.custom.ash_rpc.entrypoints`, keyed by `name`
  (`AshRpc.Manifest.entrypoint_lookup/1`).

  An extension can also build one itself and pass it to `AshRpc.run_action/4`
  or `AshRpc.validate_action/4` with the `entrypoint:` option. Its action must
  still be one of the manifest's entrypoints, typically one the mapping source
  returned `nil` for. Such an entrypoint isn't decorated, so decoration's
  checks don't run on it: a malformed `load_restrictions` reads as no
  restriction, and `AshRpc.Manifest.Decorator.check_untyped_structs!/4` is
  the extension's to run.

  ## Fields

    * `name` — the wire action name (a string), matched against the `action`
      param. Unique: two wire entrypoints with one name raise `ArgumentError`
      at decoration, as does a name that isn't a string.
    * `domain` (`nil`) — passed as `domain:` to every Ash call the request
      makes, and given to the profile's `c:AshRpc.Profile.error_handler/1`
      and `c:AshRpc.Profile.show_raised_errors?/1`.
    * `resource`, `action` — the manifest entrypoint's resource and action
      name. A wire entrypoint on a resource the mapping source doesn't expose
      raises `ArgumentError` at decoration, unless its action is a generic
      action.
    * `read_action` (`nil`, the primary read) — the read that finds an update
      or destroy's target record.
    * `get?` (`false`) — a read returns one record instead of a list.
    * `get_by` (`[]`) — fields taken from the `getBy` param. Non-empty also
      makes the read return one record.
    * `identities` (`[:_primary_key]`) — the identities an update or destroy
      accepts in the `identity` param. `[]` takes none: the target comes from
      `read_action` alone.
    * `not_found_error?` (`true`) — a one-record read that finds nothing is a
      `not_found` error; `false` returns `data: nil`.
    * `enable_filter?`, `enable_sort?` (`true`) — `false` rejects the
      `filter` / `sort` params.
    * `load_restrictions` (`:none`) — `{:allow, tree}` or `{:deny, tree}`,
      where `tree` is a `t:load_tree/0` (see Load restrictions below).
    * `exposed_metadata_fields` (`[]`) — the action metadata fields the client
      may request with `metadataFields`. Decoration raises `ArgumentError`
      when it isn't a list of the action's metadata names.
    * `metadata_field_names` (`%{}`) — client-name overrides for those fields
      (atoms to strings, checked at decoration); the others use the output
      formatter.
    * `client_metadata_field_names` (`%{}`) — written by the decorator, which
      overwrites any value; mapping sources leave it unset. For an entrypoint
      passed with `entrypoint:`, leave it empty and the names come from
      `metadata_field_names` and the output formatter.
    * `preset_fields` (`nil`) — never read by ash_rpc. It carries an
      extension's own data for entrypoints it builds itself.

  ## Load restrictions

  A load tree uses keyword syntax: `[:author, comments: [:post]]`. Its paths
  are lists of internal names from the selection root: field names, and
  union member names for a member's fields (`[:content, :text, :display_text]`).

  Loads are relationships, calculations and aggregates, at any depth: inside
  embedded resources, aggregate values, calculation results, union members,
  relationship query options and pages. Plain attributes never are. An
  embedded or union attribute counts only when its selection loads something.

    * `{:allow, tree}`: a load is allowed when its path is in the tree, or
      leads to one that is (`comments` for `[comments: [:post]]`). Children of
      an allowed path are not: `[:author]` doesn't allow `author.posts`.
      `{:allow, []}` allows no load.
    * `{:deny, tree}`: a load is denied when its path is in the tree or under
      one that is. A nested entry denies only the nested path:
      `[comments: [:post]]` leaves `comments` loadable.

  The first offending load fails the request with `load_not_allowed` or
  `load_denied`. Load restrictions shape an entrypoint's surface. They are
  not authorization: Ash policies still run on every load.

  Decoration raises `ArgumentError` for a wire entrypoint whose
  `load_restrictions` is anything other than `:none`, `{:allow, tree}` or
  `{:deny, tree}` (a single atom also counts as a tree), and for an empty
  nested tree such as `[comments: []]`: it would deny nothing under `:deny`
  and forbid `comments` under `:allow`. Write `:comments` to restrict the
  field itself.
  """

  @typedoc """
  Field names, nested as `{field, [entry]}`, for `load_restrictions`. A
  single field name is a tree too, at the top level only.
  """
  @type load_tree :: atom() | [load_entry()]

  @typedoc "One entry of a `t:load_tree/0`: a field name, or a field and the entries under it."
  @type load_entry :: atom() | {atom(), [load_entry()]}

  @typedoc "An entrypoint. See the module doc for each field and its default."
  @type t :: %__MODULE__{
          name: String.t(),
          domain: module() | nil,
          resource: module(),
          action: atom(),
          read_action: atom() | nil,
          get?: boolean(),
          get_by: [atom()],
          identities: [atom()],
          not_found_error?: boolean(),
          enable_filter?: boolean(),
          enable_sort?: boolean(),
          load_restrictions: :none | {:allow, load_tree()} | {:deny, load_tree()},
          exposed_metadata_fields: [atom()],
          metadata_field_names: %{atom() => String.t()},
          client_metadata_field_names: %{String.t() => atom()},
          preset_fields: list() | nil
        }

  defstruct [
    :name,
    :domain,
    :resource,
    :action,
    :read_action,
    get?: false,
    get_by: [],
    identities: [:_primary_key],
    not_found_error?: true,
    enable_filter?: true,
    enable_sort?: true,
    load_restrictions: :none,
    exposed_metadata_fields: [],
    metadata_field_names: %{},
    client_metadata_field_names: %{},
    preset_fields: nil
  ]
end
