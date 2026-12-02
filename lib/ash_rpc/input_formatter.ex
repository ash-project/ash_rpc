# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.InputFormatter do
  @moduledoc false

  # Formats an action's input from client names and values to the internal
  # form Ash takes. Top-level keys must be client input names
  # (`expected_keys/3`), and so must every nested key of a value whose type
  # carries decorated names.
  #
  # Each value is formatted by `AshRpc.ValueFormatter` with its input's
  # manifest type, the way `AshRpc.ValueFormatter.format_input/3` formats one
  # value. This module adds the action's top-level keys, which is why a
  # nested reason's `path` starts with the top-level key here. Map values for
  # a non-embedded resource input are then cast to that resource's struct;
  # when the cast fails, the map is passed on for Ash to reject.

  alias Ash.Info.Manifest.Type
  alias AshRpc.{Introspection, ValueFormatter}
  alias AshRpc.Manifest.Custom

  @doc false
  # Formats an action's input map from client names to internal names.
  #
  # `action` is an action name or an `%Ash.Info.Manifest.Action{}` (the
  # pipeline passes the struct). A name the runtime's action lookup doesn't
  # hold raises (`AshRpc.Introspection.get_action!/3`). String keys must be
  # client input names; atom keys are taken as internal names, unchecked.
  # Non-map input is returned as is.
  #
  # Returns `{:ok, input}` with atom keys, or `{:error, reasons}` with every
  # reason in input order: `{:unknown_input, key}` for a top-level key, and
  # for nested values `{:unknown_input, key, path}` and the
  # `:invalid_union_input` reasons, each ending with a `path` that starts
  # with the top-level key as sent (`t:AshRpc.ValueFormatter.input_error/0`).
  def format(data, resource, action_name_or_action, runtime) do
    {:ok, format_data(data, resource, action_name_or_action, runtime)}
  catch
    :throw, error ->
      {:error, error}
  end

  defp get_action(runtime, resource, action_name) when is_atom(action_name) do
    Introspection.get_action!(runtime, resource, action_name)
  end

  defp get_action(_runtime, _resource, %{} = action), do: action

  defp format_data(data, resource, action_name_or_action, runtime)
       when is_map(data) and not is_struct(data),
       do: format_map(data, resource, action_name_or_action, runtime)

  defp format_data(data, _resource, _action_name_or_action, _runtime), do: data

  # Every top-level key must be one of the action's client input names, and
  # every nested key of a named type a client name of that type. All misses
  # become `unknown_input` reasons before anything is cast.
  defp format_map(map, resource, action_name_or_action, runtime) do
    action = get_action(runtime, resource, action_name_or_action)
    expected_keys = expected_keys(action, resource, runtime)

    {formatted, misses} =
      Enum.reduce(map, {[], []}, fn {key, value}, {formatted, misses} ->
        with {:ok, internal_key} <- resolve_key(key, expected_keys),
             type = get_input_field_type(action, internal_key),
             {:ok, value} <-
               ValueFormatter.collect_input(key, fn -> format_value(value, type, runtime) end) do
          {[{internal_key, value} | formatted], misses}
        else
          :error -> {formatted, [{:unknown_input, key} | misses]}
          {:misses, nested} -> {formatted, Enum.reverse(nested, misses)}
        end
      end)

    if misses != [], do: throw(Enum.reverse(misses))
    Map.new(formatted)
  end

  # Atom keys are internal names already (callers that build input
  # themselves); string keys must match a client name exactly.
  defp resolve_key(key, _expected_keys) when is_atom(key), do: {:ok, key}
  defp resolve_key(key, expected_keys), do: Map.fetch(expected_keys, key)

  @doc false
  # Returns the `%{client_name => internal_name}` map for an action's inputs:
  # the map precomputed on the action's `custom.ash_rpc`, or, for an
  # undecorated action, one built with
  # `AshRpc.Introspection.format_input_name/4` (argument-name override, then
  # the same-named field's client name, then the output formatter).
  def expected_keys(action, resource, runtime) do
    Custom.action_expected_input_keys(action) ||
      Map.new(action.inputs, fn input ->
        {Introspection.format_input_name(
           Map.get(runtime.resource_lookup, resource),
           action.name,
           input.name,
           runtime.output_formatter
         ), input.name}
      end)
  end

  defp format_value(value, nil, _runtime), do: value

  defp format_value(value, %Type{kind: :array, item_type: item_type} = type, runtime)
       when is_list(value) do
    case item_type && struct_cast_target(item_type) do
      nil ->
        ValueFormatter.format(value, type, [], :input, runtime)

      module ->
        ValueFormatter.input_items(value, &format_array_item(&1, item_type, module, runtime))
    end
  end

  defp format_value(value, %Type{} = type, runtime) do
    formatted = ValueFormatter.format(value, type, [], :input, runtime)

    case struct_cast_target(type) do
      nil -> formatted
      module when is_map(value) and not is_struct(value) -> cast_map_to_struct(formatted, module)
      _module -> formatted
    end
  end

  defp format_array_item(item, item_type, module, runtime)
       when is_map(item) and not is_struct(item) do
    item
    |> ValueFormatter.format(item_type, [], :input, runtime)
    |> cast_map_to_struct(module)
  end

  defp format_array_item(item, _item_type, _module, _runtime), do: item

  # Non-embedded struct/resource inputs bound to an Ash resource are cast to the
  # resource struct after key formatting; Ash casts everything else (embedded
  # resources included) itself. A `:map` type never has a resource as its
  # effective module, so it never casts.
  defp struct_cast_target(%Type{kind: kind} = type) when kind in [:struct, :map, :resource] do
    module = Type.effective_resource(type)
    if Introspection.ash_resource?(module), do: module
  end

  defp struct_cast_target(_type), do: nil

  # A map that fails the cast is passed on as formatted, so Ash's own cast
  # reports it against the input (`invalid_argument`) instead of as raw
  # keyword-list errors.
  defp cast_map_to_struct(map, struct_module) when is_map(map) and is_atom(struct_module) do
    with {:ok, casted} <-
           Ash.Type.cast_input(Ash.Type.Struct, map, instance_of: struct_module),
         {:ok, constrained} <-
           Ash.Type.apply_constraints(Ash.Type.Struct, casted, instance_of: struct_module) do
      constrained
    else
      _ -> map
    end
  end

  # Returns %Ash.Info.Manifest.Type{} for the field. Every input — declared
  # argument or accepted attribute — appears in `action.inputs` with a
  # pre-resolved type. Reads the precomputed `%{internal_name => %Type{}}` map
  # from the action decoration when present; otherwise scans `action.inputs`.
  defp get_input_field_type(action, field_key) do
    case Custom.action_input_field_types(action) do
      nil ->
        case Enum.find(action.inputs, &(&1.name == field_key)) do
          %{type: %Ash.Info.Manifest.Type{} = type} -> type
          _ -> nil
        end

      types ->
        Map.get(types, field_key)
    end
  end
end
