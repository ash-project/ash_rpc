# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.FieldProcessing.FieldSelector do
  @moduledoc false

  # Field selection with type-driven recursive dispatch. The public entry
  # point is `AshRpc.RequestedFieldsProcessor.process/5`, which delegates
  # here. This module mirrors `AshRpc.ValueFormatter` and
  # `AshRpc.ResultProcessor`: all three dispatch on the same manifest type
  # classification.
  #
  # Dispatch is driven by the manifest: the private `select_fields/4`
  # classifies an `%Ash.Info.Manifest.Type{}` with
  # `AshRpc.Introspection.classify_type/2` (which resolves `:type_ref`s) and
  # branches on the category. Handlers receive a `ctx` map carrying the
  # `AshRpc.Runtime` and the entrypoint flags (`select_typed_map_fields/5`
  # takes it fourth, before the error type).
  #
  # Categories (detection → handler):
  #
  #   * Ash / embedded resource: `:resource`, `:embedded_resource`, or a
  #     struct/map whose module is a resource → `select_resource_fields/4`.
  #   * Typed struct: a struct/map/keyword whose module has field-name
  #     overrides → `select_typed_struct_fields/4`.
  #   * Typed map: a struct/map/keyword with fields and no overrides →
  #     `select_typed_map_fields/5` (error type `"map"` for a map,
  #     `"field_constrained_type"` otherwise).
  #   * Tuple: `:tuple`, with or without overrides → `select_tuple_fields/4`.
  #   * Union: `:union` → `select_union_fields/5`.
  #   * Array: `:array` → recurse with `item_type`.
  #   * Primitive: anything else, and field-less structs/maps/keywords → no
  #     fields may be requested.

  alias Ash.Info.Manifest.Type
  alias AshRpc.{ClientNames, FilterInput, Introspection, LoadRestrictions, ValueFormatter}
  alias AshRpc.FieldProcessing.Atomizer
  alias AshRpc.FieldProcessing.FieldSelector.Validation
  alias AshRpc.Manifest.Custom

  # Attributes to select, the Ash load statement, and the extraction template
  # for `AshRpc.ResultProcessor.process/4`.
  @type select_result :: AshRpc.RequestedFieldsProcessor.select_result()

  @default_ctx_flags %{
    enable_filter?: true,
    enable_sort?: true,
    load_restrictions: :none
  }

  # ---------------------------------------------------------------------------
  # Public API
  # ---------------------------------------------------------------------------

  @doc false
  # See `AshRpc.RequestedFieldsProcessor.process/5` for the parameters,
  # options and return value. Errors are thrown as pipeline reasons and
  # caught here: a tuple, or a list of `{:invalid_calculation_arg_value, ...}`
  # for rejected calculation argument values. `opts` sets the `ctx` flags
  # (`:enable_filter?`, `:enable_sort?`, `:load_restrictions`); unknown keys
  # are ignored. The template is reordered by `format_extraction_template/1`
  # so that plain names come before `{name, nested}` pairs.
  @spec process(AshRpc.Runtime.t(), module(), atom(), list(), keyword()) ::
          {:ok, select_result()} | {:error, term()}
  def process(runtime, resource, action_name, requested_fields, opts \\ []) do
    ctx =
      @default_ctx_flags
      |> Map.merge(Map.new(Keyword.take(opts, Map.keys(@default_ctx_flags))))
      |> Map.put(:runtime, runtime)
      # Whether a load added at this point reaches Ash: only below a
      # resource. The pipeline loads a generic action's return only when it
      # is a resource, so above one, a selected calculation would be missing.
      |> Map.put(:loads_carried?, false)

    action = Map.get(ctx.runtime.action_lookup, {resource, action_name})

    if is_nil(action) do
      throw({:action_not_found, action_name})
    end

    {select, load, template} =
      resource |> action_return_type(action) |> select_fields(requested_fields, [], ctx)

    formatted_template = format_extraction_template(template)

    {:ok, {select, load, formatted_template}}
  catch
    error_tuple -> {:error, error_tuple}
  end

  # The type a field selection for `action` is applied to.
  defp action_return_type(resource, action) do
    resource_type = resource_type(resource)

    case action do
      %{type: :read, get?: get?} when get? in [false, nil] ->
        %Type{kind: :array, item_type: resource_type, constraints: []}

      %{type: :action, returns: nil} ->
        %Type{kind: :any, module: nil, constraints: []}

      %{type: :action, returns: %Type{} = type} ->
        type

      _ ->
        resource_type
    end
  end

  defp resource_type(resource),
    do: %Type{
      kind: :resource,
      name: "Resource",
      module: resource,
      resource_module: resource,
      constraints: []
    }

  # ---------------------------------------------------------------------------
  # Core Type-Driven Dispatch
  # ---------------------------------------------------------------------------

  # Main recursive dispatch for field selection, mirroring `ValueFormatter.format/5`.
  # Each type category has its own handler that may recurse back into this function.
  @spec select_fields(Type.t() | nil, list(), list(), map()) :: select_result()
  defp select_fields(%Type{} = type_info, requested_fields, path, ctx) do
    case Introspection.classify_type(type_info, ctx.runtime) do
      {:array, item_type} ->
        select_fields(item_type, requested_fields, path, ctx)

      {:resource, resource} ->
        select_resource_fields(resource, requested_fields, path, ctx)

      {:union, type} ->
        select_union_fields(type, requested_fields, path, "union_attribute", ctx)

      {_, %Type{kind: :tuple} = type} ->
        select_tuple_fields(type, requested_fields, path, ctx)

      {:typed_struct, type} ->
        select_typed_struct_fields(type, requested_fields, path, ctx)

      {:fields, %Type{kind: kind} = type} ->
        if Type.has_fields?(type) do
          error_type = if kind == :map, do: "map", else: "field_constrained_type"
          select_typed_map_fields(type, requested_fields, path, ctx, error_type)
        else
          select_primitive(type, requested_fields, path)
        end

      {:other, type} ->
        select_primitive(type, requested_fields, path)
    end
  end

  # Catch-all for a missing type
  defp select_fields(_type, requested_fields, path, _ctx),
    do: select_primitive(nil, requested_fields, path)

  # Primitives have no sub-fields: any requested selection is an error.
  defp select_primitive(_type_info, [], _path), do: {[], [], []}

  defp select_primitive(type_info, requested_fields, path),
    do: throw({:invalid_field_selection, :primitive_type, type_info, requested_fields, path})

  # A complex type's selection is a list. Below the top level it is the
  # nested selection of the field that ends `path`, and anything else there
  # (a map, JSON null, a string, a number) is unsupported_field_combination,
  # as it is for a resource field. `kind` names the field's kind in the error.
  defp require_list_selection!(requested_fields, _kind, _path) when is_list(requested_fields),
    do: :ok

  defp require_list_selection!(requested_fields, _kind, []),
    do: throw({:invalid_fields_type, requested_fields})

  defp require_list_selection!(requested_fields, kind, path) do
    {parent, [field]} = Enum.split(path, -1)
    throw({:unsupported_field_combination, kind, field, requested_fields, parent})
  end

  # ---------------------------------------------------------------------------
  # Resource Field Selection
  # ---------------------------------------------------------------------------

  # Selects fields from an Ash resource.
  #
  # Handles attributes, calculations, relationships, and aggregates.
  defp select_resource_fields(resource, requested_fields, path, ctx) do
    require_list_selection!(requested_fields, :embedded_resource, path)
    ctx = %{ctx | loads_carried?: true}

    Validation.check_for_duplicates(
      requested_fields,
      path,
      &resolve_resource_field_name(resource, &1, ctx)
    )

    Enum.reduce(requested_fields, {[], [], []}, fn field, acc ->
      # Only names on `resource` are translated here; nested values are
      # translated when selection recurses into each field's destination type.
      field
      |> Atomizer.atomize_field(resource, ctx.runtime)
      |> parse_field_request(ctx)
      |> process_resource_request(resource, path, acc, ctx)
    end)
  end

  defp process_resource_request({:simple, field_name}, resource, path, acc, ctx),
    do: process_simple_resource_field(resource, field_name, path, acc, ctx)

  defp process_resource_request({:nested, field_name, nested}, resource, path, acc, ctx),
    do: process_nested_resource_field(resource, field_name, nested, path, acc, ctx)

  defp process_resource_request(
         {:with_query_opts, field_name, opts, fields},
         resource,
         path,
         acc,
         ctx
       ),
       do:
         process_relationship_with_query_opts(resource, field_name, opts, fields, path, acc, ctx)

  defp process_resource_request(
         {:with_args, calc_name, args, fields, unknown_keys},
         resource,
         path,
         acc,
         ctx
       ),
       do:
         process_args_or_relationship_envelope(
           resource,
           calc_name,
           {args, unknown_keys},
           fields,
           path,
           acc,
           ctx
         )

  defp process_resource_request({:multi_nested, entries}, resource, path, acc, ctx) do
    Enum.reduce(entries, acc, fn {field_name, nested}, inner_acc ->
      field_name
      |> parse_nested(nested, ctx)
      |> process_resource_request(resource, path, inner_acc, ctx)
    end)
  end

  defp process_simple_resource_field(
         resource,
         field_name,
         path,
         {select, load, template},
         ctx
       ) do
    internal_name = resolve_resource_field_name(resource, field_name, ctx)

    {field_type, category} =
      get_resource_field_info(resource, internal_name, path, ctx)

    if category == :calculation_with_args do
      throw({:calculation_requires_args, internal_name, path})
    end

    if requires_nested_selection?(field_type, ctx) do
      throw({:requires_field_selection, category, internal_name, path})
    end

    case category do
      :attribute ->
        {select ++ [internal_name], load, template ++ [internal_name]}

      :relationship ->
        throw({:requires_field_selection, :relationship, internal_name, path})

      cat when cat in [:calculation, :aggregate] ->
        check_load_allowed!(path, internal_name, ctx)
        {select, load ++ [internal_name], template ++ [internal_name]}
    end
  end

  defp process_nested_resource_field(
         resource,
         field_name,
         nested_fields,
         path,
         {select, load, template},
         ctx
       ) do
    internal_name = resolve_resource_field_name(resource, field_name, ctx)

    {field_type, category} =
      get_resource_field_info(resource, internal_name, path, ctx)

    if category == :calculation_with_args do
      throw({:invalid_calculation_args, internal_name, path})
    end

    # Aggregates that don't return complex types don't support nested field selection
    if category == :aggregate &&
         !requires_nested_selection?(field_type, ctx) do
      throw({:invalid_field_selection, internal_name, :aggregate, path})
    end

    if category == :calculation && is_map(nested_fields) do
      throw({:invalid_calculation_args, internal_name, path})
    end

    if category == :calculation &&
         !requires_nested_selection?(field_type, ctx) do
      throw({:field_does_not_support_nesting, internal_name, path})
    end

    if category == :attribute &&
         !requires_nested_selection?(field_type, ctx) do
      throw({:field_does_not_support_nesting, internal_name, path})
    end

    # For union types (attributes or aggregates), nested_fields can be a map (member selection)
    is_union_type = match?(%Ash.Info.Manifest.Type{kind: :union}, field_type)

    if category == :union_attribute || is_union_type do
      if is_list(nested_fields) && nested_fields == [] do
        throw({:requires_field_selection, :union, internal_name, path})
      end
    else
      Validation.validate_non_empty(nested_fields, internal_name, path, category)
    end

    # Before recursing: an unexposed destination has no client names, so its
    # nested fields would otherwise fail first.
    if category == :relationship do
      dest_resource = extract_relationship_destination(field_type, resource, internal_name)

      unless Custom.exposed?(Map.get(ctx.runtime.resource_lookup, dest_resource)) do
        throw({:unknown_field, internal_name, resource, path})
      end
    end

    new_path = path ++ [internal_name]

    {nested_select, nested_load, nested_template} =
      select_fields(field_type, nested_fields, new_path, ctx)

    case category do
      cat
      when cat in [
             :attribute,
             :embedded_resource,
             :tuple,
             :field_constrained_type,
             :union_attribute
           ] ->
        new_load =
          if nested_load != [] do
            check_load_allowed!(path, internal_name, ctx)
            load ++ [{internal_name, nested_load}]
          else
            load
          end

        {select ++ [internal_name], new_load, template ++ [{internal_name, nested_template}]}

      :relationship ->
        check_load_allowed!(path, internal_name, ctx)
        load_spec = {internal_name, nested_select ++ nested_load}
        {select, load ++ [load_spec], template ++ [{internal_name, nested_template}]}

      :calculation ->
        check_load_allowed!(path, internal_name, ctx)
        load_spec = {internal_name, nested_select ++ nested_load}
        {select, load ++ [load_spec], template ++ [{internal_name, nested_template}]}

      :calculation_complex ->
        # A resource value is always loaded through ({calc_name, {args_map,
        # load_through_fields}}), and a union value when the selection loads
        # something in a member. Any other value (TypedStruct/map) loads the
        # calculation itself, and the template extracts its sub-fields.
        returns_resource = calculation_returns_resource?(field_type)
        loads_through = value_loads_through?(field_type, ctx)
        check_load_allowed!(path, internal_name, ctx)
        check_value_loadable!(:calculation, loads_through, nested_load, internal_name, path)

        load_spec =
          if returns_resource or nested_load != [],
            do: {internal_name, {%{}, nested_select ++ nested_load}},
            else: internal_name

        {select, load ++ [load_spec], template ++ [{internal_name, nested_template}]}

      # The template extracts the selected attributes of the value.
      :aggregate ->
        check_load_allowed!(path, internal_name, ctx)
        check_value_loadable!(:aggregate, false, nested_load, internal_name, path)
        {select, load ++ [internal_name], template ++ [{internal_name, nested_template}]}

      :calculation_with_args ->
        throw({:invalid_calculation_args, internal_name, path})
    end
  end

  defp process_calculation_with_args(
         resource,
         calc_name,
         args,
         fields,
         path,
         {select, load, template},
         ctx
       ) do
    internal_name = resolve_resource_field_name(resource, calc_name, ctx)

    calc_field =
      case Ash.Info.Manifest.get_field(
             ctx.runtime.resource_lookup,
             resource,
             internal_name
           ) do
        %Ash.Info.Manifest.Field{kind: :calculation} = f -> f
        _ -> nil
      end

    if is_nil(calc_field) do
      throw({:unknown_field, internal_name, resource, path})
    end

    unless is_nil(args) or (is_map(args) and not is_struct(args)) do
      throw({:invalid_calculation_args, internal_name, path})
    end

    {args, arg_value_errors} =
      ValueFormatter.format_calculation_args(ctx.runtime, resource, calc_field, args)

    field_type = calc_field.type
    new_path = path ++ [internal_name]
    is_complex_return_type = requires_nested_selection?(field_type, ctx)

    calc_accepts_args = has_any_arguments?(calc_field)
    calc_requires_args = has_required_arguments?(calc_field)
    has_non_empty_args = args != nil && args != %{}

    cond do
      calc_accepts_args && args == nil ->
        throw({:invalid_calculation_args, internal_name, path})

      has_non_empty_args && !calc_accepts_args ->
        throw({:invalid_calculation_args, internal_name, path})

      !calc_accepts_args && !is_complex_return_type && args != nil ->
        throw({:invalid_calculation_args, internal_name, path})

      calc_requires_args && !has_non_empty_args ->
        throw({:invalid_calculation_args, internal_name, path})

      has_non_empty_args && undefined_arg_keys?(args, calc_field) ->
        throw({:invalid_calculation_args, internal_name, path})

      arg_value_errors != [] ->
        throw(
          Enum.map(arg_value_errors, fn {key, reason} ->
            {:invalid_calculation_arg_value, reason, path ++ [internal_name], key}
          end)
        )

      true ->
        :ok
    end

    {nested_select, nested_load, nested_template} =
      cond do
        not is_nil(fields) and not is_complex_return_type ->
          throw({:invalid_field_selection, internal_name, :calculation, path})

        is_list(fields) and fields != [] ->
          select_fields(field_type, fields, new_path, ctx)

        is_complex_return_type ->
          throw({:requires_field_selection, :calculation_complex, internal_name, path})

        true ->
          {[], [], []}
      end

    if is_complex_return_type do
      loads_through = value_loads_through?(field_type, ctx)
      check_value_loadable!(:calculation, loads_through, nested_load, internal_name, path)
    end

    load_fields = nested_select ++ nested_load

    load_spec =
      cond do
        args != nil && load_fields != [] ->
          {internal_name, {args, load_fields}}

        args != nil ->
          {internal_name, args}

        load_fields != [] ->
          {internal_name, load_fields}

        true ->
          internal_name
      end

    template_item =
      if nested_template == [] do
        internal_name
      else
        {internal_name, nested_template}
      end

    check_load_allowed!(path, internal_name, ctx)

    {select, load ++ [load_spec], template ++ [template_item]}
  end

  # ---------------------------------------------------------------------------
  # Relationship Query Envelopes
  # ---------------------------------------------------------------------------

  # An args/fields map targeted at a relationship is a bare-fields envelope
  # (e.g. %{comments: %{fields: [...]}}) — route it through the query-opts
  # processor. Calculations keep the existing args path; unknown envelope
  # keys are only checked on relationships.
  defp process_args_or_relationship_envelope(
         resource,
         calc_name,
         {args, unknown_keys},
         fields,
         path,
         acc,
         ctx
       ) do
    internal = resolve_resource_field_name(resource, calc_name, ctx)

    case get_resource_relationship(resource, internal, ctx.runtime) do
      %Ash.Info.Manifest.Relationship{} ->
        process_relationship_with_query_opts(
          resource,
          calc_name,
          %{args: args, unknown_keys: unknown_keys},
          fields,
          path,
          acc,
          ctx
        )

      nil ->
        process_calculation_with_args(resource, calc_name, args, fields, path, acc, ctx)
    end
  end

  # Fields take precedence over relationships, mirroring
  # get_resource_field_info_from_spec.
  defp get_resource_relationship(resource, field_name, runtime) do
    api_resource =
      Ash.Info.Manifest.get_resource!(runtime.resource_lookup, resource)

    if Map.has_key?(api_resource.fields, field_name) do
      nil
    else
      Map.get(api_resource.relationships, field_name)
    end
  end

  defp process_relationship_with_query_opts(
         resource,
         field_name,
         opts,
         fields,
         path,
         {select, load, template},
         ctx
       ) do
    internal_name = resolve_resource_field_name(resource, field_name, ctx)

    rel = get_resource_relationship(resource, internal_name, ctx.runtime)
    rel = validate_query_opts!(resource, internal_name, rel, opts, fields, path, ctx)

    %Ash.Info.Manifest.Relationship{destination: dest} = rel

    new_path = path ++ [internal_name]

    dest_type = resource_type(dest)

    {nested_select, nested_load, nested_template} =
      select_fields(dest_type, fields, new_path, ctx)

    parsed_page =
      case Map.get(opts, :page) do
        nil ->
          nil

        page ->
          parse_nested_page(page, internal_name, path, ctx, Custom.relationship_pagination(rel))
      end

    {parsed_filter, filter_errors} = FilterInput.parse(ctx.runtime, dest, Map.get(opts, :filter))
    {parsed_sort, sort_errors} = FilterInput.parse_sort(ctx.runtime, dest, Map.get(opts, :sort))

    # No `Ash.Query.for_read` here: Ash calls it when it loads the relationship,
    # with the read action, its arguments, and the parent query's actor, tenant,
    # context and domain. It skips a query that has already been through it, so
    # calling it here without any of those would read without them, and
    # without the actor possibly unauthorized.
    query =
      dest
      |> Ash.Query.new()
      |> then(fn q ->
        if parsed_filter, do: Ash.Query.filter_input(q, parsed_filter), else: q
      end)
      |> then(fn q -> if parsed_sort, do: Ash.Query.sort_input(q, parsed_sort), else: q end)
      |> then(fn q ->
        if parsed_page, do: Ash.Query.page(q, Keyword.new(parsed_page)), else: q
      end)
      |> then(fn q ->
        case Map.get(opts, :limit) do
          nil -> q
          limit -> Ash.Query.limit(q, limit)
        end
      end)
      |> then(fn q ->
        case Map.get(opts, :offset) do
          nil -> q
          offset -> Ash.Query.offset(q, offset)
        end
      end)
      |> then(fn q ->
        case filter_errors ++ sort_errors do
          [] -> q
          errors -> Ash.Query.add_error(q, errors)
        end
      end)
      |> Ash.Query.select(nested_select)
      |> Ash.Query.load(nested_load)

    check_load_allowed!(path, internal_name, ctx)

    {select, load ++ [{internal_name, query}], template ++ [{internal_name, nested_template}]}
  end

  @offset_page_keys [:limit, :offset, :count]
  @keyset_page_keys [:limit, :after, :before, :count]

  # Validation order (spec):
  # 1. relationship  2. cardinality :many  3. destination is RPC resource
  # 4. no unknown envelope keys  5. args exclusivity  6. page vs pagination
  # capability  7. filter gates  8. sort gates  9. page xor bare
  # limit/offset  10. limit/offset are non-negative integers  11. fields is
  # a non-empty list
  defp validate_query_opts!(resource, internal_name, rel, opts, fields, path, ctx) do
    rel =
      case rel do
        nil ->
          case get_resource_field_kind(resource, internal_name, ctx.runtime) do
            nil -> throw({:unknown_field, internal_name, resource, path})
            kind -> throw({:query_opts_on_non_relationship, internal_name, kind, path})
          end

        %Ash.Info.Manifest.Relationship{cardinality: :one} ->
          throw({:query_opts_on_to_one, internal_name, path})

        %Ash.Info.Manifest.Relationship{cardinality: :many} = rel ->
          rel
      end

    unless Custom.exposed?(Map.get(ctx.runtime.resource_lookup, rel.destination)) do
      throw({:unknown_field, internal_name, resource, path})
    end

    case Map.get(opts, :unknown_keys, []) do
      [] -> :ok
      keys -> throw({:unknown_query_opts, internal_name, keys, path})
    end

    if Map.get(opts, :args) != nil do
      throw({:args_and_query_opts_combined, internal_name, path})
    end

    if Map.get(opts, :page) != nil and Custom.relationship_pagination(rel) == :none do
      throw({:nested_pagination_not_supported, internal_name, path})
    end

    if Map.get(opts, :filter) != nil do
      cond do
        not ctx.enable_filter? ->
          throw({:filter_not_supported, internal_name, :disabled, path})

        not rel.filterable? ->
          throw({:filter_not_supported, internal_name, :unsupported, path})

        true ->
          :ok
      end
    end

    if Map.get(opts, :sort) != nil do
      cond do
        not ctx.enable_sort? ->
          throw({:sort_not_supported, internal_name, :disabled, path})

        not rel.sortable? ->
          throw({:sort_not_supported, internal_name, :unsupported, path})

        true ->
          :ok
      end
    end

    if Map.get(opts, :page) != nil and
         (Map.get(opts, :limit) != nil or Map.get(opts, :offset) != nil) do
      throw({:page_and_limit_offset_combined, internal_name, path})
    end

    for key <- [:limit, :offset],
        value = Map.get(opts, key),
        not is_nil(value) and not (is_integer(value) and value >= 0) do
      throw({:invalid_query_opt_value, internal_name, key, path})
    end

    if is_nil(fields) do
      throw({:requires_field_selection, :relationship, internal_name, path})
    end

    Validation.validate_non_empty(fields, internal_name, path)

    rel
  end

  defp get_resource_field_kind(resource, field_name, runtime) do
    api_resource =
      Ash.Info.Manifest.get_resource!(runtime.resource_lookup, resource)

    case Map.get(api_resource.fields, field_name) do
      %Ash.Info.Manifest.Field{kind: kind} -> kind
      nil -> nil
    end
  end

  defp parse_nested_page(page, field_name, path, ctx, pagination) when is_map(page) do
    allowed =
      case pagination do
        :offset -> @offset_page_keys
        :keyset -> @keyset_page_keys
        _ -> Enum.uniq(@offset_page_keys ++ @keyset_page_keys)
      end

    {parsed, invalid} =
      Enum.reduce(page, {%{}, []}, fn {key, value}, {acc, invalid} ->
        case ClientNames.vocabulary(ctx.runtime, :page, key) do
          {:ok, name} ->
            if name in allowed,
              do: {Map.put(acc, name, value), invalid},
              else: {acc, [key | invalid]}

          :error ->
            {acc, [key | invalid]}
        end
      end)

    if invalid != [] do
      throw({:invalid_nested_page, field_name, {:unknown_keys, Enum.reverse(invalid)}, path})
    end

    parsed
  end

  defp parse_nested_page(_page, field_name, path, _ctx, _pagination) do
    throw({:invalid_nested_page, field_name, :not_a_map, path})
  end

  defp get_resource_field_info(resource, field_name, path, ctx)
       when is_atom(resource) do
    api_resource =
      Ash.Info.Manifest.get_resource!(ctx.runtime.resource_lookup, resource)

    get_resource_field_info_from_spec(api_resource, resource, field_name, path, ctx)
  end

  defp get_resource_field_info_from_spec(api_resource, resource, field_name, path, ctx) do
    case Map.get(api_resource.fields, field_name) do
      %Ash.Info.Manifest.Field{kind: kind, type: type_info} = field ->
        case kind do
          :calculation ->
            category =
              cond do
                has_any_arguments?(field) ->
                  :calculation_with_args

                requires_nested_selection?(type_info, ctx) ->
                  :calculation_complex

                true ->
                  :calculation
              end

            {type_info, category}

          :attribute ->
            # Use the type info to classify - use the fallback classifier
            # since it handles all the nested selection logic correctly
            category = classify_attribute_category_from_type(type_info, ctx)
            {type_info, category}

          :aggregate ->
            {type_info, :aggregate}
        end

      nil ->
        case Map.get(api_resource.relationships, field_name) do
          %Ash.Info.Manifest.Relationship{destination: dest, cardinality: cardinality} ->
            dest_type = resource_type(dest)

            type =
              if cardinality == :many do
                %Ash.Info.Manifest.Type{
                  kind: :array,
                  name: "Array",
                  item_type: dest_type,
                  constraints: []
                }
              else
                dest_type
              end

            {type, :relationship}

          nil ->
            throw({:unknown_field, field_name, resource, path})
        end
    end
  end

  defp classify_attribute_category_from_type(
         %Ash.Info.Manifest.Type{kind: :type_ref} = type_info,
         ctx
       ) do
    full_type =
      Ash.Info.Manifest.get_type!(ctx.runtime.type_lookup, type_info.module)

    classify_attribute_category_from_type(full_type, ctx)
  end

  defp classify_attribute_category_from_type(%Ash.Info.Manifest.Type{} = type_info, ctx) do
    # For array types, classify based on the inner type
    effective_type = if type_info.kind == :array, do: type_info.item_type, else: type_info

    case effective_type do
      %Ash.Info.Manifest.Type{kind: :type_ref} = ref ->
        full_type =
          Ash.Info.Manifest.get_type!(ctx.runtime.type_lookup, ref.module)

        classify_attribute_category_from_type(full_type, ctx)

      %Ash.Info.Manifest.Type{kind: kind} when kind in [:resource, :embedded_resource] ->
        :embedded_resource

      %Ash.Info.Manifest.Type{kind: :union} ->
        :union_attribute

      %Ash.Info.Manifest.Type{kind: :tuple} ->
        :tuple

      %Ash.Info.Manifest.Type{kind: kind} = t
      when kind in [:struct, :map, :keyword] ->
        if Type.has_fields?(t) do
          :field_constrained_type
        else
          :attribute
        end

      _ ->
        :attribute
    end
  end

  defp has_any_arguments?(calc) do
    case calc.arguments do
      [] -> false
      nil -> false
      args when is_list(args) -> true
    end
  end

  # Resolved arg keys are atoms; a key still a string is not a client name.
  defp undefined_arg_keys?(args, calc) when is_map(args) do
    names = MapSet.new(calc.arguments, & &1.name)
    Enum.any?(Map.keys(args), &(not MapSet.member?(names, &1)))
  end

  defp has_required_arguments?(calc) do
    case calc.arguments do
      [] ->
        false

      nil ->
        false

      args when is_list(args) ->
        Enum.any?(args, fn arg -> !arg.allow_nil? end)
    end
  end

  # ---------------------------------------------------------------------------
  # TypedStruct Field Selection
  # ---------------------------------------------------------------------------

  # Selects fields from a struct type with field constraints (e.g. a TypedStruct).
  defp select_typed_struct_fields(
         %Ash.Info.Manifest.Type{} = type_info,
         requested_fields,
         path,
         ctx
       ) do
    require_list_selection!(requested_fields, :field_constrained_type, path)

    if requested_fields == [] do
      throw({:requires_field_selection, :field_constrained_type, path})
    end

    typed = %{
      type_info: type_info,
      fields: Type.get_fields(type_info),
      error_type: "field_constrained_type",
      resolve: &type_field_name(&1, type_info, ctx)
    }

    select_typed_entries(requested_fields, typed, path, ctx)
  end

  # Shared by typed structs and typed maps; `typed.resolve` maps a requested
  # name to the internal field name, which must exist in `typed.fields`.
  defp select_typed_entries(requested_fields, typed, path, ctx) do
    Validation.check_for_duplicates(requested_fields, path, typed.resolve)

    Enum.reduce(requested_fields, {[], [], []}, fn field, acc ->
      select_typed_entry(parse_field_request(field, ctx), field, typed, path, acc, ctx)
    end)
  end

  defp select_typed_entry(request, field, typed, path, {select, load, template} = acc, ctx) do
    case request do
      {:simple, field_name} ->
        internal_name = typed_field!(typed, field_name, path)
        sub_type = Type.find_field_type(typed.type_info, internal_name)
        require_embedded_selection!(sub_type, internal_name, path, ctx)
        {select, load, template ++ [internal_name]}

      {:nested, field_name, nested} ->
        internal_name = typed_field!(typed, field_name, path)
        sub_type = Type.find_field_type(typed.type_info, internal_name)
        if nested == [], do: require_embedded_selection!(sub_type, internal_name, path, ctx)

        {_nested_select, nested_load, nested_template} =
          select_fields(sub_type, nested, path ++ [internal_name], ctx)

        # Loads aren't carried through a typed map or struct (Ash can't load
        # through a map, keyword or tuple), so a calculation selected under
        # one of its fields would be missing from the result.
        check_value_loadable!(:field_constrained_type, false, nested_load, internal_name, path)

        {select, load, template ++ [{internal_name, nested_template}]}

      {:multi_nested, entries} ->
        Enum.reduce(entries, acc, fn {field_name, nested}, inner_acc ->
          field_name
          |> parse_nested(nested, ctx)
          |> select_typed_entry(%{field_name => nested}, typed, path, inner_acc, ctx)
        end)

      {:with_query_opts, field_name, _opts, _fields} ->
        reject_query_opts!(field_name, "typed field", path)

      {:with_args, _calc_name, _args, _fields, _unknown_keys} ->
        throw({:invalid_field_format, field, path})
    end
  end

  defp typed_field!(typed, field_name, path) do
    internal_name = typed.resolve.(field_name)
    validate_field_exists_in_fields!(internal_name, typed.fields, path, typed.error_type)
    internal_name
  end

  # Query options (page/filter/sort/limit/offset) only apply to to-many
  # relationships; typed struct/map/tuple/union fields never accept them.
  defp reject_query_opts!(field_name, kind, path),
    do: throw({:query_opts_on_non_relationship, field_name, kind, path})

  # ---------------------------------------------------------------------------
  # Typed Map Field Selection
  # ---------------------------------------------------------------------------

  # Selects fields from a typed map (Ash.Type.Map/Keyword with field constraints).
  #
  # The error_type parameter allows distinguishing between different type categories
  # for better error messages.
  defp select_typed_map_fields(
         %Ash.Info.Manifest.Type{} = type_info,
         requested_fields,
         path,
         ctx,
         error_type
       ) do
    require_list_selection!(requested_fields, :field_constrained_type, path)

    if requested_fields == [] do
      throw({:requires_field_selection, :field_constrained_type, path})
    end

    typed = %{
      type_info: type_info,
      fields: Type.get_fields(type_info),
      error_type: error_type,
      resolve: &type_field_name(&1, type_info, ctx)
    }

    select_typed_entries(requested_fields, typed, path, ctx)
  end

  # ---------------------------------------------------------------------------
  # Tuple Field Selection
  # ---------------------------------------------------------------------------

  # Selects fields from a tuple type using named fields.
  #
  # Tuples in Ash have named positions (like :latitude, :longitude) and the
  # template stores both the field_name and its index for result processing.
  # When no fields are requested, all fields are returned.
  defp select_tuple_fields(%Ash.Info.Manifest.Type{} = type_info, requested_fields, path, ctx) do
    require_list_selection!(requested_fields, :tuple, path)

    fields = Type.get_fields(type_info)
    field_names = Enum.map(fields, fn f -> f.name end)

    # If no fields requested, return all fields
    if requested_fields == [] do
      template =
        field_names
        |> Enum.with_index()
        |> Enum.map(fn {name, index} -> %{field_name: name, index: index} end)

      {[], [], template}
    else
      Validation.check_for_duplicates(
        requested_fields,
        path,
        &type_field_name(&1, type_info, ctx)
      )

      tuple = %{type_info: type_info, fields: fields, field_names: field_names}

      Enum.reduce(requested_fields, {[], [], []}, fn field, acc ->
        select_tuple_entry(parse_field_request(field, ctx), field, tuple, path, acc, ctx)
      end)
    end
  end

  defp select_tuple_entry(request, field, tuple, path, {select, load, template} = acc, ctx) do
    case request do
      {:simple, field_name} ->
        field_atom = tuple_field!(tuple, field_name, path, ctx)
        sub_type = Type.find_field_type(tuple.type_info, field_atom)
        require_embedded_selection!(sub_type, field_atom, path, ctx)
        index = Enum.find_index(tuple.field_names, &(&1 == field_atom))
        {select, load, template ++ [%{field_name: field_atom, index: index}]}

      {:nested, field_name, nested_fields} ->
        field_atom = tuple_field!(tuple, field_name, path, ctx)
        sub_type = Type.find_field_type(tuple.type_info, field_atom)
        if nested_fields == [], do: require_embedded_selection!(sub_type, field_atom, path, ctx)

        {_nested_select, nested_load, nested_template} =
          select_fields(sub_type, nested_fields, path ++ [field_atom], ctx)

        # As in a typed map: Ash can't load through a tuple.
        check_value_loadable!(:field_constrained_type, false, nested_load, field_atom, path)

        {select, load, template ++ [{field_atom, nested_template}]}

      # Each entry of a multi-key map is selected as its own one-key map.
      {:multi_nested, entries} ->
        Enum.reduce(entries, acc, fn {field_name, nested}, inner_acc ->
          field_name
          |> parse_nested(nested, ctx)
          |> select_tuple_entry(%{field_name => nested}, tuple, path, inner_acc, ctx)
        end)

      {:with_query_opts, field_name, _opts, _fields} ->
        reject_query_opts!(field_name, "tuple field", path)

      {:with_args, _calc_name, _args, _fields, _unknown_keys} ->
        throw({:invalid_field_format, field, path})
    end
  end

  defp tuple_field!(tuple, field_name, path, ctx) do
    field_atom = type_field_name(field_name, tuple.type_info, ctx)
    validate_field_exists_in_fields!(field_atom, tuple.fields, path, "tuple")
    field_atom
  end

  # ---------------------------------------------------------------------------
  # Union Field Selection
  # ---------------------------------------------------------------------------

  # Selects fields from a union type.
  #
  # Supports:
  # - Simple member selection: [:member_name]
  # - Member with nested fields: [%{member_name: fields}]
  # - Multiple members in a single map: %{member1: fields1, member2: fields2}
  defp select_union_fields(
         %Ash.Info.Manifest.Type{} = type_info,
         requested_fields,
         path,
         error_type,
         ctx
       ) do
    # A union also takes a map of members.
    unless is_map(requested_fields),
      do: require_list_selection!(requested_fields, :union_attribute, path)

    members = type_info.members || []
    normalized_fields = normalize_union_fields(requested_fields)

    # `path` ends at the union (empty for a generic action's return).
    if normalized_fields in [[], %{}], do: throw({:requires_field_selection, :union, path})

    Validation.check_for_duplicates(
      normalized_fields,
      path,
      &union_member_name(&1, type_info, ctx)
    )

    {load_items, template_items} =
      Enum.reduce(normalized_fields, {[], []}, fn field, {load_acc, template_acc} ->
        case parse_field_request(field, ctx) do
          {:simple, member_name} ->
            process_simple_union_member_spec(
              member_name,
              type_info,
              members,
              path,
              error_type,
              load_acc,
              template_acc,
              ctx
            )

          {:nested, member_name, nested_fields} ->
            process_nested_union_member_spec(
              member_name,
              type_info,
              nested_fields,
              members,
              path,
              error_type,
              load_acc,
              template_acc,
              ctx
            )

          {:multi_nested, entries} ->
            Enum.reduce(entries, {load_acc, template_acc}, fn {member_name, nested_fields},
                                                              {l_acc, t_acc} ->
              process_nested_union_member_spec(
                member_name,
                type_info,
                nested_fields,
                members,
                path,
                error_type,
                l_acc,
                t_acc,
                ctx
              )
            end)

          {:with_query_opts, member_name, _opts, _fields} ->
            reject_query_opts!(member_name, "union member", path)

          {:with_args, _calc_name, _args, _fields, _unknown_keys} ->
            throw({:invalid_field_format, field, path})
        end
      end)

    {[], load_items, template_items}
  end

  # Spec-based union member processing (uses %{name, type: %Ash.Info.Manifest.Type{}} members)

  defp process_simple_union_member_spec(
         member_name,
         type_info,
         members,
         path,
         error_type,
         load_acc,
         template_acc,
         ctx
       ) do
    internal_name = union_member_name(member_name, type_info, ctx)
    member = find_union_member_spec(members, internal_name)

    unless member do
      throw({:unknown_field, internal_name, error_type, path})
    end

    # Check if member requires nested selection (embedded resources, typed maps, etc.)
    if requires_nested_selection?(member.type, ctx) do
      throw({:requires_field_selection, :union_member, internal_name, path})
    end

    {load_acc, template_acc ++ [internal_name]}
  end

  defp process_nested_union_member_spec(
         member_name,
         type_info,
         nested_fields,
         members,
         path,
         error_type,
         load_acc,
         template_acc,
         ctx
       ) do
    internal_name = union_member_name(member_name, type_info, ctx)
    member = find_union_member_spec(members, internal_name)

    unless member do
      throw({:unknown_field, internal_name, error_type, path})
    end

    if not is_list(nested_fields) do
      throw({:unsupported_field_combination, :union_member, internal_name, nested_fields, path})
    end

    # An empty selection on a complex member is the same as naming it bare.
    if nested_fields == [] and requires_nested_selection?(member.type, ctx) do
      throw({:requires_field_selection, :union_member, internal_name, path})
    end

    new_path = path ++ [internal_name]

    {_nested_select, nested_load, nested_template} =
      select_fields(member.type, nested_fields, new_path, ctx)

    if nested_load != [] do
      check_value_loadable!(:union_member, ctx.loads_carried?, nested_load, internal_name, path)
      check_load_allowed!(path, internal_name, ctx)

      {load_acc ++ [{internal_name, nested_load}],
       template_acc ++ [{internal_name, nested_template}]}
    else
      {load_acc, template_acc ++ [{internal_name, nested_template}]}
    end
  end

  defp find_union_member_spec(members, name) do
    Enum.find(members, fn m -> m.name == name end)
  end

  defp normalize_union_fields(%{} = map) when map_size(map) > 0, do: [map]
  defp normalize_union_fields(fields) when is_list(fields), do: fields
  defp normalize_union_fields(fields), do: fields

  # ---------------------------------------------------------------------------
  # Helper Functions
  # ---------------------------------------------------------------------------

  defp parse_field_request(field, ctx) do
    case field do
      field_name when is_atom(field_name) or is_binary(field_name) ->
        {:simple, field_name}

      {field_name, nested} ->
        parse_nested(field_name, nested, ctx)

      %{} = field_map when map_size(field_map) == 1 ->
        [{field_name, nested}] = Map.to_list(field_map)
        parse_nested(field_name, nested, ctx)

      %{} = field_map when map_size(field_map) > 1 ->
        {:multi_nested, Map.to_list(field_map)}

      %{} ->
        {:simple, nil}
    end
  end

  @query_opt_keys [:page, :filter, :sort, :limit, :offset]
  @envelope_keys [:args, :fields | @query_opt_keys]

  # An envelope's keys that aren't envelope options travel with it as sent
  # (`unknown_keys`), so a relationship can reject them.
  defp parse_nested(field_name, %{} = nested, ctx) do
    resolved = envelope_keys(nested, ctx)
    unknown_keys = for {key, _} <- resolved, key not in @envelope_keys, do: key

    case classify_nested_map(resolved) do
      {:with_query_opts, opts, fields} ->
        {:with_query_opts, field_name, Map.put(opts, :unknown_keys, unknown_keys), fields}

      {:with_args, args, fields} ->
        {:with_args, field_name, args, fields, unknown_keys}

      :not_args_structure ->
        {:nested, field_name, nested}
    end
  end

  defp parse_nested(field_name, nested, _ctx), do: {:nested, field_name, nested}

  # Envelope keys (`args`, `fields`, `page`, …) resolve through the
  # `:query_opts` vocabulary; other keys keep their client form and never
  # match an envelope option.
  defp envelope_keys(map, ctx) do
    Map.new(map, fn {key, value} ->
      case ClientNames.vocabulary(ctx.runtime, :query_opts, key) do
        {:ok, name} -> {name, value}
        :error -> {key, value}
      end
    end)
  end

  # Collects envelope query options from a nested map whose envelope keys
  # are resolved (`envelope_keys/2`). Returns {:ok, opts_map} when at least
  # one option key is present, else :no_query_opts.
  defp get_query_opts(map) when is_map(map) do
    opts =
      Enum.reduce(@query_opt_keys, %{}, fn key, acc ->
        case Map.fetch(map, key) do
          {:ok, value} -> Map.put(acc, key, value)
          :error -> acc
        end
      end)

    if opts == %{}, do: :no_query_opts, else: {:ok, opts}
  end

  defp classify_nested_map(nested) do
    case get_query_opts(nested) do
      {:ok, opts} ->
        {args, fields} =
          case get_args_and_fields(nested) do
            {:ok, args, fields} -> {args, fields}
            :not_args_structure -> {nil, nil}
          end

        {:with_query_opts, Map.put(opts, :args, args), fields}

      :no_query_opts ->
        case get_args_and_fields(nested) do
          {:ok, args, fields} -> {:with_args, args, fields}
          :not_args_structure -> :not_args_structure
        end
    end
  end

  # Extracts args and fields from a map with resolved envelope keys.
  # Returns {:ok, args, fields} or :not_args_structure.
  defp get_args_and_fields(map) when is_map(map) do
    args = Map.get(map, :args)

    cond do
      args != nil -> {:ok, args, Map.get(map, :fields)}
      Map.has_key?(map, :fields) -> {:ok, nil, Map.get(map, :fields)}
      true -> :not_args_structure
    end
  end

  # A miss stays the client's string and fails as unknown_field with it.
  defp resolve_resource_field_name(resource, field_name, ctx)
       when is_binary(field_name) do
    case ClientNames.resource_field(ctx.runtime, resource, field_name) do
      {:ok, name} -> name
      :error -> field_name
    end
  end

  defp resolve_resource_field_name(resource, field_name, ctx)
       when is_atom(field_name) do
    Custom.original_field_name(Map.get(ctx.runtime.resource_lookup, resource), field_name) ||
      field_name
  end

  # Any other key (a number, list, map, … from a run_action/4 caller; JSON has
  # only string keys) names no field. Its inspected form (`1`, `1.5`, `%{}`)
  # is never looked up, so it fails as unknown_field with a JSON-safe name.
  defp resolve_resource_field_name(_resource, field_name, _ctx), do: inspect(field_name)

  defp type_field_name(field_name, type_info, ctx) do
    case ClientNames.type_field(ctx.runtime, type_info, field_name) do
      {:ok, name} -> name
      :error -> field_name
    end
  end

  defp union_member_name(member_name, type_info, ctx) do
    case ClientNames.union_member(ctx.runtime, type_info, member_name) do
      {:ok, name} -> name
      :error -> member_name
    end
  end

  # Extracts relationship destination from Ash.Info.Manifest type info
  defp extract_relationship_destination(
         %Ash.Info.Manifest.Type{resource_module: dest},
         _resource,
         _name
       )
       when not is_nil(dest),
       do: dest

  defp extract_relationship_destination(
         %Ash.Info.Manifest.Type{item_type: %Ash.Info.Manifest.Type{resource_module: dest}},
         _resource,
         _name
       )
       when not is_nil(dest),
       do: dest

  defp extract_relationship_destination(_, _resource, _name), do: nil

  defp requires_nested_selection?(%Ash.Info.Manifest.Type{kind: :type_ref} = type_info, ctx) do
    full_type =
      Ash.Info.Manifest.get_type!(ctx.runtime.type_lookup, type_info.module)

    requires_nested_selection?(full_type, ctx)
  end

  defp requires_nested_selection?(%Ash.Info.Manifest.Type{} = type_info, ctx) do
    effective_type = if type_info.kind == :array, do: type_info.item_type, else: type_info

    case effective_type do
      %Ash.Info.Manifest.Type{kind: :type_ref} = ref ->
        full_type =
          Ash.Info.Manifest.get_type!(ctx.runtime.type_lookup, ref.module)

        requires_nested_selection?(full_type, ctx)

      %Ash.Info.Manifest.Type{kind: kind} when kind in [:resource, :embedded_resource] ->
        true

      %Ash.Info.Manifest.Type{kind: :union} ->
        true

      %Ash.Info.Manifest.Type{kind: kind} = t when kind in [:tuple, :keyword, :struct, :map] ->
        Type.has_fields?(t)

      _ ->
        false
    end
  end

  # An embedded resource named bare (or with an empty selection) in a typed
  # map, struct or tuple needs a selection, as on a resource: its calculations
  # aren't loaded. Other bare typed sub-fields are taken whole.
  defp require_embedded_selection!(%Type{} = sub_type, name, path, ctx) do
    if classify_attribute_category_from_type(sub_type, ctx) == :embedded_resource,
      do: throw({:requires_field_selection, :embedded_resource, name, path})
  end

  defp require_embedded_selection!(_sub_type, _name, _path, _ctx), do: :ok

  # Called at every point where this module appends to the Ash load statement:
  # a load can only reach the load statement through one of these calls, so the
  # entrypoint's load_restrictions cannot be bypassed by a load shape the
  # check doesn't know about.
  defp check_load_allowed!(path, internal_name, ctx) do
    LoadRestrictions.check!(path ++ [internal_name], ctx.load_restrictions)
  end

  # A calculation or relationship selected in a value that isn't loaded through (a nested
  # load) would be missing from the result, so it is rejected.
  defp check_value_loadable!(field_type, loads_through?, nested_load, name, path) do
    if not loads_through? and nested_load != [],
      do: throw({:value_calculation_load, field_type, name, path})
  end

  # Ash loads through a calculation's resource or union value (the types that
  # implement `merge_load/4`), not through a typed map, keyword or tuple.
  # Named types resolve first.
  defp value_loads_through?(%Type{} = type, ctx) do
    case Introspection.resolve_named_type(type, ctx.runtime) do
      %Type{kind: :union} -> true
      %Type{kind: :array, item_type: %Type{} = item} -> value_loads_through?(item, ctx)
      resolved -> calculation_returns_resource?(resolved)
    end
  end

  # Determines whether a `:calculation_complex` field returns a resource type.
  defp calculation_returns_resource?(%Ash.Info.Manifest.Type{kind: kind})
       when kind in [:resource, :embedded_resource],
       do: true

  defp calculation_returns_resource?(%Ash.Info.Manifest.Type{kind: :array, item_type: item}) do
    case item do
      %Ash.Info.Manifest.Type{kind: kind} when kind in [:resource, :embedded_resource] -> true
      _ -> false
    end
  end

  defp calculation_returns_resource?(%Ash.Info.Manifest.Type{}), do: false

  defp format_extraction_template(template) do
    {atoms, keyword_pairs} =
      Enum.reduce(template, {[], []}, fn item, {atoms, kw_pairs} ->
        case item do
          {key, value} when is_atom(key) and is_map(value) ->
            {atoms, kw_pairs ++ [{key, value}]}

          {key, value} when is_atom(key) ->
            {atoms, kw_pairs ++ [{key, format_extraction_template(value)}]}

          atom when is_atom(atom) ->
            {atoms ++ [atom], kw_pairs}

          other ->
            {atoms ++ [other], kw_pairs}
        end
      end)

    atoms ++ keyword_pairs
  end

  # ---------------------------------------------------------------------------
  # Field validation helpers
  # ---------------------------------------------------------------------------

  # Validate a field exists in the fields list (list of %{name, type, ...}), throwing on failure
  defp validate_field_exists_in_fields!(name, fields, path, error_type) when is_list(fields) do
    unless Enum.any?(fields, fn f -> f.name == name end) do
      throw({:unknown_field, name, error_type, path})
    end
  end
end
