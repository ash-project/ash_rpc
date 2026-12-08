# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.IntrospectionTest do
  use ExUnit.Case, async: true

  alias AshRpc.Introspection

  setup_all do
    manifest =
      AshRpc.Test.ManifestBuilder.generate!([
        {AshRpc.Test.Post, :read},
        {AshRpc.Test.Post, :read_unviewed},
        {AshRpc.Test.Comment, :offset_only},
        {AshRpc.Test.Comment, :keyset_only},
        {AshRpc.Test.Comment, :default_limited},
        {AshRpc.Test.Post, :word_count},
        {AshRpc.Test.Catalog, :struct_summary},
        {AshRpc.Test.Catalog, :struct_summaries}
      ])

    %{manifest: manifest, actions: Ash.Info.Manifest.action_lookup(manifest)}
  end

  test "pagination predicates", %{actions: actions} do
    read = actions[{AshRpc.Test.Post, :read}]
    # Ash gives default read actions optional pagination.
    assert Introspection.action_supports_pagination?(read)
    refute Introspection.action_requires_pagination?(read)
  end

  test "offset, keyset and countable predicates on paginated actions", %{actions: actions} do
    offset_only = actions[{AshRpc.Test.Comment, :offset_only}]
    assert Introspection.action_supports_offset_pagination?(offset_only)
    refute Introspection.action_supports_keyset_pagination?(offset_only)
    assert Introspection.action_supports_countable?(offset_only)

    keyset_only = actions[{AshRpc.Test.Comment, :keyset_only}]
    refute Introspection.action_supports_offset_pagination?(keyset_only)
    assert Introspection.action_supports_keyset_pagination?(keyset_only)
  end

  test "an unpaginated action answers false to every pagination predicate", %{actions: actions} do
    for action <- [
          actions[{AshRpc.Test.Post, :read_unviewed}],
          actions[{AshRpc.Test.Post, :word_count}]
        ] do
      refute Introspection.action_supports_pagination?(action)
      refute Introspection.action_supports_offset_pagination?(action)
      refute Introspection.action_supports_keyset_pagination?(action)
      refute Introspection.action_requires_pagination?(action)
      refute Introspection.action_supports_countable?(action)
      refute Introspection.action_has_default_limit?(action)
    end
  end

  test "a default limit is seen only on an action that sets one", %{actions: actions} do
    default_limited = actions[{AshRpc.Test.Comment, :default_limited}]
    assert Introspection.action_requires_pagination?(default_limited)
    assert Introspection.action_has_default_limit?(default_limited)

    for name <- [:offset_only, :keyset_only] do
      refute Introspection.action_has_default_limit?(actions[{AshRpc.Test.Comment, name}]),
             "#{name} has no default limit"
    end
  end

  test "return classification of a primitive generic action", %{manifest: m, actions: actions} do
    action = actions[{AshRpc.Test.Post, :word_count}]

    assert Introspection.compute_return_classification(action, Ash.Info.Manifest.type_lookup(m)) ==
             {:error, :not_field_selectable_type}
  end

  test "a :struct with fields and no instance_of classifies as a typed map",
       %{manifest: m, actions: actions} do
    lookup = Ash.Info.Manifest.type_lookup(m)

    assert {:ok, :typed_map, fields} =
             Introspection.compute_return_classification(
               actions[{AshRpc.Test.Catalog, :struct_summary}],
               lookup
             )

    assert Enum.map(fields, & &1.name) == [:title, :word_count, :published]

    assert {:ok, :array_of_typed_map, item_fields} =
             Introspection.compute_return_classification(
               actions[{AshRpc.Test.Catalog, :struct_summaries}],
               lookup
             )

    assert Enum.map(item_fields, & &1.name) == [:title, :word_count]
  end

  test "metadata helpers" do
    metadata = %{metadata: [%{name: :total_count}]}
    assert Introspection.get_exposed_metadata_fields(%{show_metadata: false}, metadata) == []
    refute Introspection.metadata_enabled?([])
    assert Introspection.metadata_enabled?([:x])
  end

  test "ash_resource?/1" do
    assert Introspection.ash_resource?(AshRpc.Test.Post)
    refute Introspection.ash_resource?(String)
    refute Introspection.ash_resource?(nil)
  end

  test "embedded_resource?/1" do
    assert Introspection.embedded_resource?(AshRpc.Test.PostSettings)
    refute Introspection.embedded_resource?(AshRpc.Test.Post)
    refute Introspection.embedded_resource?(String)
    refute Introspection.embedded_resource?("AshRpc.Test.PostSettings")
  end

  test "resource_instance_of?/1" do
    assert Introspection.resource_instance_of?(instance_of: AshRpc.Test.Post)
    assert Introspection.resource_instance_of?(instance_of: AshRpc.Test.PostSettings)
    refute Introspection.resource_instance_of?(instance_of: String)
    refute Introspection.resource_instance_of?([])
    refute Introspection.resource_instance_of?(nil)
  end

  describe "untyped structs" do
    alias Ash.Info.Manifest.{Argument, Field, Relationship, Resource, Type}

    @plain %Type{
      kind: :struct,
      name: "PlainSession",
      module: Ash.Type.Struct,
      instance_of: AshRpc.Test.PlainSession
    }
    @bare %Type{kind: :struct, name: "Struct", module: Ash.Type.Struct}
    @string %Type{kind: :string, name: "String", module: Ash.Type.String}
    @none %{resource_lookup: %{}, type_lookup: %{}}

    defp resource(module, fields, rels \\ %{}, exposed? \\ true),
      do: %Resource{
        module: module,
        fields: fields,
        relationships: rels,
        custom: %{ash_rpc: %{exposed: exposed?}}
      }

    defp attr(name, type), do: %Field{name: name, kind: :attribute, type: type}

    test "untyped_struct?/1" do
      assert Introspection.untyped_struct?(@plain)
      assert Introspection.untyped_struct?(@bare)
      # An empty field list types only an Ash type (an empty TypedStruct): without
      # `instance_of`, or with a plain struct module, a returned struct's fields would leak.
      assert Introspection.untyped_struct?(%Type{@bare | fields: []})
      assert Introspection.untyped_struct?(%Type{@plain | fields: []})

      refute Introspection.untyped_struct?(%Type{
               @bare
               | fields: [],
                 instance_of: AshRpc.Test.EmptyStats
             })

      refute Introspection.untyped_struct?(%Type{
               @bare
               | fields: [],
                 instance_of: AshRpc.Test.Post
             })

      refute Introspection.untyped_struct?(%Type{@bare | fields: [%{name: :a, type: @string}]})
      refute Introspection.untyped_struct?(%Type{@plain | instance_of: AshRpc.Test.Post})
      refute Introspection.untyped_struct?(%Type{kind: :map, module: Ash.Type.Map})
      refute Introspection.untyped_struct?(%Type{kind: :term, module: Ash.Type.Term})
      refute Introspection.untyped_struct?(nil)
    end

    test "a :struct whose instance_of is an Ash type is untyped and keeps instance_of" do
      typed = %Type{@bare | name: "TaskStats", instance_of: AshRpc.Test.TaskStats}

      assert Introspection.untyped_struct?(typed)

      assert {[], %Type{instance_of: AshRpc.Test.TaskStats}} =
               Introspection.find_untyped_struct(typed, @none)
    end

    test "find_untyped_root/2 returns the first root that reaches one, root prefixed" do
      roots = [
        {"argument :name", @string, "accepts"},
        {"argument :sessions", %Type{kind: :array, item_type: @plain}, "accepts"},
        {"returns", @bare, "returns"}
      ]

      assert Introspection.find_untyped_root(roots, @none) ==
               {["argument :sessions", []], @plain, "accepts"}

      assert Introspection.find_untyped_root([{"returns", nil, "returns"}], @none) == nil
    end

    test "the node itself, array items, typed fields, tuple elements and union members" do
      assert Introspection.find_untyped_struct(@plain, @none) == {[], @plain}

      assert Introspection.find_untyped_struct(%Type{kind: :array, item_type: @plain}, @none) ==
               {[[]], @plain}

      map = %Type{
        kind: :map,
        module: Ash.Type.Map,
        fields: [%{name: :label, type: @string}, %{name: :session, type: @plain}]
      }

      assert Introspection.find_untyped_struct(map, @none) == {[:session], @plain}

      tuple = %Type{
        kind: :tuple,
        module: Ash.Type.Tuple,
        element_types: [%{name: :s, type: @bare}]
      }

      assert Introspection.find_untyped_struct(tuple, @none) == {[:s], @bare}

      union = %Type{
        kind: :union,
        module: Ash.Type.Union,
        members: [%{name: :label, type: @string}, %{name: :session, type: @plain}]
      }

      assert Introspection.find_untyped_struct(union, @none) == {[:session], @plain}

      clean = %Type{kind: :array, item_type: %Type{map | fields: [%{name: :l, type: @string}]}}
      assert Introspection.find_untyped_struct(clean, @none) == nil
    end

    test "named types, and recursive named types terminate" do
      named = %Type{@plain | module: MyApp.SessionType}
      lookups = %{@none | type_lookup: %{MyApp.SessionType => named}}
      ref = %Type{kind: :type_ref, module: MyApp.SessionType}
      assert Introspection.find_untyped_struct(ref, lookups) == {[], named}

      tree_ref = %Type{kind: :type_ref, module: MyApp.Tree}

      tree = %Type{
        kind: :map,
        module: MyApp.Tree,
        fields: [
          %{name: :label, type: @string},
          %{name: :children, type: %Type{kind: :array, item_type: tree_ref}}
        ]
      }

      tree_lookups = %{@none | type_lookup: %{MyApp.Tree => tree}}
      assert Introspection.find_untyped_struct(tree_ref, tree_lookups) == nil
    end

    test "resource fields, calculation arguments, exposed relationships, cycles" do
      calc = %Field{
        name: :score,
        kind: :calculation,
        type: @string,
        arguments: [%Argument{name: :token, type: @plain}]
      }

      a = resource(MyApp.A, %{score: calc})
      node = %Type{kind: :resource, module: MyApp.A, resource_module: MyApp.A}

      assert Introspection.find_untyped_struct(node, %{@none | resource_lookup: %{MyApp.A => a}}) ==
               {[:score, :token], @plain}

      b = resource(MyApp.B, %{session: attr(:session, @plain)})
      rel = %Relationship{name: :bs, cardinality: :many, destination: MyApp.B}
      a = resource(MyApp.A, %{}, %{bs: rel})
      lookups = %{@none | resource_lookup: %{MyApp.A => a, MyApp.B => b}}
      assert Introspection.find_untyped_struct(node, lookups) == {[:bs, :session], @plain}

      unexposed = %{
        lookups
        | resource_lookup: %{MyApp.A => a, MyApp.B => resource(MyApp.B, b.fields, %{}, false)}
      }

      assert Introspection.find_untyped_struct(node, unexposed) == nil

      back = %Relationship{name: :a, cardinality: :one, destination: MyApp.A}

      cycle = %{
        @none
        | resource_lookup: %{MyApp.A => a, MyApp.B => resource(MyApp.B, %{}, %{a: back})}
      }

      assert Introspection.find_untyped_struct(node, cycle) == nil
    end

    test "fields are walked in name order" do
      # More than 32 keys, so the map itself iterates in hash order.
      names = for i <- 10..49, do: String.to_atom("f#{i}")
      fields = Map.new(names, &{&1, attr(&1, @plain)})
      lookups = %{@none | resource_lookup: %{MyApp.A => resource(MyApp.A, fields)}}
      node = %Type{kind: :resource, module: MyApp.A, resource_module: MyApp.A}
      assert Introspection.find_untyped_struct(node, lookups) == {[:f10], @plain}
    end

    test "embedded resource nodes, missing resources and nil field types" do
      emb =
        resource(MyApp.E, %{session: attr(:session, @plain), note: attr(:note, nil)}, %{}, false)

      node = %Type{kind: :embedded_resource, module: MyApp.E, resource_module: MyApp.E}

      assert Introspection.find_untyped_struct(node, %{@none | resource_lookup: %{MyApp.E => emb}}) ==
               {[:session], @plain}

      assert Introspection.find_untyped_struct(node, @none) == nil
      assert Introspection.find_untyped_struct(nil, @none) == nil
    end

    test "a standalone embedded entry falls back to its own resource definition" do
      emb = resource(MyApp.E, %{session: attr(:session, @plain)}, %{}, false)

      node = %Type{
        kind: :embedded_resource,
        module: MyApp.E,
        resource_module: MyApp.E,
        resource: emb
      }

      assert Introspection.find_untyped_struct(node, @none) == {[:session], @plain}
    end

    defp custom(module, constraints \\ []),
      do: %Type{kind: :unknown, name: inspect(module), module: module, constraints: constraints}

    test "a map-like custom type without fields is found at its node" do
      assert {[], %Type{kind: :unknown, module: AshRpc.Test.Palette}} =
               Introspection.find_untyped_struct(custom(AshRpc.Test.Palette), @none)

      # Composite with `:string` storage is map-like too.
      assert {[], %Type{kind: :unknown, module: AshRpc.Test.CompositeOnly}} =
               Introspection.find_untyped_struct(custom(AshRpc.Test.CompositeOnly), @none)

      wrapped = %Type{
        kind: :map,
        name: "Map",
        module: Ash.Type.Map,
        fields: [%{name: :wrap, type: custom(AshRpc.Test.PlainPoint)}]
      }

      assert {[:wrap], %Type{module: AshRpc.Test.PlainPoint}} =
               Introspection.find_untyped_struct(wrapped, @none)

      for type <- [
            custom(AshRpc.Test.Trail),
            custom(String),
            custom(AshRpc.Test.NoSuchType),
            %Type{kind: :unknown, name: "Unknown", module: nil}
          ],
          do: assert(Introspection.find_untyped_struct(type, @none) == nil, inspect(type))
    end

    test "map-likeness uses the constraints at the use" do
      assert {[], %Type{module: AshRpc.Test.StorageSwitch}} =
               Introspection.find_untyped_struct(
                 custom(AshRpc.Test.StorageSwitch, as_map?: true),
                 @none
               )

      assert Introspection.find_untyped_struct(
               custom(AshRpc.Test.StorageSwitch, as_map?: false),
               @none
             ) == nil

      # A NewType over a custom type is an `:unknown` named type: the ref's
      # constraints (those where it is used) decide.
      lookups = %{
        @none
        | type_lookup: %{
            AshRpc.Test.StorageSwitchNewType => custom(AshRpc.Test.StorageSwitchNewType)
          }
      }

      ref = fn constraints ->
        %Type{
          kind: :type_ref,
          name: "StorageSwitchNewType",
          module: AshRpc.Test.StorageSwitchNewType,
          constraints: constraints
        }
      end

      assert {[], %Type{module: AshRpc.Test.StorageSwitchNewType, constraints: [as_map?: true]}} =
               Introspection.find_untyped_struct(ref.(as_map?: true), lookups)

      assert Introspection.find_untyped_struct(ref.(as_map?: false), lookups) == nil
    end

    test "a declared custom type is walked through its definition" do
      definition = %Type{
        kind: :map,
        name: "PlainPoint",
        module: AshRpc.Test.PlainPoint,
        fields: [
          %{name: :label, type: %Type{kind: :string, module: Ash.Type.String}},
          %{name: :point, type: @plain}
        ]
      }

      ref = %Type{kind: :type_ref, name: "PlainPoint", module: AshRpc.Test.PlainPoint}
      lookups = %{@none | type_lookup: %{AshRpc.Test.PlainPoint => definition}}

      assert Introspection.find_untyped_struct(ref, lookups) == {[:point], @plain}

      recursive = %Type{
        kind: :map,
        name: "RecursivePoint",
        module: AshRpc.Test.RecursivePoint,
        fields: [
          %{
            name: :next,
            type: %Type{
              kind: :type_ref,
              name: "RecursivePoint",
              module: AshRpc.Test.RecursivePoint
            }
          }
        ]
      }

      recursive_ref = %Type{
        kind: :type_ref,
        name: "RecursivePoint",
        module: AshRpc.Test.RecursivePoint
      }

      assert Introspection.find_untyped_struct(recursive_ref, %{
               @none
               | type_lookup: %{AshRpc.Test.RecursivePoint => recursive}
             }) == nil
    end

    test "a raising composite?/1 isn't rescued; storage is checked first" do
      assert_raise ArgumentError, "composite?/1 raised", fn ->
        Introspection.find_untyped_struct(custom(AshRpc.Test.RaisingPoint), @none)
      end

      assert {[], %Type{module: AshRpc.Test.MapRaisingPoint}} =
               Introspection.find_untyped_struct(custom(AshRpc.Test.MapRaisingPoint), @none)
    end
  end

  describe "find_type/4" do
    alias Ash.Info.Manifest.{Field, Resource, Type}
    alias AshRpc.Test.{Catalog, ManifestBuilder, MappingSource}

    @str %Type{kind: :string, name: "String", module: Ash.Type.String}
    @union %Type{
      kind: :union,
      name: "Union",
      module: Ash.Type.Union,
      members: [%{name: :text, type: %Type{kind: :string, module: Ash.Type.String}}]
    }
    @with_union %Type{
      kind: :map,
      name: "Map",
      module: Ash.Type.Map,
      fields: [%{name: :label, type: @str}, %{name: :choice, type: @union}]
    }

    defp union?(type), do: match?(%Type{kind: :union}, type)
    defp never(_type), do: false

    # Lookups from a decorated manifest of `Catalog` actions.
    defp decorated_lookups(actions) do
      manifest =
        actions
        |> Enum.map(&%{resource: Catalog, action: &1, config: %{}})
        |> ManifestBuilder.generate!()
        |> AshRpc.Manifest.Decorator.decorate(MappingSource)

      actions_by_name = Ash.Info.Manifest.action_lookup(manifest)

      {%{
         resource_lookup: AshRpc.Manifest.resource_lookup(manifest),
         type_lookup: AshRpc.Manifest.type_lookup(manifest)
       }, &Map.fetch!(actions_by_name, {Catalog, &1})}
    end

    test "returns the first matching node and its path" do
      assert Introspection.find_type(@with_union, @none, &union?/1) ==
               {:match, [:choice], @union}

      assert Introspection.find_type(
               %Type{kind: :array, item_type: @with_union},
               @none,
               &union?/1
             ) ==
               {:match, [[], :choice], @union}
    end

    test "the root node itself can match" do
      assert Introspection.find_type(@union, @none, &union?/1) == {:match, [], @union}
    end

    test "a matching node is not descended into" do
      emb = %Resource{
        module: MyApp.E,
        fields: %{choice: %Field{name: :choice, kind: :attribute, type: @union}},
        relationships: %{},
        custom: %{ash_rpc: %{exposed: false}}
      }

      node = %Type{kind: :embedded_resource, module: MyApp.E, resource_module: MyApp.E}
      map = %Type{@with_union | fields: [%{name: :meta, type: node}]}
      lookups = %{@none | resource_lookup: %{MyApp.E => emb}}

      # The union is reachable through the resource ...
      assert Introspection.find_type(map, lookups, &union?/1) ==
               {:match, [:meta, :choice], @union}

      # ... but a matcher for both stops at the resource.
      assert Introspection.find_type(map, lookups, &(Type.resource_kind?(&1) or union?(&1))) ==
               {:match, [:meta], node}
    end

    test "nil and a tree without a match return nil" do
      assert Introspection.find_type(nil, @none, &union?/1) == nil

      assert Introspection.find_type(
               %Type{@with_union | fields: [%{name: :l, type: @str}]},
               @none,
               &union?/1
             ) == nil
    end

    test "rejects unknown options and cycles: values" do
      assert_raise ArgumentError, ~r/unknown keys \[:cycle\]/, fn ->
        Introspection.find_type(@str, @none, &never/1, cycle: :report)
      end

      assert_raise ArgumentError, "expected cycles: to be :skip or :report, got: :raise", fn ->
        Introspection.find_type(@str, @none, &never/1, cycles: :raise)
      end
    end

    test "a :struct instance_of a resource is a resource node in a decorated manifest" do
      {_lookups, action} = decorated_lookups([:assign])
      %{type: type} = Enum.find(action.(:assign).inputs, &(&1.name == :assignee))

      assert Type.resource_kind?(type)
      assert Type.effective_resource(type) == AshRpc.Test.Author
    end

    test "named types are walked through their definition; recursion is skipped or reported" do
      {lookups, action} = decorated_lookups([:tree_result])
      ref = action.(:tree_result).returns

      assert %Type{kind: :type_ref, module: AshRpc.Test.TreeNode} = ref

      assert {:match, [:label], %Type{kind: :string}} =
               Introspection.find_type(ref, lookups, &match?(%Type{kind: :string}, &1))

      assert Introspection.find_type(ref, lookups, &never/1) == nil
      assert Introspection.find_type(ref, lookups, &never/1, cycles: :skip) == nil

      assert {:cycle, [:children, []], %Type{kind: :type_ref, module: AshRpc.Test.TreeNode}} =
               Introspection.find_type(ref, lookups, &never/1, cycles: :report)
    end

    test "a named type used on two branches is not a cycle" do
      point_ref = %Type{kind: :type_ref, name: "Point", module: MyApp.Point}

      point = %Type{
        kind: :map,
        name: "Point",
        module: MyApp.Point,
        fields: [%{name: :x, type: @str}]
      }

      pair = %Type{
        kind: :map,
        module: Ash.Type.Map,
        fields: [%{name: :from, type: point_ref}, %{name: :to, type: point_ref}]
      }

      lookups = %{@none | type_lookup: %{MyApp.Point => point}}

      assert Introspection.find_type(pair, lookups, &never/1, cycles: :report) == nil

      # A cycle through another named type is reported at the ref that closes it.
      a_ref = %Type{kind: :type_ref, name: "A", module: MyApp.A}
      b_ref = %Type{kind: :type_ref, name: "B", module: MyApp.B}

      cyclic = %{
        @none
        | type_lookup: %{
            MyApp.A => %Type{kind: :map, module: MyApp.A, fields: [%{name: :b, type: b_ref}]},
            MyApp.B => %Type{kind: :map, module: MyApp.B, fields: [%{name: :a, type: a_ref}]}
          }
      }

      assert Introspection.find_type(a_ref, cyclic, &never/1, cycles: :report) ==
               {:cycle, [:b, :a], a_ref}
    end

    test "recursion through a resource is reported only when entered at the named type" do
      # MyApp.A -> embedded MyApp.R -> MyApp.A
      a_ref = %Type{kind: :type_ref, name: "A", module: MyApp.A}
      r_node = %Type{kind: :embedded_resource, module: MyApp.R, resource_module: MyApp.R}

      r = %Resource{
        module: MyApp.R,
        fields: %{a: %Field{name: :a, kind: :attribute, type: a_ref}},
        relationships: %{},
        custom: %{ash_rpc: %{exposed: false}}
      }

      lookups = %{
        @none
        | resource_lookup: %{MyApp.R => r},
          type_lookup: %{
            MyApp.A => %Type{kind: :map, module: MyApp.A, fields: [%{name: :r, type: r_node}]}
          }
      }

      root = fn fields ->
        %Type{
          kind: :map,
          module: Ash.Type.Map,
          fields: Enum.map(fields, fn {name, type} -> %{name: name, type: type} end)
        }
      end

      assert Introspection.find_type(root.(x: a_ref, y: r_node), lookups, &never/1,
               cycles: :report
             ) == {:cycle, [:x, :r, :a], a_ref}

      # Entered at the resource, the cycle closes at the walked resource, and
      # the named type, walked by then, is skipped where it is met again.
      assert Introspection.find_type(root.(x: r_node, y: a_ref), lookups, &never/1,
               cycles: :report
             ) == nil

      # A matcher for resources stops at the resource before the cycle closes.
      assert Introspection.find_type(root.(x: a_ref, y: r_node), lookups, &Type.resource_kind?/1,
               cycles: :report
             ) == {:match, [:x, :r], r_node}
    end

    test "a declared custom type is walked through its definition" do
      {lookups, action} = decorated_lookups([:string_keyed_palette_box])
      %Type{fields: [%{name: :palette, type: ref}]} = action.(:string_keyed_palette_box).returns

      assert %Type{kind: :type_ref, module: AshRpc.Test.Palette} = ref

      assert %Type{kind: :map, custom: %{ash_rpc: %{custom_type: true}}} =
               Introspection.named_type_definition(lookups.type_lookup, AshRpc.Test.Palette)

      assert {:match, [:palette, :primary], %Type{kind: :string}} =
               Introspection.find_type(
                 action.(:string_keyed_palette_box).returns,
                 lookups,
                 &match?(%Type{kind: :string}, &1)
               )
    end

    test "find_type_root/4 returns the first root that hits, root prefixed and tagged" do
      tree_ref = %Type{kind: :type_ref, name: "Tree", module: MyApp.Tree}

      tree = %Type{
        kind: :map,
        module: MyApp.Tree,
        fields: [%{name: :children, type: %Type{kind: :array, item_type: tree_ref}}]
      }

      lookups = %{@none | type_lookup: %{MyApp.Tree => tree}}

      roots = [
        {"argument :label", @str, :accepts},
        {"returns", @with_union, :returns},
        {"metadata", tree_ref, :meta}
      ]

      assert Introspection.find_type_root(roots, lookups, &union?/1) ==
               {:match, ["returns", :choice], @union, :returns}

      cyclic_roots = [{"argument :label", @str, :accepts}, {"metadata", tree_ref, :meta}]

      assert Introspection.find_type_root(cyclic_roots, lookups, &union?/1, cycles: :report) ==
               {:cycle, ["metadata", :children, []], tree_ref, :meta}

      assert Introspection.find_type_root(roots, lookups, &never/1) == nil
      assert Introspection.find_type_root([], lookups, &union?/1) == nil
    end
  end

  describe "untyped data" do
    alias Ash.Info.Manifest.Type

    @map %Type{kind: :map, name: "Map", module: Ash.Type.Map}
    @term %Type{kind: :term, name: "Term", module: Ash.Type.Term}
    @str %Type{kind: :string, name: "String", module: Ash.Type.String}

    test "untyped_data_type?/2: unconstrained maps, Ash.Type.Term, arrays and named types of them" do
      shaped = %Type{@map | fields: [%{name: :a, type: @str}]}

      lookup = %{
        MyApp.Blob => %Type{@map | module: MyApp.Blob},
        MyApp.Shaped => %Type{shaped | module: MyApp.Shaped}
      }

      for type <- [
            @map,
            %Type{@map | fields: []},
            @term,
            %Type{kind: :array, item_type: @map},
            %Type{kind: :array, item_type: @term},
            %Type{kind: :type_ref, module: MyApp.Blob}
          ],
          do: assert(Introspection.untyped_data_type?(type, lookup), inspect(type))

      for type <- [
            shaped,
            %Type{kind: :type_ref, module: MyApp.Shaped},
            %Type{kind: :term, name: "Vector", module: Ash.Type.Vector},
            %Type{kind: :struct, name: "Struct", module: Ash.Type.Struct},
            %Type{kind: :array, item_type: @str},
            @str,
            nil
          ],
          do: refute(Introspection.untyped_data_type?(type, lookup), inspect(type))
    end
  end

  describe "filter_value_kind/2 and filter_operator_allowed?/3" do
    setup do
      rt = AshRpc.Runtime.from_manifest(AshRpc.Test.ManifestBuilder.manifest())
      type = fn resource, field -> rt.resource_lookup[resource].fields[field].type end
      %{rt: rt, type: type}
    end

    test "records: embedded resources, resources and arrays of them", %{rt: rt, type: type} do
      for {resource, field} <- [
            {AshRpc.Test.Post, :settings},
            {AshRpc.Test.Post, :self_post},
            {AshRpc.Test.Project, :history}
          ] do
        t = type.(resource, field)
        assert Introspection.filter_value_kind(t, rt) == :record, inspect(field)
        assert Introspection.filter_operator_allowed?(t, :is_nil, rt)
        refute Introspection.filter_operator_allowed?(t, :==, rt)
        refute Introspection.filter_operator_allowed?(t, :eq, rt)
        refute Introspection.filter_operator_allowed?(t, :in, rt)
      end
    end

    test "structured values take equality but no ordering", %{rt: rt, type: type} do
      for {resource, field} <- [
            {AshRpc.Test.Widget, :content},
            {AshRpc.Test.Widget, :status},
            {AshRpc.Test.Widget, :attachments},
            {AshRpc.Test.Place, :options},
            {AshRpc.Test.Place, :coordinates},
            {AshRpc.Test.Post, :stats}
          ] do
        t = type.(resource, field)
        assert Introspection.filter_value_kind(t, rt) == :structured, inspect(field)

        for op <- [:==, :!=, :in, :has, :is_nil],
            do: assert(Introspection.filter_operator_allowed?(t, op, rt))

        for op <- [:<, :>, :<=, :>=, :less_than, :greater_than_or_equal],
            do: refute(Introspection.filter_operator_allowed?(t, op, rt))
      end
    end

    test "a union whose every member is a record is a record", %{rt: rt} do
      record = %Ash.Info.Manifest.Type{kind: :embedded_resource, module: AshRpc.Test.PostSettings}

      union = %Ash.Info.Manifest.Type{
        kind: :union,
        module: Ash.Type.Union,
        members: [%{name: :settings, type: record}]
      }

      assert Introspection.filter_value_kind(union, rt) == :record
    end

    test "scalars take every operator", %{rt: rt, type: type} do
      t = type.(AshRpc.Test.Post, :view_count)
      assert Introspection.filter_value_kind(t, rt) == :scalar
      assert Introspection.filter_operator_allowed?(t, :<, rt)
    end
  end

  describe "filter_operator_value_type/2" do
    setup do
      rt = AshRpc.Runtime.from_manifest(AshRpc.Test.ManifestBuilder.manifest())
      field = fn resource, name -> rt.resource_lookup[resource].fields[name] end
      %{field: field}
    end

    test "an operator takes the field's type, by filter key or manifest name", %{field: field} do
      title = field.(AshRpc.Test.Post, :title)

      for op <- [:eq, :equals, :==, :not_eq, :<] do
        assert Introspection.filter_operator_value_type(title, op) == title.type, inspect(op)
      end
    end

    test "a list operator takes a list of the field's type", %{field: field} do
      title = field.(AshRpc.Test.Post, :title)

      assert Introspection.filter_operator_value_type(title, :in) ==
               %Ash.Info.Manifest.Type{kind: :array, item_type: title.type, constraints: []}
    end

    test "has takes one element of an array field", %{field: field} do
      breaks = field.(AshRpc.Test.Project, :breaks)

      assert Introspection.filter_operator_value_type(breaks, :has) == breaks.type.item_type
    end

    test "intersects takes the array field's own type", %{field: field} do
      breaks = field.(AshRpc.Test.Project, :breaks)

      assert Introspection.filter_operator_value_type(breaks, :intersects) ==
               %Ash.Info.Manifest.Type{
                 kind: :array,
                 item_type: breaks.type.item_type,
                 constraints: []
               }
    end

    test "an operator with a concrete type takes that type", %{field: field} do
      title = field.(AshRpc.Test.Post, :title)

      assert Introspection.filter_operator_value_type(title, :is_nil) ==
               {:concrete, Ash.Type.Boolean}

      assert Introspection.filter_operator_value_type(title, :contains) ==
               {:concrete, Ash.Type.String}
    end

    test "an operator the field doesn't have is nil", %{field: field} do
      assert Introspection.filter_operator_value_type(field.(AshRpc.Test.Post, :title), :bogus) ==
               nil

      assert Introspection.filter_operator_value_type(field.(AshRpc.Test.Post, :title), :has) ==
               nil
    end
  end

  describe "sort_field_status/3 and sortable_field?/3" do
    setup do
      %{rt: AshRpc.Runtime.from_manifest(AshRpc.Test.ManifestBuilder.manifest())}
    end

    test "attributes, aggregates and argument-free calculations are sortable", %{rt: rt} do
      for field <- [:title, :view_count, :comment_count, :title_length] do
        assert Introspection.sort_field_status(AshRpc.Test.Post, field, rt) == :sortable,
               inspect(field)

        assert Introspection.sortable_field?(AshRpc.Test.Post, field, rt)
      end
    end

    test "a calculation with a required argument is unsortable", %{rt: rt} do
      assert Introspection.sort_field_status(AshRpc.Test.Post, :excerpt, rt) ==
               {:unsortable, :requires_arguments}

      refute Introspection.sortable_field?(AshRpc.Test.Post, :excerpt, rt)
    end

    test "a relationship to an exposed resource is unsortable", %{rt: rt} do
      for field <- [:author, :comments] do
        assert Introspection.sort_field_status(AshRpc.Test.Post, field, rt) ==
                 {:unsortable, :relationship}
      end
    end

    test "a field the manifest marks unsortable is unsortable", %{rt: rt} do
      rt = put_in(rt.resource_lookup[AshRpc.Test.Post].fields[:title].sortable?, false)

      assert Introspection.sort_field_status(AshRpc.Test.Post, :title, rt) ==
               {:unsortable, :not_sortable}
    end

    test "unknown: a relationship to an unexposed resource, a missing field, an unexposed resource",
         %{rt: rt} do
      assert Introspection.sort_field_status(AshRpc.Test.Post, :secrets, rt) == :unknown
      assert Introspection.sort_field_status(AshRpc.Test.Post, :no_such_field, rt) == :unknown
      assert Introspection.sort_field_status(AshRpc.Test.Secret, :id, rt) == :unknown
      refute Introspection.sortable_field?(AshRpc.Test.Post, :secrets, rt)
    end
  end
end
