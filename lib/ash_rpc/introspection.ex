# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Introspection do
  @moduledoc groups: [
               "Actions",
               "Pagination and metadata",
               "Type-tree walks",
               "Named types",
               "Filters",
               "Sorting"
             ]
  @moduledoc """
  Action and type helpers over a decorated `Ash.Info.Manifest`, for ash_rpc's
  pipeline and for extensions.

  Shape comes from manifest structs (`%Ash.Info.Manifest.Action{}`,
  `%Ash.Info.Manifest.Type{}`, `%Ash.Info.Manifest.Field{}`) and from the
  lookups of a decorated manifest. Most helpers take a map of lookups
  (`t:type_lookups/0`, or `:action_lookup` for `get_action!/3`), which an
  `%AshRpc.Runtime{}` qualifies as. `compute_return_classification/2`,
  `named_type_definition/2` and `untyped_data_type?/2` take the bare type
  lookup instead (`runtime.type_lookup`, or `AshRpc.Manifest.type_lookup/1`).

    * Actions: `get_action!/3` (which documents the action shape) and
      `compute_return_classification/2`.
    * Pagination and metadata: the `action_*?/1` predicates,
      `get_exposed_metadata_fields/2` and `metadata_enabled?/1`.
    * Type-tree walks, for decoration and extensions' compile-time checks:
      `find_type/4`, `find_type_root/4`, `find_untyped_struct/2`,
      `find_untyped_root/2`, and the tests `untyped_struct?/1` and
      `map_like_custom_type?/2`. All but `find_type/4` and `find_type_root/4`
      may load type modules.
    * Named types: `named_type_definition/2`, `resolve_named_type/2`,
      `untyped_data_type?/2` and `type_field_name_overrides/2`.
    * Filter rules shared by `AshRpc.FilterInput` and client generators:
      `filter_value_kind/2`, `filter_operator_allowed?/3` and
      `filter_operator_value_type/2`.
    * Sort rules shared by `AshRpc.FilterInput` and client generators:
      `sort_field_status/3` and `sortable_field?/3`.
  """

  @doc group: "Pagination and metadata"
  @doc """
  Returns true for a list read (`type: :read`, not `get?`) with a pagination
  config, offset or keyset. `action` is an `%Ash.Info.Manifest.Action{}`; the
  other `action_*?/1` predicates take one too, and answer false when
  `pagination` is `nil`.

  ## Examples

      iex> AshRpc.Introspection.action_supports_pagination?(%Ash.Info.Manifest.Action{type: :read, get?: false, pagination: %Ash.Info.Manifest.Pagination{keyset?: true}})
      true

      iex> AshRpc.Introspection.action_supports_pagination?(%Ash.Info.Manifest.Action{type: :read, get?: false, pagination: nil})
      false

      iex> AshRpc.Introspection.action_supports_pagination?(%Ash.Info.Manifest.Action{type: :read, get?: true, pagination: %Ash.Info.Manifest.Pagination{offset?: true}})
      false
  """
  def action_supports_pagination?(action) do
    action.type == :read and not action.get? and has_pagination_config?(action)
  end

  @doc group: "Pagination and metadata"
  @doc """
  Returns true if the action supports offset-based pagination.
  """
  def action_supports_offset_pagination?(action) do
    case get_pagination_config(action) do
      nil -> false
      pagination_config -> Map.get(pagination_config, :offset?, false)
    end
  end

  @doc group: "Pagination and metadata"
  @doc """
  Returns true if the action supports keyset-based pagination.
  """
  def action_supports_keyset_pagination?(action) do
    case get_pagination_config(action) do
      nil -> false
      pagination_config -> Map.get(pagination_config, :keyset?, false)
    end
  end

  @doc group: "Pagination and metadata"
  @doc """
  Returns true if the action requires pagination.
  """
  def action_requires_pagination?(action) do
    case get_pagination_config(action) do
      nil -> false
      pagination_config -> Map.get(pagination_config, :required?, false)
    end
  end

  @doc group: "Pagination and metadata"
  @doc """
  Returns true if the action's pagination is countable (`countable?`; Ash's
  `countable: :by_default` counts).
  """
  def action_supports_countable?(action) do
    case get_pagination_config(action) do
      nil ->
        false

      pagination_config ->
        # Ash.Info.Manifest.Pagination uses `:countable?`; raw Ash uses `:countable`
        Map.get(pagination_config, :countable?) || Map.get(pagination_config, :countable, false)
    end
  end

  @doc group: "Pagination and metadata"
  @doc """
  Returns true if the action has a default limit configured.
  """
  def action_has_default_limit?(action) do
    case get_pagination_config(action) do
      nil -> false
      pagination_config -> not is_nil(Map.get(pagination_config, :default_limit))
    end
  end

  defp has_pagination_config?(action) do
    case action do
      %{pagination: pagination} when is_map(pagination) -> true
      _ -> false
    end
  end

  defp get_pagination_config(action) do
    case action do
      %{pagination: pagination} when is_map(pagination) -> pagination
      _ -> nil
    end
  end

  @doc false
  # Returns `true` if `input_name` refers to an accepted attribute on `resource`
  # (i.e. present in the manifest resource's `fields` map) rather than a
  # declared action argument. An argument named like a field is reported as an
  # attribute too, since the manifest's inputs don't tell the two apart.
  def accepted_attribute?(resource, input_name, resource_lookup) do
    case Map.get(resource_lookup || %{}, resource) do
      %Ash.Info.Manifest.Resource{fields: fields} when is_map(fields) ->
        Map.has_key?(fields, input_name)

      _ ->
        false
    end
  end

  @doc group: "Actions"
  @doc """
  Classifies what a generic action returns, for field selection. It takes
  an explicit `type_lookup` (`Ash.Info.Manifest.type_lookup/1`) so it can run
  during decoration. Decoration stores the result on every entrypoint action,
  where `AshRpc.Manifest.Custom.action_return_classification/1` reads it.

  `returns` is unwrapped once: an array gives the `array_of_*` variant, and a
  `:type_ref` resolves through `type_lookup`, raising when the lookup lacks
  it. `fields` are the manifest's field descriptors (`%{name:, type:, …}`).

  - `{:ok, :resource, module}` / `{:ok, :array_of_resource, module}`: a
    resource or embedded resource
  - `{:ok, :typed_map, fields}` / `{:ok, :array_of_typed_map, fields}`: a
    map, keyword or tuple with fields, or a `:struct` with `fields` and no
    `instance_of`
  - `{:ok, :typed_struct, {module, fields}}` /
    `{:ok, :array_of_typed_struct, {module, fields}}`: a `:struct` with
    `fields` and an `instance_of` (a TypedStruct or similar)
  - `{:ok, :unconstrained_map, nil}` /
    `{:ok, :array_of_unconstrained_map, nil}`: a map, keyword or tuple
    without fields
  - `{:error, :not_generic_action}`: `action.type` isn't `:action`
  - `{:error, :not_field_selectable_type}`: anything else (scalars, unions,
    untyped structs, nested arrays, no `returns`)
  """
  def compute_return_classification(action, type_lookup) do
    if action.type != :action do
      {:error, :not_generic_action}
    else
      check_action_returns(action, type_lookup)
    end
  end

  defp check_action_returns(action, type_lookup) do
    {base_type, is_array} = unwrap_return_type(action, type_lookup)

    case classify_return_type(base_type, type_lookup) do
      {:resource, module} ->
        if is_array do
          {:ok, :array_of_resource, module}
        else
          {:ok, :resource, module}
        end

      {:typed_map, fields} ->
        if is_array do
          {:ok, :array_of_typed_map, fields}
        else
          {:ok, :typed_map, fields}
        end

      {:typed_struct, {module, fields}} ->
        if is_array do
          {:ok, :array_of_typed_struct, {module, fields}}
        else
          {:ok, :typed_struct, {module, fields}}
        end

      :unconstrained_map ->
        if is_array do
          {:ok, :array_of_unconstrained_map, nil}
        else
          {:ok, :unconstrained_map, nil}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp unwrap_return_type(action, type_lookup) do
    case action.returns do
      %Ash.Info.Manifest.Type{kind: :array, item_type: item_type} ->
        {item_type, true}

      %Ash.Info.Manifest.Type{kind: :type_ref, module: module} ->
        {Ash.Info.Manifest.get_type!(type_lookup, module), false}

      type ->
        {type, false}
    end
  end

  # Classifies a return type into a category for field selectability
  @spec classify_return_type(Ash.Info.Manifest.Type.t() | nil, map()) ::
          {:resource, module()}
          | {:typed_map, [map()]}
          | {:typed_struct, {module(), [map()]}}
          | :unconstrained_map
          | {:error, atom()}
  defp classify_return_type(%Ash.Info.Manifest.Type{kind: :type_ref, module: module}, type_lookup) do
    type_lookup
    |> Ash.Info.Manifest.get_type!(module)
    |> classify_return_type(type_lookup)
  end

  defp classify_return_type(
         %Ash.Info.Manifest.Type{kind: kind, resource_module: mod},
         _type_lookup
       )
       when kind in [:resource, :embedded_resource] and not is_nil(mod) do
    {:resource, mod}
  end

  defp classify_return_type(
         %Ash.Info.Manifest.Type{kind: :struct, fields: fields, instance_of: inst},
         _type_lookup
       )
       when is_list(fields) and fields != [] and not is_nil(inst) do
    {:typed_struct, {inst, fields}}
  end

  # Without `instance_of` there is no struct module behind the fields, so the
  # value is selected like a typed map (matching the field selector).
  defp classify_return_type(
         %Ash.Info.Manifest.Type{kind: :struct, fields: fields},
         _type_lookup
       )
       when is_list(fields) and fields != [] do
    {:typed_map, fields}
  end

  defp classify_return_type(
         %Ash.Info.Manifest.Type{kind: kind} = type_info,
         _type_lookup
       )
       when kind in [:map, :keyword, :tuple] do
    fields = Ash.Info.Manifest.Type.get_fields(type_info)

    if fields != [] do
      {:typed_map, fields}
    else
      :unconstrained_map
    end
  end

  defp classify_return_type(_type, _type_lookup), do: {:error, :not_field_selectable_type}

  @doc group: "Pagination and metadata"
  @doc """
  Gets the list of metadata fields that should be exposed for an action.

  A mapping source can use it to compute `AshRpc.Entrypoint.exposed_metadata_fields`.

  ## Parameters

    * `config` - a map or struct with an optional `:show_metadata` key: `nil`
      (or absent) exposes every metadata field the action declares, `false` or
      `[]` exposes none, and a list is returned as given (it isn't checked
      against the action's metadata). Any other value raises
      `CaseClauseError`.
    * `ash_action` - the `%Ash.Info.Manifest.Action{}` (any map whose
      `:metadata` entries carry `:name`)

  ## Returns

  A list of metadata field names (atoms) that should be exposed.

  ## Examples

      # No metadata override - expose all metadata fields
      iex> AshRpc.Introspection.get_exposed_metadata_fields(%{}, %{metadata: [%{name: :total_count}]})
      [:total_count]

      # Empty list - expose no metadata fields
      iex> AshRpc.Introspection.get_exposed_metadata_fields(%{show_metadata: []}, %{metadata: [%{name: :total_count}]})
      []

      # false - expose no metadata fields
      iex> AshRpc.Introspection.get_exposed_metadata_fields(%{show_metadata: false}, %{metadata: [%{name: :total_count}]})
      []

      # Specific fields - expose only listed fields
      iex> AshRpc.Introspection.get_exposed_metadata_fields(%{show_metadata: [:total_count]}, %{metadata: [%{name: :total_count}, %{name: :page_size}]})
      [:total_count]
  """
  def get_exposed_metadata_fields(config, ash_action) do
    show_metadata = Map.get(config, :show_metadata, nil)

    case show_metadata do
      nil -> Enum.map(Map.get(ash_action, :metadata, []), & &1.name)
      false -> []
      [] -> []
      field_list when is_list(field_list) -> field_list
    end
  end

  @doc group: "Pagination and metadata"
  @doc """
  Checks if metadata is enabled for an action based on exposed fields.

  ## Parameters

    * `exposed_fields` - the list of exposed metadata field names, such as
      `get_exposed_metadata_fields/2` returns

  ## Returns

  Boolean indicating if metadata is enabled (has at least one exposed field).
  """
  def metadata_enabled?(exposed_fields) do
    not Enum.empty?(exposed_fields)
  end

  @doc false
  # Returns true if the module is an Ash resource (loading it first).
  @spec ash_resource?(atom()) :: boolean()
  def ash_resource?(module) when is_atom(module) and not is_nil(module) do
    Code.ensure_loaded?(module) == true and Ash.Resource.Info.resource?(module)
  end

  def ash_resource?(_), do: false

  @doc false
  # Checks if a module is an embedded Ash resource (`data_layer: :embedded`):
  # `true` for a resource defined with `data_layer: :embedded`, `false` for
  # non-embedded resources and for modules that are not resources.
  def embedded_resource?(module) when is_atom(module) do
    Ash.Resource.Info.resource?(module) and Ash.Resource.Info.embedded?(module)
  end

  def embedded_resource?(_), do: false

  @doc false
  # Checks if constraints specify an instance_of that is an Ash resource.
  # `[instance_of: MyApp.Todo]` is `true` when `MyApp.Todo` is a resource;
  # other modules, no `instance_of` and non-list constraints are `false`.
  def resource_instance_of?(constraints) when is_list(constraints) do
    case Keyword.get(constraints, :instance_of) do
      nil -> false
      module -> is_atom(module) && Ash.Resource.Info.resource?(module)
    end
  end

  def resource_instance_of?(_), do: false

  @typedoc "A step on a path through a type tree: a field, member or argument name, or `[]` for array items."
  @type type_path_segment :: atom() | []

  @doc group: "Type-tree walks"
  @doc """
  True for a struct type the manifest has no field types for: `kind: :struct`
  with `fields: nil` and an `instance_of` that is `nil` or not an Ash
  resource. Such a value can't be selected, named or filtered.

  An explicit empty field list (`fields: []`) is typed only when `instance_of`
  is an Ash type (an empty TypedStruct) or an Ash resource. Without
  `instance_of`, or with any other module (a plain `defstruct`), it is untyped:
  a struct the action returns would reach the client with all its own fields.

  A `:struct` whose `instance_of` is an Ash type (a TypedStruct or a NewType)
  and has `fields: nil` counts too: `Ash.Type.Struct` doesn't take fields from
  `instance_of`, so the manifest has none. Using that module as the type is
  what carries its fields.

  Decoration-time only: it may load the `instance_of` module to ask whether
  it is an Ash type.

  ## Examples

      iex> AshRpc.Introspection.untyped_struct?(%Ash.Info.Manifest.Type{kind: :struct})
      true

      iex> AshRpc.Introspection.untyped_struct?(%Ash.Info.Manifest.Type{kind: :map})
      false

      iex> AshRpc.Introspection.untyped_struct?(%Ash.Info.Manifest.Type{kind: :struct, fields: [], instance_of: Date})
      true

      iex> AshRpc.Introspection.untyped_struct?(%Ash.Info.Manifest.Type{kind: :struct, fields: [%{name: :day, type: %Ash.Info.Manifest.Type{kind: :integer}}], instance_of: Date})
      false
  """
  @spec untyped_struct?(Ash.Info.Manifest.Type.t() | nil) :: boolean()
  def untyped_struct?(%Ash.Info.Manifest.Type{kind: :struct, fields: nil, instance_of: inst}),
    do: not ash_resource?(inst)

  def untyped_struct?(%Ash.Info.Manifest.Type{kind: :struct, fields: [], instance_of: inst})
      when is_atom(inst),
      do: not ash_resource?(inst) and not ash_type_module?(inst)

  def untyped_struct?(_), do: false

  # `Ash.Type.ash_type?/1` doesn't load the module and raises and rescues for
  # a plain struct, so check the export after loading it.
  defp ash_type_module?(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :ash_type?, 0) and
      module.ash_type?()
  end

  @typedoc """
  Lookups a type-tree walk reads: any map with `:resource_lookup` and
  `:type_lookup` from a decorated manifest (an `%AshRpc.Runtime{}` qualifies).
  """
  @type type_lookups :: %{
          required(:resource_lookup) => map(),
          required(:type_lookup) => map(),
          optional(atom()) => term()
        }

  @typedoc "What `find_type/4` returns: the first matching node or cycle and its path, or `nil`."
  @type find_type_result ::
          {:match | :cycle, [type_path_segment()], Ash.Info.Manifest.Type.t()} | nil

  @doc group: "Type-tree walks"
  @doc """
  Walks a manifest type tree and returns the first node for which `match`
  returns true, as `{:match, path, node}`, or `nil` when there is none. `path`
  lists the segments from `type` to the node (`[]` for array items), and
  `node` is the node as the manifest has it.

  `match` is tested on every node before its children, the root included, so
  the walk never descends into a matching node: a matcher for resources finds
  a resource and not what its fields contain.

  The walk follows array items (path segment `[]`), the `fields` of maps,
  structs and keywords, tuple `element_types`, union `members`, named types
  (`:type_ref`, resolved with `named_type_definition/2`), and resource and
  embedded-resource nodes. For a resource it walks the public fields the
  manifest carries (attributes, calculations and aggregates, each field's type
  and then its calculation arguments) in name order, then its relationships in
  name order. A relationship is followed only when its destination is exposed
  (`AshRpc.Manifest.Custom.exposed?/1`), because relationships to unexposed
  resources can't be selected; it is walked as a `kind: :resource` node, which
  `match` sees too. Resource nodes reached by type are walked whatever their
  exposure.

  A `:type_ref` is tested itself, then its definition at the same path (no
  segment is added), so `match` sees a named type both as the ref and as its
  definition. A calculation argument adds two segments, `[field, argument]`.
  A resource node whose module isn't in the resource lookup (and that carries
  no `resource` of its own) is a leaf.

  A declared custom type is a `:type_ref` to a `kind: :map` definition, walked
  like any named type. Other custom types are `kind: :unknown` leaves. A
  `:type_ref` to a NewType over a custom type is tested as its definition with
  the ref's constraints (those given where it is used), not the NewType's
  defaults.

  Each named type and resource is walked once, so recursive types terminate.
  `cycles:` decides what a recursive named type gives:

    * `:skip` (the default): a `:type_ref` already walked is skipped, and the
      walk goes on.
    * `:report`: a `:type_ref` to a named type that is being walked on the
      current branch (its own definition, directly or through other named
      types) ends the walk with `{:cycle, path, ref}`. A named type used on
      two separate branches is not a cycle. Resources are skipped once
      walked, as with `:skip`, so recursion through a resource (named type
      A, a resource whose fields reach A) depends on what the walk meets
      first: entered at A, it is reported at the ref that closes it; entered
      at the resource, it closes at the walked resource and is not, and A,
      walked by then, is skipped wherever it is met later. A matcher that
      matches resources stops at them and never meets such recursion.

  An unknown option, or another `cycles:` value, raises `ArgumentError`.

  `lookups` must come from a decorated manifest (`t:type_lookups/0`), so that
  relationship exposure is known and declared custom types are `:type_ref`s.
  The walk itself loads nothing (but see `named_type_definition/2` for a ref
  the type lookup lacks). The cost is in `match`: the decorator's matcher
  (`find_untyped_struct/2`) loads modules and belongs at decoration time and
  in extensions' compile-time checks. A pure matcher is safe per request:
  `filter_value_kind/2` runs one for every filter.
  """
  @spec find_type(
          Ash.Info.Manifest.Type.t() | nil,
          type_lookups(),
          (Ash.Info.Manifest.Type.t() -> boolean()),
          keyword()
        ) :: find_type_result()
  def find_type(type, %{resource_lookup: _, type_lookup: _} = lookups, match, opts \\ [])
      when is_function(match, 1) do
    ctx = %{lookups: lookups, match: match, cycles: cycles_option(opts)}

    case walk_type(type, ctx, MapSet.new(), []) do
      {:found, reason, path, found} -> {reason, path, found}
      {:ok, _visited} -> nil
    end
  end

  @doc group: "Type-tree walks"
  @doc """
  Runs `find_type/4` over `{root, type, tag}` roots in order and returns
  `{:match | :cycle, [root | path], node, tag}` for the first root that hits,
  or `nil`. `root` labels the place (such as `"returns"` or
  `"argument :session"`); `tag` is carried through for the caller. Each root
  is walked on its own.
  """
  @spec find_type_root(
          [{term(), Ash.Info.Manifest.Type.t() | nil, tag}],
          type_lookups(),
          (Ash.Info.Manifest.Type.t() -> boolean()),
          keyword()
        ) :: {:match | :cycle, list(), Ash.Info.Manifest.Type.t(), tag} | nil
        when tag: term()
  def find_type_root(roots, lookups, match, opts \\ []) do
    Enum.find_value(roots, fn {root, type, tag} ->
      case find_type(type, lookups, match, opts) do
        nil -> nil
        {reason, path, found} -> {reason, [root | path], found, tag}
      end
    end)
  end

  @doc group: "Type-tree walks"
  @doc """
  Returns `{path, type}` for the first untyped struct (`untyped_struct?/1`) or
  undeclared map-like custom type in a manifest type tree, or `nil` when there
  is none. `type` is the offending node as the manifest has it (for a
  `:type_ref` to a NewType over a custom type, its definition with the ref's
  constraints), so its `instance_of` (or `module`) names the struct or custom
  type.

  This is `find_type/4` with that test as the matcher (and `cycles: :skip`),
  so it walks what `find_type/4` walks. A `kind: :unknown` node is reported
  when its module is map-like at that use (`map_like_custom_type?/2` with the
  node's constraints: `storage_type :map`, or `composite?/1` true); other
  custom types are opaque, like `:term`. A `:type_ref` to a NewType over a
  custom type is checked with the ref's constraints.

  `lookups` must come from a decorated manifest (`t:type_lookups/0`). The walk
  reads those lookups, and loads custom type modules to call their
  `storage_type/1` and `composite?/1` callbacks. It is meant for decoration
  time: the decorator, and extensions' compile-time checks. For other type
  rules, use `find_type/4` with your own matcher.
  """
  @spec find_untyped_struct(Ash.Info.Manifest.Type.t() | nil, type_lookups()) ::
          {[type_path_segment()], Ash.Info.Manifest.Type.t()} | nil
  def find_untyped_struct(type, %{resource_lookup: _, type_lookup: _} = lookups) do
    case find_type(type, lookups, &untyped_node?/1) do
      {:match, path, found} -> {path, found}
      nil -> nil
    end
  end

  @doc group: "Type-tree walks"
  @doc """
  Runs `find_untyped_struct/2` over `{root, type, tag}` roots in order and
  returns `{[root | path], type, tag}` for the first that reaches an untyped
  struct or undeclared map-like custom type, or `nil`. `root` labels the place
  (such as `"returns"` or `"argument :session"`); `tag` is carried through for
  the caller, such as the verb for `AshRpc.Manifest.UntypedStructError`.
  """
  @spec find_untyped_root([{term(), Ash.Info.Manifest.Type.t() | nil, tag}], type_lookups()) ::
          {list(), Ash.Info.Manifest.Type.t(), tag} | nil
        when tag: term()
  def find_untyped_root(roots, lookups) do
    case find_type_root(roots, lookups, &untyped_node?/1) do
      {:match, path, found, tag} -> {path, found, tag}
      nil -> nil
    end
  end

  @doc group: "Type-tree walks"
  @doc """
  True when `module` is an Ash type module that is map-like at `constraints`
  (`nil` counts as `[]`): its `storage_type/1` is `:map`, or its `composite?/1`
  is true. Storage is checked first, and neither callback is rescued. Any
  other value, `nil` included, is `false`. It doesn't check that `module` is a
  custom type: built-in map types (`Ash.Type.Map`) are map-like too. Apply it,
  as `find_untyped_struct/2` does, only to `kind: :unknown` nodes.

  This is the test `find_untyped_struct/2` applies to a `kind: :unknown` node,
  for extensions whose compile-time checks reject the same custom types. It
  loads the module, so it is meant for decoration time.
  """
  @spec map_like_custom_type?(module() | nil, keyword() | nil) :: boolean()
  def map_like_custom_type?(module, constraints) when is_atom(module) and not is_nil(module) do
    constraints = constraints || []

    type_module_available?(module) and ash_type_module?(module) and
      (Ash.Type.storage_type(module, constraints) == :map or
         module.composite?(constraints) == true)
  end

  def map_like_custom_type?(_module, _constraints), do: false

  @structured_kinds [:map, :struct, :keyword, :tuple, :union]
  @ordering_operators [:<, :>, :<=, :>=]

  @typedoc "What a filter can compare a field's values with (`filter_value_kind/2`)."
  @type filter_value_kind :: :record | :structured | :scalar

  @doc group: "Filters"
  @doc """
  What a filter on a field of manifest type `type` can compare values with, as
  `AshRpc.FilterInput` enforces it:

    * `:record`: the value is, or contains, a resource or embedded resource
      (through arrays, named types and typed containers), or is a union whose
      every member is one. A record value sent over the wire is a new record,
      with its own generated keys and defaults, so it never equals a stored
      one; the field takes `isNil` only.
    * `:structured`: a map, struct, keyword, tuple or union that is not a
      declared custom type (`AshRpc.Manifest.Custom.custom_type?/1`), or an
      array of one. It takes equality (`eq`, `notEq`, `in`, `has`) and
      `isNil`, but no ordering operator. A union member whose type is a
      record can't be compared.
    * `:scalar`: anything else, which takes every operator the manifest lists
      for the field.

  Named types resolve with `named_type_definition/2` (a ref the type lookup
  lacks, from its module). Pure otherwise; `AshRpc.FilterInput` runs it per
  request.
  """
  @spec filter_value_kind(Ash.Info.Manifest.Type.t(), type_lookups()) :: filter_value_kind()
  def filter_value_kind(%Ash.Info.Manifest.Type{} = type, lookups) do
    resolved = resolve_named_type(type, lookups)

    cond do
      resolved.kind == :array and resolved.item_type != nil ->
        filter_value_kind(resolved.item_type, lookups)

      resolved.kind == :union ->
        members = resolved.members || []

        if members != [] and Enum.all?(members, &(filter_value_kind(&1.type, lookups) == :record)),
          do: :record,
          else: :structured

      find_type(type, lookups, &Ash.Info.Manifest.Type.resource_kind?/1) != nil ->
        :record

      resolved.kind in @structured_kinds and not AshRpc.Manifest.Custom.custom_type?(resolved) ->
        :structured

      true ->
        :scalar
    end
  end

  @doc group: "Filters"
  @doc """
  Whether a filter on a field of manifest type `type` takes the operator or
  function `name`, by `filter_value_kind/2`: a record takes `:is_nil` only, a
  structured value no ordering operator. `name` is the manifest's name
  (`:==`, `:<`, `:has`, `:is_nil`) or a filter key (`:eq`, `:less_than`). The
  field's own manifest operator list is not consulted.
  """
  @spec filter_operator_allowed?(Ash.Info.Manifest.Type.t(), atom(), type_lookups()) ::
          boolean()
  def filter_operator_allowed?(%Ash.Info.Manifest.Type{} = type, name, lookups) do
    name = filter_operator_name(name)

    case filter_value_kind(type, lookups) do
      :record -> name == :is_nil
      :structured -> name not in @ordering_operators
      :scalar -> true
    end
  end

  @doc group: "Filters"
  @doc """
  The type the value of filter operator or function `operator` takes on
  `field`, from the field's manifest `filter_operators` and
  `filter_functions` (their `rhs`), as `AshRpc.FilterInput` formats and casts
  it:

    * a `%Ash.Info.Manifest.Type{}`: the field's own type (`rhs` `:same` or
      `:any`), or an array of it for a list operator (`in`, `{:array, :same}`).
      When Ash's signature takes the field as an array (`has`, `intersects`),
      `:same` is one element of it: `has` takes an element, `intersects` a
      list of them;
    * `{:concrete, module}`: an operator with a type of its own (`is_nil`
      takes `Ash.Type.Boolean`, `contains` `Ash.Type.String`);
    * `nil`: the field has no such operator or function, or its value has no
      manifest type (an array of a concrete type).

  `operator` is a filter key (`:eq`, `:equals`, `:in`) or the manifest's name
  for it (`:==`, `:is_nil`). Reads only `field`.
  """
  @spec filter_operator_value_type(Ash.Info.Manifest.Field.t(), atom()) ::
          Ash.Info.Manifest.Type.t() | {:concrete, module()} | nil
  def filter_operator_value_type(%Ash.Info.Manifest.Field{} = field, operator) do
    name = filter_operator_name(operator)

    rhs =
      Enum.find_value(
        List.wrap(field.filter_operators) ++ List.wrap(field.filter_functions),
        fn applicable -> if applicable.name == name, do: applicable.rhs end
      )

    case rhs do
      {:concrete, _module} = concrete -> concrete
      rhs -> rhs_type(rhs, same_type(field.type, name))
    end
  end

  # The manifest's name for a filter operator (`:eq` and `:equals` are `:==`);
  # a function's name, or a name Ash doesn't know, is returned as is.
  defp filter_operator_name(operator) do
    case Ash.Filter.get_operator(operator) do
      nil -> operator
      module -> module.operator()
    end
  end

  # The manifest's `rhs` is the value side only. `:same` is the field's type,
  # or one element of it when Ash's signature takes the field as an array:
  # `has` is `[{:array, :same}, :same]`, `intersects`
  # `[{:array, :any}, {:array, :same}]`.
  defp same_type(
         %Ash.Info.Manifest.Type{kind: :array, item_type: %Ash.Info.Manifest.Type{} = item} = type,
         name
       ),
       do: if(array_field_side?(name), do: item, else: type)

  defp same_type(type, _name), do: type

  # Builtins only: a data-layer function's signature needs the resource's data
  # layer, which the runtime doesn't read.
  defp array_field_side?(name) do
    signatures =
      case Ash.Filter.get_operator(name) || Ash.Filter.get_function(name, nil, false) do
        nil -> []
        module -> operator_signatures(module)
      end

    Enum.any?(signatures, &match?([{:array, _} | _], &1))
  end

  defp operator_signatures(module) do
    Code.ensure_loaded!(module)

    signatures =
      if function_exported?(module, :types, 0), do: module.types(), else: module.args()

    # Some operators give one signature rather than a list of them.
    if Enum.all?(signatures, &is_list/1), do: signatures, else: [signatures]
  end

  defp rhs_type(rhs, same) when rhs in [:same, :any], do: same
  defp rhs_type({:array, inner}, same), do: array_of(rhs_type(inner, same))
  defp rhs_type(_rhs, _same), do: nil

  defp array_of(nil), do: nil

  defp array_of(%Ash.Info.Manifest.Type{} = item),
    do: %Ash.Info.Manifest.Type{kind: :array, item_type: item, constraints: []}

  @doc group: "Named types"
  @doc """
  Resolves a top-level `:type_ref` to its definition
  (`named_type_definition/2`). Any other type is returned unchanged, and so is
  a ref whose definition is itself a `:type_ref`. Refs nested in the result
  (array items, fields, members) are not resolved.
  """
  @spec resolve_named_type(Ash.Info.Manifest.Type.t(), type_lookups()) ::
          Ash.Info.Manifest.Type.t()
  def resolve_named_type(%Ash.Info.Manifest.Type{kind: :type_ref, module: module} = type, lookups) do
    case named_type_definition(lookups.type_lookup, module) do
      %Ash.Info.Manifest.Type{kind: :type_ref} -> type
      %Ash.Info.Manifest.Type{} = definition -> resolve_named_type(definition, lookups)
    end
  end

  def resolve_named_type(type, _lookups), do: type

  defp cycles_option(opts) do
    case Keyword.validate!(opts, cycles: :skip)[:cycles] do
      cycles when cycles in [:skip, :report] ->
        cycles

      other ->
        raise ArgumentError, "expected cycles: to be :skip or :report, got: #{inspect(other)}"
    end
  end

  defp untyped_node?(type), do: untyped_struct?(type) or undeclared_custom_type?(type)

  defp undeclared_custom_type?(%Ash.Info.Manifest.Type{kind: :unknown} = type),
    do: map_like_custom_type?(type.module, type.constraints)

  defp undeclared_custom_type?(_type), do: false

  # `visited` (named types and resources walked so far) is threaded through
  # the whole walk; `stack` (the named types on the current branch) is not.
  defp walk_type(%Ash.Info.Manifest.Type{} = type, ctx, visited, stack) do
    if ctx.match.(type),
      do: {:found, :match, [], type},
      else: walk_children(type, ctx, visited, stack)
  end

  defp walk_type(_nil_or_other, _ctx, visited, _stack), do: {:ok, visited}

  defp walk_children(%Ash.Info.Manifest.Type{kind: :array, item_type: item}, ctx, visited, stack),
    do: walk_segments([{[], item}], ctx, visited, stack)

  defp walk_children(
         %Ash.Info.Manifest.Type{kind: :type_ref, module: module} = ref,
         ctx,
         visited,
         stack
       ) do
    case named_type_definition(ctx.lookups.type_lookup, module) do
      # A NewType over a custom type: map-likeness uses the constraints given
      # where it is used, as Ash calls the callbacks.
      %Ash.Info.Manifest.Type{kind: :unknown} = definition ->
        walk_type(%{definition | constraints: ref.constraints}, ctx, visited, stack)

      definition ->
        cond do
          ctx.cycles == :report and module in stack ->
            {:found, :cycle, [], ref}

          MapSet.member?(visited, {:type, module}) ->
            {:ok, visited}

          true ->
            walk_type(definition, ctx, MapSet.put(visited, {:type, module}), [module | stack])
        end
    end
  end

  defp walk_children(%Ash.Info.Manifest.Type{kind: kind} = type, ctx, visited, stack)
       when kind in [:resource, :embedded_resource] do
    module = Ash.Info.Manifest.Type.effective_resource(type)
    resource = Map.get(ctx.lookups.resource_lookup, module) || type.resource
    walk_resource(module, resource, ctx, visited, stack)
  end

  defp walk_children(%Ash.Info.Manifest.Type{} = type, ctx, visited, stack) do
    (List.wrap(type.fields) ++ List.wrap(type.element_types) ++ List.wrap(type.members))
    |> Enum.map(fn %{name: name, type: child} -> {name, child} end)
    |> walk_segments(ctx, visited, stack)
  end

  defp walk_resource(_module, nil, _ctx, visited, _stack), do: {:ok, visited}

  defp walk_resource(module, %Ash.Info.Manifest.Resource{} = resource, ctx, visited, stack) do
    if MapSet.member?(visited, {:resource, module}) do
      {:ok, visited}
    else
      visited = MapSet.put(visited, {:resource, module})

      field_steps =
        resource.fields
        |> Enum.sort_by(fn {name, _field} -> name end)
        |> Enum.flat_map(fn {name, field} -> field_steps(name, field) end)

      relationship_steps =
        resource.relationships
        |> Enum.sort_by(fn {name, _rel} -> name end)
        |> Enum.filter(fn {_name, rel} -> exposed_destination?(rel, ctx.lookups) end)
        |> Enum.map(fn {name, rel} ->
          {name,
           %Ash.Info.Manifest.Type{
             kind: :resource,
             module: rel.destination,
             resource_module: rel.destination
           }}
        end)

      walk_segments(field_steps ++ relationship_steps, ctx, visited, stack)
    end
  end

  defp field_steps(name, field) do
    arguments =
      field
      |> Map.get(:arguments)
      |> List.wrap()
      |> Enum.map(fn %{name: arg_name, type: arg_type} -> {[name, arg_name], arg_type} end)

    [{name, field.type} | arguments]
  end

  defp exposed_destination?(%{destination: destination}, lookups) do
    lookups.resource_lookup
    |> Map.get(destination)
    |> AshRpc.Manifest.Custom.exposed?()
  end

  # As the manifest generator loads type modules: an Elixir module that is
  # still compiling is waited for, since `function_exported?/3` is false for
  # a module that isn't loaded.
  defp type_module_available?(module) do
    case Atom.to_string(module) do
      "Elixir." <> _ -> match?({:module, _}, Code.ensure_compiled(module))
      _ -> Code.ensure_loaded?(module)
    end
  end

  # Each step is `{segment, type}`; a segment that is a list of names is
  # spliced into the path (a calculation argument's `[field, argument]`).
  defp walk_segments(steps, ctx, visited, stack) do
    Enum.reduce_while(steps, {:ok, visited}, fn {segment, child}, {:ok, visited} ->
      case walk_type(child, ctx, visited, stack) do
        {:found, reason, path, found} ->
          {:halt, {:found, reason, path_prefix(segment) ++ path, found}}

        {:ok, visited} ->
          {:cont, {:ok, visited}}
      end
    end)
  end

  defp path_prefix([]), do: [[]]
  defp path_prefix(names) when is_list(names), do: names
  defp path_prefix(name), do: [name]

  @doc group: "Actions"
  @doc """
  Looks up an action in the runtime's action lookup, by
  `{resource, action_name}`, and raises `RuntimeError` on a miss. `runtime` is
  any map with `:action_lookup` (an `%AshRpc.Runtime{}`).

  Use at runtime sites that have already validated action existence upstream,
  so a miss indicates an internal consistency error rather than user input.
  Runtime code reads action shape from here, not from `Ash.Resource.Info`.

  ## Action shape

  It returns the manifest's `%Ash.Info.Manifest.Action{}`, not an Ash action:

    * `inputs`: arguments and accepted attributes in one list, each with a
      resolved `%Ash.Info.Manifest.Type{}` (constraints are folded into the
      type; there is no separate `:constraints` field).
    * `returns`: a `%Ash.Info.Manifest.Type{}`, or `nil`.
    * `pagination`: an `%Ash.Info.Manifest.Pagination{}`, or `nil`. It uses
      `:countable?` (a boolean), not Ash's `:countable`.
    * `metadata`: a list of `%Ash.Info.Manifest.Metadata{}`, each with a
      resolved `:type`.

  Raw-Ash fields (`arguments`, `accept`, `constraints`, `allow_nil_input`,
  `require_attributes`) are not present.
  """
  def get_action!(%{action_lookup: lookup}, resource, action_name) do
    case Map.get(lookup, {resource, action_name}) do
      %Ash.Info.Manifest.Action{} = action -> action
      nil -> raise "action #{inspect(action_name)} not found on #{inspect(resource)} in manifest"
    end
  end

  @doc false
  # Return classification (see `compute_return_classification/2`). Decoration
  # stores the result on every entrypoint action
  # (`custom.ash_rpc.return_classification`); for an undecorated action it is
  # computed with `type_lookup`.
  def return_classification(%Ash.Info.Manifest.Action{} = action, type_lookup) do
    AshRpc.Manifest.Custom.action_return_classification(action) ||
      compute_return_classification(action, type_lookup)
  end

  @doc group: "Named types"
  @doc """
  True when `type` declares no shape, so its values are untyped data: an
  unconstrained `:map` (no `fields`, or an empty list), `Ash.Type.Term`, an
  array of either, or a named type defined as an unconstrained map. Untyped
  data is sent exactly as the action produced it. Other `:term`-kind types
  (`Ash.Type.Vector`, a NewType over `:term`, …) are typed: the manifest gives
  their module, not their subtype.

  `type_lookup` is the bare type lookup (`runtime.type_lookup`), not a
  runtime: given a runtime, named types resolve through
  `named_type_definition/2`'s undecorated fallback.
  """
  @spec untyped_data_type?(Ash.Info.Manifest.Type.t() | nil, Ash.Info.Manifest.type_lookup()) ::
          boolean()
  def untyped_data_type?(%Ash.Info.Manifest.Type{kind: :array, item_type: item}, type_lookup),
    do: untyped_data_type?(item, type_lookup)

  def untyped_data_type?(%Ash.Info.Manifest.Type{kind: :type_ref, module: module}, type_lookup),
    do: untyped_data_type?(named_type_definition(type_lookup, module), type_lookup)

  def untyped_data_type?(%Ash.Info.Manifest.Type{kind: :map} = type, _type_lookup),
    do: Ash.Info.Manifest.Type.get_fields(type) == []

  def untyped_data_type?(%Ash.Info.Manifest.Type{kind: :term, module: Ash.Type.Term}, _),
    do: true

  def untyped_data_type?(_type, _type_lookup), do: false

  @doc group: "Named types"
  @doc """
  Resolves a named type's full definition: from the type lookup first, then
  directly from the module. The fallback serves callers that format values
  of types from outside the manifest; types reached through an entrypoint
  are always in the type lookup.

  It never returns `nil`: a module that isn't an Ash type resolves to
  `kind: :unknown`. A definition from the fallback is undecorated (no
  `custom.ash_rpc`, so no client names and never a declared custom type), and
  named types nested in it stay `:type_ref`s.

  `type_lookup` is the bare type lookup (`runtime.type_lookup`), not a
  runtime: a runtime finds nothing in it, so every module takes the
  undecorated fallback.
  """
  @spec named_type_definition(Ash.Info.Manifest.type_lookup(), module()) ::
          Ash.Info.Manifest.Type.t()
  def named_type_definition(type_lookup, module) do
    Ash.Info.Manifest.get_type(type_lookup, module) ||
      Ash.Info.Manifest.Generator.TypeResolver.resolve_definition(module)
  end

  @doc group: "Named types"
  @doc """
  Forward client-name overrides (`%{field => client_name}`) for a type
  module, or `nil` when it has none. `runtime` is an `%AshRpc.Runtime{}` (any
  map with `:type_lookup` and `:mapping_source`).

  A named type in the type lookup answers with its decorated overrides. For a
  module the lookup lacks, or a decorated type without overrides, the mapping
  source's `c:AshRpc.MappingSource.type_field_names/1` is called: the one
  runtime call into the mapping source. A declared custom type is named by its
  field specs only, so the mapping source isn't consulted for it. A `nil`
  module, or no mapping source, gives `nil`.
  """
  def type_field_name_overrides(%{type_lookup: type_lookup, mapping_source: source}, module)
      when is_atom(module) and not is_nil(module) do
    case Ash.Info.Manifest.get_type(type_lookup, module) do
      %Ash.Info.Manifest.Type{} = type ->
        case AshRpc.Manifest.Custom.type_field_name_overrides_pair(type) do
          {fwd, _rev} ->
            fwd

          nil ->
            unless AshRpc.Manifest.Custom.custom_type?(type),
              do: source_type_field_names(source, module)
        end

      nil ->
        source_type_field_names(source, module)
    end
  end

  def type_field_name_overrides(_runtime, _module), do: nil

  defp source_type_field_names(nil, _module), do: nil

  defp source_type_field_names(source, module) do
    case source.type_field_names(module) do
      nil -> nil
      map -> Map.new(map)
    end
  end

  @doc false
  # True when `module` has client field-name overrides (see
  # `type_field_name_overrides/2`).
  @spec has_field_name_overrides?(AshRpc.Runtime.t(), module() | nil) :: boolean()
  def has_field_name_overrides?(_runtime, nil), do: false

  def has_field_name_overrides?(runtime, module),
    do: not is_nil(type_field_name_overrides(runtime, module))

  @doc false
  # Classifies a manifest type for type-directed traversal (result extraction,
  # value formatting, field selection). A `:type_ref` is resolved leniently via
  # `named_type_definition/2`, so named types the manifest doesn't carry still
  # classify.
  #
  #   * `{:array, item_type}`
  #   * `{:resource, module}` — resources, embedded resources, and structs/maps
  #     whose effective module is an Ash resource
  #   * `{:union, type}`
  #   * `{:typed_struct, type}` — struct/map/tuple/keyword with field-name overrides
  #   * `{:fields, type}` — struct/map/tuple/keyword without overrides
  #   * `{:other, type}` — everything else, and `{:other, nil}` for `nil`. A ref
  #     the type lookup lacks still classifies, by the definition
  #     `named_type_definition/2` resolves from its module.
  @spec classify_type(Ash.Info.Manifest.Type.t() | nil, AshRpc.Runtime.t()) ::
          {:array | :union | :typed_struct | :fields | :other, Ash.Info.Manifest.Type.t() | nil}
          | {:resource, module()}
  def classify_type(%Ash.Info.Manifest.Type{kind: :type_ref, module: module}, runtime) do
    runtime.type_lookup
    |> named_type_definition(module)
    |> classify_type(runtime)
  end

  def classify_type(%Ash.Info.Manifest.Type{kind: :array, item_type: item_type}, _runtime),
    do: {:array, item_type}

  def classify_type(%Ash.Info.Manifest.Type{kind: kind} = type, _runtime)
      when kind in [:resource, :embedded_resource],
      do: {:resource, Ash.Info.Manifest.Type.effective_resource(type)}

  def classify_type(%Ash.Info.Manifest.Type{kind: :union} = type, _runtime), do: {:union, type}

  def classify_type(%Ash.Info.Manifest.Type{kind: kind} = type, runtime)
      when kind in [:struct, :map, :tuple, :keyword] do
    module = Ash.Info.Manifest.Type.effective_module(type)

    cond do
      kind in [:struct, :map] and ash_resource?(module) -> {:resource, module}
      has_field_name_overrides?(runtime, module) -> {:typed_struct, type}
      true -> {:fields, type}
    end
  end

  def classify_type(type, _runtime), do: {:other, type}

  @doc false
  # Client name of an action input: the action's argument name override first,
  # then the field's client name for an input named like a field, then the
  # formatter. `resource` is the `%Ash.Info.Manifest.Resource{}`, or `nil`,
  # which uses the formatter alone. `formatter` is a
  # `t:AshRpc.MappingSource.formatter/0`. Returns a string. Decoration builds
  # an action's expected input keys with it.
  def format_input_name(
        %Ash.Info.Manifest.Resource{} = resource,
        action_name,
        input_name,
        formatter
      ) do
    cond do
      override = AshRpc.Manifest.Custom.argument_name_override(resource, action_name, input_name) ->
        override

      Map.has_key?(resource.fields, input_name) ->
        AshRpc.FieldFormatter.format_field_for_client(input_name, resource, formatter)

      true ->
        AshRpc.FieldFormatter.format_field_name(input_name, formatter)
    end
  end

  def format_input_name(nil, _action_name, input_name, formatter),
    do: AshRpc.FieldFormatter.format_field_name(input_name, formatter)

  @typedoc "Any map with a decorated `:resource_lookup` (an `%AshRpc.Runtime{}` qualifies)."
  @type resource_lookups :: %{required(:resource_lookup) => map(), optional(atom()) => term()}

  @typedoc "Whether a sort can name a field (`sort_field_status/3`)."
  @type sort_field_status ::
          :sortable
          | {:unsortable, :not_sortable | :requires_arguments | :relationship}
          | :unknown

  @doc group: "Sorting"
  @doc """
  Whether a request's `sort` can name `field` of `resource`, by the rule
  `AshRpc.FilterInput` applies (on a top-level sort and on a relationship's
  nested sort). `field` is the internal name; `lookups` needs the decorated
  `:resource_lookup` (an `%AshRpc.Runtime{}` qualifies).

    * `:sortable`: an attribute, aggregate or calculation without required
      arguments that the manifest doesn't mark unsortable.
    * `{:unsortable, reason}`: sent, it fails with `unsortable_field` and
      `details.reason`. `:not_sortable`, the manifest's `sortable?: false`
      (sent with no reason); `:requires_arguments`, a calculation with a
      required argument, which a sort string can't pass; `:relationship`, a
      relationship to an exposed resource.
    * `:unknown`: sent, it fails with `unknown_field`. A relationship to a
      resource the mapping source doesn't expose, or a field the resource
      doesn't have. A resource the mapping source doesn't expose (decorated
      or not) can't be sorted, so all its fields are `:unknown`.

  Ash checks more when the query runs: a field whose type the data layer
  can't sort (an embedded resource on `Ash.DataLayer.Ets`, say) passes here
  and fails as `unsortable_field` with no reason. The manifest doesn't record
  that.

      iex> rt = AshRpc.Runtime.from_manifest(AshRpc.Test.ManifestBuilder.manifest())
      iex> AshRpc.Introspection.sort_field_status(AshRpc.Test.Post, :title, rt)
      :sortable
      iex> AshRpc.Introspection.sort_field_status(AshRpc.Test.Post, :excerpt, rt)
      {:unsortable, :requires_arguments}
  """
  @spec sort_field_status(module(), atom(), resource_lookups()) :: sort_field_status()
  def sort_field_status(resource, field, %{resource_lookup: resource_lookup}) do
    res = Map.get(resource_lookup, resource)

    if AshRpc.Manifest.Custom.exposed?(res),
      do: resource_sort_status(res, field, resource_lookup),
      else: :unknown
  end

  @doc group: "Sorting"
  @doc "Whether `sort_field_status/3` is `:sortable`."
  @spec sortable_field?(module(), atom(), resource_lookups()) :: boolean()
  def sortable_field?(resource, field, lookups),
    do: sort_field_status(resource, field, lookups) == :sortable

  defp resource_sort_status(res, field, resource_lookup) do
    case {Map.get(res.fields, field), Map.get(res.relationships, field)} do
      {%Ash.Info.Manifest.Field{sortable?: false}, _} ->
        {:unsortable, :not_sortable}

      {%Ash.Info.Manifest.Field{kind: :calculation} = calc, _} ->
        if Enum.any?(calc.arguments || [], &required_argument?/1),
          do: {:unsortable, :requires_arguments},
          else: :sortable

      {%Ash.Info.Manifest.Field{}, _} ->
        :sortable

      {nil, %Ash.Info.Manifest.Relationship{destination: dest}} ->
        if AshRpc.Manifest.Custom.exposed?(Map.get(resource_lookup, dest)),
          do: {:unsortable, :relationship},
          else: :unknown

      _ ->
        :unknown
    end
  end

  @doc false
  # A calculation or filter-input argument the caller must send.
  @spec required_argument?(Ash.Info.Manifest.Argument.t()) :: boolean()
  def required_argument?(%Ash.Info.Manifest.Argument{} = arg),
    do: arg.allow_nil? == false and not arg.has_default?
end
