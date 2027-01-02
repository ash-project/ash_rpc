# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Manifest.Custom do
  @moduledoc groups: ["Resources", "Relationships", "Types", "Actions", "Entrypoints"]
  @moduledoc """
  Accessors for the `custom.ash_rpc` decoration that
  `AshRpc.Manifest.Decorator` writes on a manifest's resources,
  relationships, types, actions and entrypoints.

  Every accessor has a default for undecorated structs: `nil`, an empty map,
  `false` for predicates, and `:none` for `relationship_pagination/1`.

  Name maps are either forward (`%{atom => client_name}`) or reverse
  (`%{client_name => atom}`); each doc says which.
  """

  alias Ash.Info.Manifest

  @doc "The `custom.ash_rpc` payload of any manifest struct, or `nil` when it has none."
  @spec ash_rpc(struct() | nil) :: map() | nil
  def ash_rpc(%{custom: %{ash_rpc: data}}), do: data
  def ash_rpc(_), do: nil

  @doc group: "Resources"
  @doc """
  Whether the mapping source exposes the resource. Exposed resources carry
  `custom.ash_rpc`; so do embedded resources the source does not expose, and
  unexposed resources an entrypoint takes as a struct input (for their
  formatter-only client names), marked `exposed: false`.
  """
  @spec exposed?(Manifest.Resource.t() | nil) :: boolean()
  def exposed?(%Manifest.Resource{custom: %{ash_rpc: %{exposed: false}}}), do: false
  def exposed?(%Manifest.Resource{custom: %{ash_rpc: _}}), do: true
  def exposed?(_), do: false

  @doc group: "Resources"
  @doc "Forward client names of a resource's fields and relationships, overrides included."
  @spec field_names(Manifest.Resource.t() | nil) :: %{atom() => String.t()}
  def field_names(%Manifest.Resource{custom: %{ash_rpc: %{field_names: m}}}), do: m
  def field_names(_), do: %{}

  @doc group: "Resources"
  @doc "Reverse client names of a resource's fields and relationships, overrides included."
  @spec client_field_names(Manifest.Resource.t() | nil) :: %{String.t() => atom()}
  def client_field_names(%Manifest.Resource{custom: %{ash_rpc: %{client_field_names: m}}}), do: m
  def client_field_names(_), do: %{}

  @doc group: "Resources"
  @doc "Reverse client names of calculation `calc`'s arguments; `%{}` when it takes none."
  @spec calculation_argument_names(Manifest.Resource.t() | nil, atom()) ::
          %{String.t() => atom()}
  def calculation_argument_names(
        %Manifest.Resource{custom: %{ash_rpc: %{calculation_argument_names: m}}},
        calc
      ),
      do: Map.get(m, calc, %{})

  def calculation_argument_names(_, _), do: %{}

  @doc group: "Resources"
  @doc """
  Forward `c:AshRpc.MappingSource.field_names/1` overrides of a resource;
  `%{}` for an unexposed one.
  """
  @spec field_name_overrides(Manifest.Resource.t() | nil) :: %{atom() => String.t()}
  def field_name_overrides(%Manifest.Resource{custom: %{ash_rpc: %{field_name_overrides: m}}}),
    do: m

  def field_name_overrides(_), do: %{}

  @doc group: "Resources"
  @doc "The override client name of one field, or `nil` when it has none."
  @spec field_name_override(Manifest.Resource.t() | nil, atom()) :: String.t() | nil
  def field_name_override(resource, field) when is_atom(field),
    do: Map.get(field_name_overrides(resource), field)

  @doc group: "Resources"
  @doc """
  The field whose override client name is `client_name`, or `nil`. Reads the
  overrides only; `client_field_names/1` covers formatter-derived names too.
  """
  @spec original_field_name(Manifest.Resource.t() | nil, String.t() | atom()) :: atom() | nil
  def original_field_name(
        %Manifest.Resource{custom: %{ash_rpc: %{reverse_field_name_overrides: m}}},
        client_name
      ),
      do: Map.get(m, to_string(client_name))

  def original_field_name(_, _), do: nil

  @doc group: "Resources"
  @doc "Forward `c:AshRpc.MappingSource.argument_names/2` overrides of one action of a resource."
  @spec argument_name_overrides(Manifest.Resource.t() | nil, atom()) :: %{atom() => String.t()}
  def argument_name_overrides(
        %Manifest.Resource{custom: %{ash_rpc: %{argument_name_overrides: m}}},
        action
      ),
      do: Map.get(m, action, %{})

  def argument_name_overrides(_, _), do: %{}

  @doc group: "Resources"
  @doc "The override client name of one action input, or `nil` when it has none."
  @spec argument_name_override(Manifest.Resource.t() | nil, atom(), atom()) :: String.t() | nil
  def argument_name_override(resource, action, argument),
    do: Map.get(argument_name_overrides(resource, action), argument)

  @doc group: "Resources"
  @doc "The action input whose override client name is `client_name`, or `nil`. Overrides only."
  @spec original_argument_name(Manifest.Resource.t() | nil, atom(), String.t() | atom()) ::
          atom() | nil
  def original_argument_name(
        %Manifest.Resource{custom: %{ash_rpc: %{reverse_argument_name_overrides: m}}},
        action,
        client_name
      ),
      do: m |> Map.get(action, %{}) |> Map.get(to_string(client_name))

  def original_argument_name(_, _, _), do: nil

  @doc group: "Resources"
  @doc """
  How bulk updates and destroys authorize their query: `:error` when the
  resource's data layer can raise errors in expressions, else `:filter`.
  """
  @spec authorize_bulk_strategy(Manifest.Resource.t() | nil) :: :error | :filter | nil
  def authorize_bulk_strategy(%Manifest.Resource{
        custom: %{ash_rpc: %{authorize_bulk_strategy: s}}
      }),
      do: s

  def authorize_bulk_strategy(_), do: nil

  @doc group: "Relationships"
  @doc """
  The pagination the read action of a many-cardinality relationship to an
  exposed resource supports. `:none` for a manual, `no_attributes?` or
  `through` path relationship, which Ash never pages.
  """
  @spec relationship_pagination(Manifest.Relationship.t() | nil) ::
          :none | :offset | :keyset | :mixed
  def relationship_pagination(%Manifest.Relationship{custom: %{ash_rpc: %{pagination: p}}}), do: p
  def relationship_pagination(_), do: :none

  @doc group: "Relationships"
  @doc """
  The read action of a many-cardinality relationship to an exposed resource:
  the relationship's own, else for a `through` path the last relationship's,
  else the destination's primary read.
  """
  @spec relationship_read_action(Manifest.Relationship.t() | nil) :: atom() | nil
  def relationship_read_action(%Manifest.Relationship{custom: %{ash_rpc: %{read_action: a}}}),
    do: a

  def relationship_read_action(_), do: nil

  @doc group: "Types"
  @doc """
  True for the definition of a custom type with declared fields
  (`c:AshRpc.MappingSource.custom_type_fields/1`), which decoration marks with
  `custom.ash_rpc.custom_type: true`.
  """
  @spec custom_type?(Manifest.Type.t() | nil) :: boolean()
  def custom_type?(%Manifest.Type{custom: %{ash_rpc: %{custom_type: true}}}), do: true
  def custom_type?(_), do: false

  @doc group: "Types"
  @doc "Reverse client names of a type's fields."
  @spec type_client_field_names(Manifest.Type.t() | nil) :: %{String.t() => atom()}
  def type_client_field_names(%Manifest.Type{custom: %{ash_rpc: %{client_field_names: m}}}),
    do: m

  def type_client_field_names(_), do: %{}

  @doc group: "Types"
  @doc "Reverse client names of a union's members."
  @spec type_client_member_names(Manifest.Type.t() | nil) :: %{String.t() => atom()}
  def type_client_member_names(%Manifest.Type{custom: %{ash_rpc: %{client_member_names: m}}}),
    do: m

  def type_client_member_names(_), do: %{}

  @doc group: "Types"
  @doc "Forward client names of a type's fields."
  @spec type_field_names(Manifest.Type.t() | nil) :: %{atom() => String.t()}
  def type_field_names(%Manifest.Type{custom: %{ash_rpc: %{field_names: m}}}), do: m
  def type_field_names(_), do: %{}

  @doc group: "Types"
  @doc "Forward client names of a union's members."
  @spec type_member_names(Manifest.Type.t() | nil) :: %{atom() => String.t()}
  def type_member_names(%Manifest.Type{} = type),
    do: type |> type_client_member_names() |> invert()

  def type_member_names(_), do: %{}

  @doc group: "Types"
  @doc """
  Forward client-name overrides of a type's fields, from
  `c:AshRpc.MappingSource.type_field_names/1` or `client_name:` specs.
  """
  @spec type_field_name_overrides(Manifest.Type.t() | nil) :: %{atom() => String.t()}
  def type_field_name_overrides(%Manifest.Type{custom: %{ash_rpc: %{field_name_overrides: m}}}),
    do: m

  def type_field_name_overrides(_), do: %{}

  @doc group: "Types"
  @doc """
  `{forward, reverse}` client-name overrides of a type, or `nil` when it has
  none (no mapping-source overrides or `client_name:` specs, or undecorated).
  """
  @spec type_field_name_overrides_pair(Manifest.Type.t() | nil) ::
          {%{atom() => String.t()}, %{String.t() => atom()}} | nil
  def type_field_name_overrides_pair(%Manifest.Type{
        custom: %{ash_rpc: %{field_name_overrides: fwd, reverse_field_name_overrides: rev}}
      }),
      do: {fwd, rev}

  def type_field_name_overrides_pair(_), do: nil

  # Actions: entrypoint actions, as in `AshRpc.Manifest.action_lookup/1`.
  @doc group: "Actions"
  @doc """
  An entrypoint action's return classification, computed at decoration:
  `{:ok, kind, detail}` (`:resource`, `:typed_map`, `:unconstrained_map`, …)
  or `{:error, reason}`.
  """
  @spec action_return_classification(Manifest.Action.t() | nil) :: tuple() | nil
  def action_return_classification(%Manifest.Action{
        custom: %{ash_rpc: %{return_classification: c}}
      }),
      do: c

  def action_return_classification(_), do: nil

  @doc group: "Actions"
  @doc "Reverse client names of an entrypoint action's inputs."
  @spec action_expected_input_keys(Manifest.Action.t() | nil) :: %{String.t() => atom()} | nil
  def action_expected_input_keys(%Manifest.Action{custom: %{ash_rpc: %{expected_input_keys: m}}}),
    do: m

  def action_expected_input_keys(_), do: nil

  @doc group: "Actions"
  @doc "An entrypoint action's decorated input types by input name (`nil` for an untyped input)."
  @spec action_input_field_types(Manifest.Action.t() | nil) ::
          %{atom() => Manifest.Type.t() | nil} | nil
  def action_input_field_types(%Manifest.Action{custom: %{ash_rpc: %{input_field_types: m}}}),
    do: m

  def action_input_field_types(_), do: nil

  @doc group: "Entrypoints"
  @doc """
  Forward client names of an `AshRpc.Entrypoint`'s exposed metadata fields;
  `%{}` before decoration.
  """
  @spec entrypoint_metadata_field_names(AshRpc.Entrypoint.t() | nil) :: %{atom() => String.t()}
  def entrypoint_metadata_field_names(%AshRpc.Entrypoint{client_metadata_field_names: m})
      when is_map(m),
      do: invert(m)

  def entrypoint_metadata_field_names(_), do: %{}

  # Decoration raises NameCollisionError on duplicate client names, so every
  # stored reverse map is a bijection.
  defp invert(map), do: Map.new(map, fn {k, v} -> {v, k} end)
end
