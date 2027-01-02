# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Manifest.Decorator do
  @moduledoc """
  Writes `custom.ash_rpc` onto an `%Ash.Info.Manifest{}` using an
  `AshRpc.MappingSource`:

    * manifest — mapping source, output formatter, vocabulary, wire
      `entrypoints`, `lookups`
    * exposed resources (domain and embedded) — client names (calculation
      arguments included), argument overrides, bulk-authorization strategy.
      Many-cardinality relationships to exposed destinations get `pagination`
      and `read_action`
    * embedded resources the mapping source does not expose — the same
      resource-level payload without the mapping source's overrides
      (formatter-only client names; the source is not asked), marked
      `exposed: false`. Unexposed domain resources stay undecorated, unless an
      entrypoint takes them as a struct input; those get formatter-only names
      and `exposed: false` too
    * custom `use Ash.Type` modules with declared fields — named `kind: :map`
      definitions in `manifest.types`, every use a `:type_ref`, on every
      resource (see `decorate/3`)
    * every type tree, inline types included — forward and reverse client
      names (`decorate_type/4`), except the trees of undecorated resources
    * every entrypoint action — expected input keys, input field types,
      return classification

  Pure: manifest in, manifest out. Raises:

    * `AshRpc.Manifest.NameCollisionError` on client-name collisions.
    * `AshRpc.Manifest.UntypedStructError` when a wire entrypoint can reach a
      struct type with no field types or a map-like custom type without
      declared fields (`AshRpc.Introspection.find_untyped_struct/2`;
      `check_untyped_structs!/4` runs that check for one entrypoint).
    * `ArgumentError` when:
      * a formatter returns something other than a string, or raises, for
        any name it formats (action input names included);
      * a `field_names/1`, `argument_names/2` or `type_field_names/1`
        override, or an entrypoint's `metadata_field_names` entry, doesn't
        map an atom to a string. A `field_names/1` override for a name that
        isn't a field of the resource is ignored;
      * `entrypoint/1` returns something other than an `%AshRpc.Entrypoint{}`
        or `nil`, or a wire entrypoint whose `name` isn't a string;
      * two wire entrypoints share a name;
      * a wire entrypoint other than a generic action is on a resource the
        mapping source doesn't expose;
      * a wire entrypoint's `load_restrictions` is not `:none`,
        `{:allow, tree}` or `{:deny, tree}`, or has an empty nested tree such
        as `[comments: []]` (see `AshRpc.Entrypoint`);
      * a wire entrypoint's `exposed_metadata_fields` isn't a list of the
        action's metadata names;
      * the `custom_type_fields:` option is not a 1-arity function;
      * a custom type declaration is invalid (see `decorate/3`).
  """

  alias Ash.Info.Manifest
  alias AshRpc.{FieldFormatter, Introspection}
  alias AshRpc.Manifest.{CustomTypes, NameCollisionError, UntypedStructError}

  @vocabulary %{
    params: [
      :action,
      :input,
      :identity,
      :fields,
      :get_by,
      :filter,
      :sort,
      :page,
      :tenant,
      :metadata_fields
    ],
    page: [:limit, :offset, :count, :after, :before],
    query_opts: [:page, :filter, :sort, :limit, :offset, :args, :fields]
  }

  # `Ash.Filter` keeps its operator aliases in a private attribute; the
  # filter_input tests assert each one is accepted.
  @filter_operator_aliases [:equals, :not_equals, :gt, :lt, :gte, :lte]

  @doc """
  Decorates `manifest` with `mapping_source`'s client names (see the module
  doc).

  Options:

    * `:output_formatter` — replaces
      `c:AshRpc.MappingSource.output_formatter/0`.
    * `:custom_type_fields` — a 1-arity function of the type's module,
      returning a list of `t:AshRpc.MappingSource.field_spec/0` or `nil`. It
      replaces the mapping source's optional
      `c:AshRpc.MappingSource.custom_type_fields/1`, for extensions whose
      declarations need state. Any other value raises `ArgumentError`.
    * `:extra_types` — `%Ash.Info.Manifest.Type{}` trees used only outside the
      manifest (default `[]`). Custom types in them are declared like the
      manifest's own, so their definitions land in `manifest.types`.
    * `:custom_type_fields_hint` — extra text for the
      `AshRpc.Manifest.UntypedStructError` about an undeclared map-like custom
      type, a `t:AshRpc.Manifest.UntypedStructError.hint/0`. It replaces the
      mapping source's optional
      `c:AshRpc.MappingSource.custom_type_fields_hint/1`, and is passed to
      `check_untyped_structs!/4` as `hint:`.

  Other options are ignored.

  Each custom `use Ash.Type` module (a `kind: :unknown` node) with declared
  fields becomes a named `kind: :map` definition in `manifest.types`, marked
  `custom.ash_rpc.custom_type: true` (`AshRpc.Manifest.Custom.custom_type?/1`),
  and each use becomes a `:type_ref` to it, keeping the use's constraints and
  `allow_nil?`. Fields are per module: the callback (or option) gets only the
  module, so a use's constraints can't change them (fields derived from
  `c:Ash.Type.composite_types/1` must use the module's default constraints).
  The definition carries those defaults (`Ash.Type.init(module, [])`).

  A `manifest.types` entry `kind: :unknown` for a declared module (a NewType
  over a custom type) is replaced in place. Named types inside declared
  fields that the manifest lacks are added. Raises `ArgumentError`, naming
  the module, for:

    * an empty or malformed field list, a field declared twice, or a
      non-string `client_name:`;
    * a resource inside declared fields that isn't in the manifest;
    * a declared module that already has a `manifest.types` entry of
      another kind.
  """
  @spec decorate(Manifest.t(), module(), keyword()) :: Manifest.t()
  def decorate(%Manifest{} = manifest, mapping_source, opts \\ []) when is_atom(mapping_source) do
    output_formatter =
      Keyword.get_lazy(opts, :output_formatter, &mapping_source.output_formatter/0)

    {types, declared} =
      CustomTypes.declare(
        manifest,
        custom_type_fields_fun(mapping_source, opts),
        Keyword.get(opts, :extra_types, [])
      )

    manifest = %Manifest{manifest | types: types}
    exposed = exposed_modules(manifest, mapping_source)

    ctx = %{
      source: mapping_source,
      formatter: output_formatter,
      names?: true,
      declared?: &MapSet.member?(declared, &1),
      exposed: exposed,
      struct_inputs: struct_input_resources(manifest, exposed),
      actions_by_resource: Enum.group_by(manifest.entrypoints, & &1.resource, & &1.action.name),
      inputs_by_action:
        Map.new(manifest.entrypoints, fn e ->
          {{e.resource, e.action.name}, Enum.map(e.action.inputs, & &1.name)}
        end)
    }

    resources = Enum.map(manifest.resources, &decorate_resource(&1, ctx))
    types = Enum.map(manifest.types, &decorate_type(&1, ctx))
    staged = %Manifest{manifest | resources: resources, types: types}

    resource_lookup = AshRpc.Manifest.build_resource_lookup(staged)
    type_lookup = Manifest.type_lookup(staged)

    entrypoints =
      Enum.map(manifest.entrypoints, &decorate_entrypoint(&1, resource_lookup, type_lookup, ctx))

    payload = %{
      mapping_source: mapping_source,
      output_formatter: output_formatter,
      entrypoints:
        wire_entrypoints(
          entrypoints,
          mapping_source,
          output_formatter,
          %{
            resource_lookup: resource_lookup,
            type_lookup: type_lookup
          },
          %{exposed: exposed, hint: custom_type_fields_hint(mapping_source, opts)}
        ),
      vocabulary: vocabulary(output_formatter)
    }

    %Manifest{
      staged
      | entrypoints: entrypoints,
        custom: Map.put(manifest.custom, :ash_rpc, payload)
    }
    |> AshRpc.Manifest.put_lookups()
  end

  # ── exposure ──────────────────────────────────────────────────────

  defp exposed_modules(manifest, source) do
    embedded = for %Manifest.Type{kind: :embedded_resource, module: m} <- manifest.types, do: m

    (Enum.map(manifest.resources, & &1.module) ++ embedded)
    |> Enum.filter(&(is_atom(&1) and source.exposed_resource?(&1)))
    |> MapSet.new()
  end

  # Unexposed, non-embedded resources an entrypoint takes as a struct input
  # (directly, in an array, or nested in a typed container, union or named
  # type). They get formatter-only names so their input keys resolve.
  defp struct_input_resources(manifest, exposed) do
    types = Map.new(manifest.types, &{&1.module, &1})

    domain =
      for %Manifest.Resource{embedded?: false, module: m} <- manifest.resources,
          into: MapSet.new(),
          do: m

    manifest.entrypoints
    |> Enum.flat_map(fn e ->
      Enum.flat_map(e.action.inputs, &input_resources(Map.get(&1, :type), types, []))
    end)
    |> Enum.filter(&(MapSet.member?(domain, &1) and not MapSet.member?(exposed, &1)))
    |> MapSet.new()
  end

  defp input_resources(%Manifest.Type{kind: :resource} = type, _types, _seen),
    do: List.wrap(Manifest.Type.effective_resource(type))

  # `seen` holds the named types on the current branch (recursive types).
  defp input_resources(%Manifest.Type{kind: :type_ref, module: m}, types, seen) do
    if m in seen,
      do: [],
      else: input_resources(Map.get(types, m), types, [m | seen])
  end

  defp input_resources(%Manifest.Type{} = type, types, seen) do
    entries = (type.fields || []) ++ (type.element_types || []) ++ (type.members || [])

    [type.item_type | Enum.map(entries, &Map.get(&1, :type))]
    |> Enum.flat_map(&input_resources(&1, types, seen))
  end

  defp input_resources(_other, _types, _seen), do: []

  # ── resources ─────────────────────────────────────────────────────

  # Exposed resources get the mapping source's overrides. An embedded resource
  # the source does not expose still gets client names, from the formatter
  # alone, so its fields can be selected and its input keys resolved; the
  # source is not asked about it (it may not know the module), and it carries
  # `exposed: false`, which keeps every exposure gate closed. Unexposed domain
  # resources an entrypoint takes as a struct input get the same treatment.
  # Other unexposed domain resources stay undecorated: they are reachable only
  # through relationships, which strict exposure rejects. Their uses of
  # declared custom types still become `:type_ref`s, so every use of one is a
  # reference to its definition; their type trees get no client names.
  defp decorate_resource(%Manifest.Resource{module: module} = resource, ctx) do
    cond do
      MapSet.member?(ctx.exposed, module) ->
        overrides =
          module
          |> ctx.source.field_names()
          |> overrides!(ctx.source, "field_names/1", "resource #{inspect(module)}")

        put_resource_names(resource, overrides, argument_overrides(module, ctx), true, ctx)

      resource.embedded? or MapSet.member?(ctx.struct_inputs, module) ->
        put_resource_names(resource, %{}, %{}, false, ctx)

      true ->
        names_off = %{ctx | names?: false}

        %Manifest.Resource{
          resource
          | fields:
              Map.new(resource.fields, fn {name, field} ->
                {name, decorate_field(field, names_off)}
              end)
        }
    end
  end

  defp put_resource_names(
         %Manifest.Resource{module: module} = resource,
         overrides,
         argument_overrides,
         exposed?,
         ctx
       ) do
    field_names = full_field_names(resource, overrides, ctx.formatter)
    check_collisions!(field_names, "resource #{inspect(module)}")

    payload = %{
      exposed: exposed?,
      field_names: field_names,
      client_field_names: reverse_map(field_names),
      calculation_argument_names: calculation_argument_names(resource, ctx.formatter),
      field_name_overrides: overrides,
      reverse_field_name_overrides: reverse_map(Map.take(overrides, Map.keys(field_names))),
      argument_name_overrides: argument_overrides,
      reverse_argument_name_overrides:
        Map.new(argument_overrides, fn {action, m} ->
          {action, reverse_map(Map.take(m, Map.get(ctx.inputs_by_action, {module, action}, [])))}
        end),
      authorize_bulk_strategy: authorize_bulk_strategy(module)
    }

    %Manifest.Resource{
      resource
      | custom: Map.put(resource.custom, :ash_rpc, payload),
        fields:
          Map.new(resource.fields, fn {name, field} -> {name, decorate_field(field, ctx)} end),
        relationships: decorate_relationships(resource, ctx)
    }
  end

  defp decorate_field(%Manifest.Field{} = field, ctx) do
    %Manifest.Field{
      field
      | type: field.type && decorate_type(field.type, ctx),
        arguments: decorate_entries(field.arguments, ctx)
    }
  end

  defp full_field_names(%Manifest.Resource{module: module} = resource, overrides, formatter) do
    (Map.keys(resource.fields) ++ Map.keys(resource.relationships))
    |> Enum.uniq()
    |> Map.new(fn field ->
      {field,
       Map.get(overrides, field) || client_name!(field, formatter, "resource #{inspect(module)}")}
    end)
  end

  defp calculation_argument_names(%Manifest.Resource{module: module, fields: fields}, formatter) do
    for {name, %Manifest.Field{kind: :calculation, arguments: [_ | _] = args}} <- fields,
        into: %{} do
      where = "calculation #{inspect(name)} on #{inspect(module)}"
      forward = Map.new(args, &{&1.name, client_name!(&1.name, formatter, where)})
      check_collisions!(forward, where)
      {name, reverse_map(forward)}
    end
  end

  defp argument_overrides(module, ctx) do
    ctx.actions_by_resource
    |> Map.get(module, [])
    |> Enum.uniq()
    |> Enum.reduce(%{}, fn action, acc ->
      module
      |> ctx.source.argument_names(action)
      |> overrides!(
        ctx.source,
        "argument_names/2",
        "action #{inspect(action)} on #{inspect(module)}"
      )
      |> case do
        empty when map_size(empty) == 0 -> acc
        mapping -> Map.put(acc, action, mapping)
      end
    end)
  end

  # The data-layer capability is fixed at compile time; precomputing it
  # replaces a per-request Ash.DataLayer.data_layer_can?/2 call.
  defp authorize_bulk_strategy(module) do
    if Ash.DataLayer.data_layer_can?(module, :expr_error), do: :error, else: :filter
  end

  # Derived from the read action Ash loads the relationship with, falling back
  # to the destination's primary read. Decoration is the only moment that reads
  # Ash.Resource.Info; the runtime never does.
  defp decorate_relationships(%Manifest.Resource{module: module, relationships: rels}, ctx) do
    Map.new(rels, fn
      {name, %Manifest.Relationship{cardinality: :many, destination: dest} = rel} ->
        if MapSet.member?(ctx.exposed, dest) do
          caps = relationship_query_capabilities(module, rel)
          {name, %Manifest.Relationship{rel | custom: Map.put(rel.custom, :ash_rpc, caps)}}
        else
          {name, rel}
        end

      other ->
        other
    end)
  end

  defp relationship_query_capabilities(source_module, %Manifest.Relationship{
         name: name,
         destination: dest
       }) do
    ash_rel = Ash.Resource.Info.relationship(source_module, name)

    read_action_name =
      (ash_rel && configured_read_action(ash_rel)) ||
        case Ash.Resource.Info.primary_action(dest, :read) do
          nil -> nil
          action -> action.name
        end

    action = read_action_name && Ash.Resource.Info.action(dest, read_action_name)
    pagination = if never_paged?(ash_rel), do: :none, else: action_pagination(action)

    %{pagination: pagination, read_action: read_action_name}
  end

  defp action_pagination(%{pagination: %{offset?: true, keyset?: true}}), do: :mixed
  defp action_pagination(%{pagination: %{offset?: true}}), do: :offset
  defp action_pagination(%{pagination: %{keyset?: true}}), do: :keyset
  defp action_pagination(_action), do: :none

  # Ash ignores a page on these, whatever their read action allows, and returns
  # the whole list. It sets `no_attributes?` on every `through` path.
  defp never_paged?(%{no_attributes?: true}), do: true
  defp never_paged?(%{manual: manual}) when not is_nil(manual), do: true
  defp never_paged?(_ash_rel), do: false

  # As Ash: a `through` relationship without a read action of its own reads with
  # the one of the relationship its path ends in.
  defp configured_read_action(%{read_action: nil} = ash_rel),
    do: last_relationship(ash_rel).read_action

  defp configured_read_action(%{read_action: read_action}), do: read_action

  defp last_relationship(%{through: path, source: source}) when is_list(path),
    do: source |> Ash.Resource.Info.relationship(path) |> last_relationship()

  defp last_relationship(ash_rel), do: ash_rel

  # ── types ─────────────────────────────────────────────────────────

  defp decorate_type(
         %Manifest.Type{kind: :embedded_resource, resource: %Manifest.Resource{} = r} = type,
         ctx
       ) do
    %Manifest.Type{type | resource: decorate_resource(r, ctx)}
  end

  defp decorate_type(%Manifest.Type{} = type, ctx), do: decorate_type_tree(type, ctx)

  @doc """
  Decorates one `%Ash.Info.Manifest.Type{}` tree with client names, bottom-up:
  nested field, element, member and item types first, then the type itself.
  Types with named fields get `field_names`/`client_field_names`, plus the
  `field_name_overrides` pair when the mapping source has overrides. Unions
  get `client_member_names`. Resource and named-reference nodes are left
  alone; their names live on the resource or the named type.

  A custom type with declared fields becomes a `:type_ref` to its
  definition. The caller must have put that definition in the manifest
  (`decorate/3`'s `:extra_types`).

  Options: `:custom_type_fields`, as for `decorate/3` (else
  `c:AshRpc.MappingSource.custom_type_fields/1`). Unlike `decorate/3`, the
  function's answers aren't cached: it runs at every custom type node.

  Decoration applies the same decoration to every type in the manifest.
  Extensions call this for types that never pass through the manifest, so
  `AshRpc.ClientNames` can resolve their input keys.
  """
  @spec decorate_type(Manifest.Type.t(), AshRpc.MappingSource.formatter(), module(), keyword()) ::
          Manifest.Type.t()
  def decorate_type(%Manifest.Type{} = type, formatter, source, opts \\ []) do
    fields_fun = custom_type_fields_fun(source, opts)

    ctx = %{
      formatter: formatter,
      source: source,
      names?: true,
      declared?: &(fields_fun.(&1) != nil)
    }

    decorate_type_tree(type, ctx)
  end

  defp decorate_type_tree(%Manifest.Type{kind: :unknown, module: m} = type, ctx)
       when is_atom(m) and not is_nil(m) do
    if ctx.declared?.(m) do
      %Manifest.Type{
        kind: :type_ref,
        name: CustomTypes.type_name(m),
        module: m,
        constraints: type.constraints,
        allow_nil?: type.allow_nil?
      }
    else
      type |> decorate_children(ctx) |> put_type_names(ctx)
    end
  end

  defp decorate_type_tree(%Manifest.Type{kind: kind} = type, _ctx)
       when kind in [:type_ref, :resource, :embedded_resource],
       do: type

  defp decorate_type_tree(%Manifest.Type{} = type, ctx),
    do: type |> decorate_children(ctx) |> put_type_names(ctx)

  defp custom_type_fields_fun(source, opts) do
    case Keyword.fetch(opts, :custom_type_fields) do
      {:ok, fun} when is_function(fun, 1) ->
        fun

      {:ok, other} ->
        raise ArgumentError,
              "custom_type_fields: must be a 1-arity function, got: #{inspect(other)}"

      :error ->
        if Code.ensure_loaded?(source) and function_exported?(source, :custom_type_fields, 1),
          do: &source.custom_type_fields/1,
          else: fn _module -> nil end
    end
  end

  defp decorate_children(%Manifest.Type{} = type, ctx) do
    %Manifest.Type{
      type
      | item_type: type.item_type && decorate_type_tree(type.item_type, ctx),
        fields: decorate_entries(type.fields, ctx),
        element_types: decorate_entries(type.element_types, ctx),
        members: decorate_entries(type.members, ctx)
    }
  end

  defp decorate_entries(entries, ctx) when is_list(entries) do
    Enum.map(entries, fn
      %{type: %Manifest.Type{} = t} = entry ->
        %{entry | type: decorate_type_tree(t, ctx)}

      entry ->
        entry
    end)
  end

  defp decorate_entries(other, _ctx), do: other

  # Everything under `custom.ash_rpc` is recomputed except the custom-type
  # marker. Undecorated resources' trees (`names?: false`) are left unnamed.
  defp put_type_names(%Manifest.Type{} = type, %{names?: false}), do: type

  defp put_type_names(%Manifest.Type{} = type, ctx) do
    existing = type.custom[:ash_rpc] || %{}
    overrides = overrides_for(type, existing, ctx.source)
    where = "type #{inspect(type.name)} (#{inspect(type.module)})"

    payload =
      existing
      |> Map.take([:custom_type])
      |> put_overrides(overrides)
      |> put_field_names(Manifest.Type.get_fields(type), overrides || %{}, ctx.formatter, where)
      |> put_member_names(type, ctx.formatter, where)

    if payload == %{},
      do: type,
      else: %Manifest.Type{type | custom: Map.put(type.custom, :ash_rpc, payload)}
  end

  # A declared custom type is named only by its specs' client names, which
  # live on the definition, so re-decorating keeps them; `type_field_names/1`
  # isn't read.
  defp overrides_for(_type, %{custom_type: true} = existing, _source),
    do: existing[:field_name_overrides]

  defp overrides_for(type, _existing, source), do: type_overrides(type, source)

  defp type_overrides(type, source) do
    module = Manifest.Type.effective_module(type)

    case not is_nil(module) and Code.ensure_loaded?(module) and source.type_field_names(module) do
      mapping when is_map(mapping) ->
        overrides!(mapping, source, "type_field_names/1", "type #{inspect(module)}")

      _ ->
        nil
    end
  end

  defp put_overrides(payload, nil), do: payload

  defp put_overrides(payload, overrides) do
    Map.merge(payload, %{
      field_name_overrides: overrides,
      reverse_field_name_overrides: reverse_map(overrides)
    })
  end

  defp put_field_names(payload, [], _overrides, _formatter, _where), do: payload

  defp put_field_names(payload, fields, overrides, formatter, where) do
    forward =
      Map.new(fields, fn %{name: name} ->
        {name, Map.get(overrides, name) || client_name!(name, formatter, where)}
      end)

    check_collisions!(forward, where)
    Map.merge(payload, %{field_names: forward, client_field_names: reverse_map(forward)})
  end

  defp put_member_names(
         payload,
         %Manifest.Type{kind: :union, members: [_ | _] = members},
         formatter,
         where
       ) do
    forward = Map.new(members, &{&1.name, client_name!(&1.name, formatter, where)})
    check_collisions!(forward, where)
    Map.put(payload, :client_member_names, reverse_map(forward))
  end

  defp put_member_names(payload, _type, _formatter, _where), do: payload

  # ── entrypoints / actions ────────────────────────────────────────

  defp decorate_entrypoint(%Manifest.Entrypoint{} = e, resource_lookup, type_lookup, ctx) do
    %Manifest.Entrypoint{
      e
      | action: decorate_action(e.action, e.resource, resource_lookup, type_lookup, ctx)
    }
  end

  defp decorate_action(%Manifest.Action{} = action, resource, resource_lookup, type_lookup, ctx) do
    action = decorate_action_types(action, ctx)
    resource_struct = Map.get(resource_lookup, resource)

    where = "action #{inspect(action.name)} on #{inspect(resource)}"

    expected =
      Map.new(action.inputs, fn input ->
        name =
          checked_client_name!(input.name, ctx.formatter, where, fn ->
            Introspection.format_input_name(
              resource_struct,
              action.name,
              input.name,
              ctx.formatter
            )
          end)

        {name, input.name}
      end)

    if map_size(expected) != length(action.inputs) do
      raise NameCollisionError,
        message: collision_message(action, resource_struct, ctx.formatter, where)
    end

    payload = %{
      expected_input_keys: expected,
      input_field_types:
        Map.new(action.inputs, fn
          %{type: %Manifest.Type{} = t} = input -> {input.name, t}
          input -> {input.name, nil}
        end),
      return_classification: Introspection.compute_return_classification(action, type_lookup)
    }

    %Manifest.Action{action | custom: Map.put(action.custom, :ash_rpc, payload)}
  end

  defp decorate_action(action, _resource, _rl, _tl, _ctx), do: action

  defp decorate_action_types(%Manifest.Action{} = action, ctx) do
    %Manifest.Action{
      action
      | inputs: decorate_entries(action.inputs, ctx),
        returns: action.returns && decorate_type(action.returns, ctx),
        metadata: decorate_entries(action.metadata, ctx)
    }
  end

  defp collision_message(action, resource_struct, formatter, where) do
    action.inputs
    |> Enum.group_by(
      &Introspection.format_input_name(resource_struct, action.name, &1.name, formatter),
      & &1.name
    )
    |> Enum.filter(fn {_client, names} -> length(names) > 1 end)
    |> Enum.map_join("; ", fn {client, names} ->
      "#{Enum.map_join(names, " and ", &inspect/1)} both map to #{inspect(client)}"
    end)
    |> then(&"Client name collision in #{where}: #{&1}")
  end

  defp vocabulary(formatter) do
    filter_ops =
      ([:and, :or, :not, :input] ++
         Enum.map(Ash.Filter.builtin_operators(), & &1.name()) ++
         @filter_operator_aliases ++
         Enum.map(Ash.Filter.builtin_functions(), & &1.name()))
      |> Enum.uniq()

    @vocabulary
    |> Map.put(:filter_ops, filter_ops)
    |> Map.new(fn {scope, names} ->
      where = "vocabulary #{inspect(scope)}"
      forward = Map.new(names, &{&1, client_name!(&1, formatter, where)})
      check_collisions!(forward, where)
      {scope, reverse_map(forward)}
    end)
  end

  defp custom_type_fields_hint(source, opts) do
    Keyword.get_lazy(opts, :custom_type_fields_hint, fn ->
      if Code.ensure_loaded?(source) and function_exported?(source, :custom_type_fields_hint, 1),
        do: &source.custom_type_fields_hint/1
    end)
  end

  defp wire_entrypoints(entrypoints, source, formatter, lookups, %{exposed: exposed, hint: hint}) do
    Enum.reduce(entrypoints, %{}, fn entrypoint, acc ->
      case source.entrypoint(entrypoint) do
        nil ->
          acc

        %AshRpc.Entrypoint{name: name} = e ->
          check_wire_name!(name, entrypoint, source)

          if Map.has_key?(acc, name) do
            raise ArgumentError,
                  "duplicate wire entrypoint name #{inspect(name)} from #{inspect(source)}"
          end

          check_exposed!(e, entrypoint, source, exposed)
          check_load_restrictions!(e)
          check_exposed_metadata_fields!(e, entrypoint)
          check_untyped_structs!(entrypoint, e, lookups, hint: hint)

          Map.put(
            acc,
            name,
            put_client_metadata_names(e, entrypoint, source, formatter, lookups)
          )

        other ->
          raise ArgumentError,
                "#{inspect(source)}.entrypoint/1 returned #{inspect(other)} for " <>
                  "#{action_label(entrypoint)}; expected an %AshRpc.Entrypoint{} or nil"
      end
    end)
  end

  defp action_label(%Manifest.Entrypoint{resource: resource, action: action}),
    do: "action #{inspect(action.name)} on #{inspect(resource)}"

  defp check_wire_name!(name, _entrypoint, _source) when is_binary(name), do: :ok

  defp check_wire_name!(name, entrypoint, source) do
    raise ArgumentError,
          "#{inspect(source)}.entrypoint/1 returned a wire entrypoint name that isn't a string " <>
            "for #{action_label(entrypoint)}: #{inspect(name)}"
  end

  # Records of an unexposed resource carry no client names, so every field
  # of such an entrypoint would be `unknown_field`. A generic action's
  # resource may be a mere container: what it returns is typed by its
  # return, whose resources strict exposure governs separately.
  defp check_exposed!(_wire, %Manifest.Entrypoint{action: %{type: :action}}, _source, _exposed),
    do: :ok

  defp check_exposed!(%AshRpc.Entrypoint{name: name}, entrypoint, source, exposed) do
    unless MapSet.member?(exposed, entrypoint.resource) do
      raise ArgumentError,
            "wire entrypoint #{inspect(name)} from #{inspect(source)} is on " <>
              "#{inspect(entrypoint.resource)}, which its exposed_resource?/1 doesn't expose; " <>
              "expose the resource, or return nil from entrypoint/1"
    end
  end

  defp check_exposed_metadata_fields!(%AshRpc.Entrypoint{} = e, entrypoint) do
    fields = e.exposed_metadata_fields

    unless is_list(fields) do
      raise ArgumentError,
            "exposed_metadata_fields of wire entrypoint #{inspect(e.name)} must be a list " <>
              "of the action's metadata field names, got: #{inspect(fields)}"
    end

    available = Enum.map(entrypoint.action.metadata || [], & &1.name)

    case Enum.reject(fields, &(&1 in available)) do
      [] ->
        :ok

      unknown ->
        raise ArgumentError,
              "exposed_metadata_fields of wire entrypoint #{inspect(e.name)} names " <>
                "#{inspect(unknown)}, which #{action_label(entrypoint)} doesn't have; " <>
                "its metadata fields are #{inspect(available)}"
    end
  end

  # `AshRpc.LoadRestrictions.normalize/1` reads anything else as `:none` (or
  # drops the entry), so a typo would lift every restriction.
  defp check_load_restrictions!(%AshRpc.Entrypoint{load_restrictions: restrictions} = e) do
    unless valid_load_restrictions?(restrictions) do
      raise ArgumentError,
            "invalid load_restrictions on wire entrypoint #{inspect(e.name)}: " <>
              "#{inspect(restrictions)}; expected :none, {:allow, tree} or {:deny, tree}, " <>
              "where a tree is an atom, or a list of atoms and {atom, list} pairs"
    end

    check_no_empty_nested_tree!(restrictions, e.name)
  end

  defp valid_load_restrictions?(:none), do: true
  defp valid_load_restrictions?({tag, tree}) when tag in [:allow, :deny], do: load_tree?(tree)
  defp valid_load_restrictions?(_other), do: false

  defp load_tree?(field) when is_atom(field), do: not is_nil(field)
  defp load_tree?(entries) when is_list(entries), do: load_entries?(entries)
  defp load_tree?(_other), do: false

  # Walked by hand: an improper list (`[:a | :b]`) is malformed, not a crash.
  defp load_entries?([]), do: true
  defp load_entries?([entry | rest]), do: load_entry?(entry) and load_entries?(rest)
  defp load_entries?(_improper_tail), do: false

  defp load_entry?(field) when is_atom(field), do: not is_nil(field)

  defp load_entry?({field, nested}) when is_atom(field) and is_list(nested),
    do: load_entry?(field) and load_tree?(nested)

  defp load_entry?(_other), do: false

  # `{field, []}` is well-formed but changes meaning quietly: under `:deny` it
  # denies nothing, under `:allow` it forbids `field` (see
  # `AshRpc.LoadRestrictions.normalize/1`).
  defp check_no_empty_nested_tree!({_tag, tree} = restrictions, name) do
    case empty_nested_path(tree, []) do
      nil ->
        :ok

      path ->
        field = List.last(path)

        raise ArgumentError,
              "empty nested tree for #{Enum.join(path, ".")} in load_restrictions on wire " <>
                "entrypoint #{inspect(name)}: #{inspect(restrictions)}; " <>
                "write #{inspect(field)} instead of #{field}: [] to restrict the field itself"
    end
  end

  defp check_no_empty_nested_tree!(:none, _name), do: :ok

  defp empty_nested_path(entries, parents) when is_list(entries) do
    Enum.find_value(entries, fn
      {field, []} -> Enum.reverse([field | parents])
      {field, nested} -> empty_nested_path(nested, [field | parents])
      _field -> nil
    end)
  end

  defp empty_nested_path(_field, _parents), do: nil

  @doc """
  Raises `AshRpc.Manifest.UntypedStructError` on the first untyped struct
  (`AshRpc.Introspection.untyped_struct?/1`) or undeclared map-like custom
  type the entrypoint can reach (`AshRpc.Introspection.find_untyped_struct/2`),
  and returns `:ok` when there is none.

  `decorate/3` runs it for every wire entrypoint. An extension runs it for
  entrypoints it serves itself (ones its mapping source returns `nil` for),
  passing the `%AshRpc.Entrypoint{}` it built for one. The roots, in order:
  each input (`argument :name`, or `attribute :name` for an accepted attribute
  of a non-generic action), `returns`, the entrypoint resource's records
  (non-generic actions) and each metadata field in `exposed_metadata_fields`.
  The error names `wire.name`.

  `lookups` holds `:resource_lookup` and `:type_lookup` from a decorated
  manifest (`AshRpc.Manifest.resource_lookup/1`,
  `AshRpc.Manifest.type_lookup/1`). Pass the `%Ash.Info.Manifest.Entrypoint{}`
  from the decorated manifest's `entrypoints` too: in an undecorated one,
  declared custom types haven't become `:type_ref`s yet and are reported as
  undeclared.

  Options: `hint:`, extra text for an undeclared map-like custom type, a
  `t:AshRpc.Manifest.UntypedStructError.hint/0`. `decorate/3` passes its
  `custom_type_fields_hint:` option, else the mapping source's
  `c:AshRpc.MappingSource.custom_type_fields_hint/1` when it has one.
  """
  @spec check_untyped_structs!(
          Manifest.Entrypoint.t(),
          AshRpc.Entrypoint.t(),
          %{resource_lookup: map(), type_lookup: map()},
          hint: UntypedStructError.hint()
        ) :: :ok
  def check_untyped_structs!(
        %Manifest.Entrypoint{resource: resource, action: action},
        %AshRpc.Entrypoint{} = wire,
        %{resource_lookup: _, type_lookup: _} = lookups,
        opts \\ []
      ) do
    action
    |> untyped_roots(resource, wire, lookups)
    |> Introspection.find_untyped_root(lookups)
    |> case do
      nil ->
        :ok

      {path, found, verb} ->
        raise UntypedStructError,
          type: found,
          path: path,
          verb: verb,
          hint: Keyword.get(opts, :hint),
          entrypoint: %{name: wire.name, resource: resource, action: action.name}
    end
  end

  # `{root, type, verb}` per place the wire reaches: each input, the return,
  # the entrypoint resource's records (CRUD actions have no `returns`) and the
  # metadata fields the wire entrypoint exposes.
  defp untyped_roots(%Manifest.Action{} = action, resource, wire, lookups) do
    inputs =
      for input <- action.inputs do
        kind =
          if action.type != :action and
               Introspection.accepted_attribute?(resource, input.name, lookups.resource_lookup),
             do: "attribute",
             else: "argument"

        {"#{kind} #{inspect(input.name)}", input.type, "accepts"}
      end

    records =
      if action.type == :action,
        do: [],
        else: [
          {"#{inspect(resource)} records",
           %Manifest.Type{kind: :resource, module: resource, resource_module: resource},
           "returns"}
        ]

    exposed_metadata = wire.exposed_metadata_fields || []

    metadata =
      for %{name: name} = m <- action.metadata || [],
          name in exposed_metadata,
          do: {"metadata #{inspect(name)}", m.type, "returns"}

    inputs ++ [{"returns", action.returns, "returns"}] ++ records ++ metadata
  end

  defp put_client_metadata_names(%AshRpc.Entrypoint{} = e, entrypoint, source, formatter, lookups) do
    where = "metadata of entrypoint #{inspect(e.name)}"

    overrides =
      overrides!(
        e.metadata_field_names,
        source,
        "entrypoint/1 (metadata_field_names)",
        "wire entrypoint #{inspect(e.name)}"
      )

    forward =
      Map.new(e.exposed_metadata_fields, fn field ->
        {field, Map.get(overrides, field) || client_name!(field, formatter, where)}
      end)

    check_collisions!(forward, where)

    if entrypoint.action.type == :read,
      do: check_record_collisions!(forward, entrypoint.resource, lookups, where)

    %AshRpc.Entrypoint{e | client_metadata_field_names: reverse_map(forward)}
  end

  # Read metadata is merged into each record, so its client names must not
  # be those of the resource's public fields (overrides included).
  defp check_record_collisions!(forward, resource, lookups, where) do
    client_fields =
      lookups.resource_lookup |> Map.get(resource) |> AshRpc.Manifest.Custom.client_field_names()

    forward
    |> Enum.filter(fn {_field, client} -> Map.has_key?(client_fields, client) end)
    |> Enum.sort()
    |> case do
      [] ->
        :ok

      clashes ->
        details =
          Enum.map_join(clashes, "; ", fn {field, client} ->
            "metadata #{inspect(field)} and field #{inspect(Map.fetch!(client_fields, client))} " <>
              "of #{inspect(resource)} both map to #{inspect(client)}"
          end)

        raise NameCollisionError, message: "Client name collision in #{where}: #{details}"
    end
  end

  # ── helpers ───────────────────────────────────────────────────────

  # A mapping source's client-name overrides: atom names to strings. Anything
  # else could never be matched against a request.
  defp overrides!(mapping, source, callback, where) do
    overrides =
      cond do
        is_map(mapping) ->
          mapping

        is_list(mapping) and Enum.all?(mapping, &match?({_, _}, &1)) ->
          Map.new(mapping)

        true ->
          raise ArgumentError,
                "#{inspect(source)}.#{callback} returned #{inspect(mapping)} for #{where}; " <>
                  "overrides are a map or keyword list of atom names to strings"
      end

    Enum.each(overrides, fn
      {field, name} when is_atom(field) and is_binary(name) ->
        :ok

      {field, name} ->
        raise ArgumentError,
              "#{inspect(source)}.#{callback} returned the override " <>
                "#{inspect(field)} => #{inspect(name)} for #{where}; " <>
                "overrides map atom names to strings"
    end)

    overrides
  end

  defp client_name!(field, formatter, where) do
    checked_client_name!(field, formatter, where, fn ->
      FieldFormatter.format_field_name(field, formatter)
    end)
  end

  # Runs `format` (which applies `formatter` to `field`) and checks its result.
  defp checked_client_name!(field, formatter, where, format) do
    case format.() do
      name when is_binary(name) ->
        name

      other ->
        raise ArgumentError,
              "formatter #{inspect(formatter)} returned #{inspect(other)} for field #{inspect(field)} " <>
                "on #{where}; formatters must return a string"
    end
  rescue
    e in ArgumentError ->
      reraise e, __STACKTRACE__

    e ->
      reraise ArgumentError,
              [
                message:
                  "formatter #{inspect(formatter)} raised while formatting field #{inspect(field)} on #{where}: " <>
                    Exception.message(e)
              ],
              __STACKTRACE__
  end

  defp check_collisions!(field_names, where) do
    field_names
    |> Enum.group_by(fn {_field, client} -> client end, fn {field, _} -> field end)
    |> Enum.filter(fn {_client, fields} -> length(fields) > 1 end)
    |> case do
      [] ->
        :ok

      clashes ->
        details =
          Enum.map_join(clashes, "; ", fn {client, fields} ->
            "#{fields |> Enum.sort() |> Enum.map_join(" and ", &inspect/1)} both map to #{inspect(client)}"
          end)

        raise NameCollisionError, message: "Client name collision in #{where}: #{details}"
    end
  end

  defp reverse_map(map), do: Map.new(map, fn {k, v} -> {v, k} end)
end
