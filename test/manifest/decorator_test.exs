# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

# Mapping sources for the decoration checks: each delegates to
# AshRpc.Test.MappingSource and overrides one callback.
defmodule AshRpc.Manifest.DecoratorTest.Delegating do
  @moduledoc false
  defmacro __using__(_opts) do
    quote do
      @behaviour AshRpc.MappingSource
      @base AshRpc.Test.MappingSource
      def output_formatter, do: @base.output_formatter()
      def exposed_resource?(r), do: @base.exposed_resource?(r)
      def field_names(r), do: @base.field_names(r)
      def argument_names(r, a), do: @base.argument_names(r, a)
      def type_field_names(t), do: @base.type_field_names(t)
      def entrypoint(e), do: @base.entrypoint(e)
      def custom_type_fields(m), do: @base.custom_type_fields(m)

      defoverridable exposed_resource?: 1,
                     field_names: 1,
                     argument_names: 2,
                     type_field_names: 1,
                     entrypoint: 1
    end
  end
end

defmodule AshRpc.Manifest.DecoratorTest.AtomFieldOverride do
  @moduledoc false
  use AshRpc.Manifest.DecoratorTest.Delegating
  def field_names(AshRpc.Test.Post), do: %{title: :heading}
  def field_names(r), do: @base.field_names(r)
end

defmodule AshRpc.Manifest.DecoratorTest.StringKeyFieldOverride do
  @moduledoc false
  use AshRpc.Manifest.DecoratorTest.Delegating
  def field_names(AshRpc.Test.Post), do: %{"title" => "heading"}
  def field_names(r), do: @base.field_names(r)
end

defmodule AshRpc.Manifest.DecoratorTest.AtomArgOverride do
  @moduledoc false
  use AshRpc.Manifest.DecoratorTest.Delegating
  def argument_names(AshRpc.Test.Post, :word_count), do: %{text: :body}
  def argument_names(r, a), do: @base.argument_names(r, a)
end

defmodule AshRpc.Manifest.DecoratorTest.AtomTypeOverride do
  @moduledoc false
  use AshRpc.Manifest.DecoratorTest.Delegating
  def type_field_names(AshRpc.Test.PostStats), do: %{word_count_1: :wordCount1}
  def type_field_names(t), do: @base.type_field_names(t)
end

defmodule AshRpc.Manifest.DecoratorTest.StaleFieldOverride do
  @moduledoc false
  use AshRpc.Manifest.DecoratorTest.Delegating
  # :gone is not a Post field; its client name is the formatter's name of :title.
  def field_names(AshRpc.Test.Post), do: %{gone: "title", view_count: "views"}
  def field_names(r), do: @base.field_names(r)
end

defmodule AshRpc.Manifest.DecoratorTest.StaleArgOverride do
  @moduledoc false
  use AshRpc.Manifest.DecoratorTest.Delegating
  # :gone is not an input of :word_count; it maps to the same client name as :text.
  def argument_names(AshRpc.Test.Post, :word_count), do: %{text: "body", gone: "body"}
  def argument_names(r, a), do: @base.argument_names(r, a)
end

defmodule AshRpc.Manifest.DecoratorTest.UnexposedPost do
  @moduledoc false
  use AshRpc.Manifest.DecoratorTest.Delegating
  def exposed_resource?(AshRpc.Test.Post), do: false
  def exposed_resource?(r), do: @base.exposed_resource?(r)
end

defmodule AshRpc.Manifest.DecoratorTest.MapEntrypoint do
  @moduledoc false
  use AshRpc.Manifest.DecoratorTest.Delegating

  def entrypoint(%Ash.Info.Manifest.Entrypoint{}), do: %{name: "list_posts"}
end

defmodule AshRpc.Manifest.DecoratorTest do
  use ExUnit.Case, async: true

  alias Ash.Info.Manifest
  alias AshRpc.Manifest.{Custom, Decorator}

  setup_all do
    %{manifest: AshRpc.Test.ManifestBuilder.manifest()}
  end

  defp resource(m, mod), do: AshRpc.Manifest.resource_lookup(m)[mod]
  defp action(m, resource, name), do: AshRpc.Manifest.action_lookup(m)[{resource, name}]
  defp input_type(action, name), do: Enum.find(action.inputs, &(&1.name == name)).type

  test "manifest-level custom.ash_rpc", %{manifest: m} do
    rpc = AshRpc.Manifest.ash_rpc(m)
    assert rpc.mapping_source == AshRpc.Test.MappingSource
    refute Map.has_key?(rpc, :input_formatter)
    assert rpc.output_formatter == :camel_case

    assert %AshRpc.Entrypoint{resource: AshRpc.Test.Post, action: :read} =
             rpc.entrypoints["list_posts"]

    assert AshRpc.Manifest.entrypoint_lookup(m) == rpc.entrypoints
  end

  test "exposed resources carry precomputed names; overrides win", %{manifest: m} do
    author = resource(m, AshRpc.Test.Author)
    assert Custom.field_names(author)[:is_active?] == "isActive"
    assert Custom.field_names(author)[:name] == "name"
    assert Custom.field_names(author)[:posts] == "posts"
    assert Custom.original_field_name(author, "isActive") == :is_active?
    assert Custom.authorize_bulk_strategy(author) in [:error, :filter]
  end

  test "argument overrides are scoped per action", %{manifest: m} do
    post = resource(m, AshRpc.Test.Post)
    assert Custom.argument_name_overrides(post, :word_count) == %{text: "body"}
    assert Custom.original_argument_name(post, :word_count, "body") == :text
  end

  test "unexposed resources are left undecorated (strict exposure)", %{manifest: m} do
    refute Custom.exposed?(resource(m, AshRpc.Test.Secret))
  end

  test "unexposed domain resources used as struct inputs get formatter names", %{manifest: m} do
    voucher = resource(m, AshRpc.Test.Voucher)
    refute Custom.exposed?(voucher)

    assert Custom.field_names(voucher) == %{
             id: "id",
             voucher_code: "voucherCode",
             post_id: "postId"
           }

    assert Custom.field_name_overrides(voucher) == %{}
    refute Map.has_key?(resource(m, AshRpc.Test.Secret).custom, :ash_rpc)
  end

  test "embedded resources are decorated and in the resource lookup", %{manifest: m} do
    assert Custom.exposed?(resource(m, AshRpc.Test.PostSettings))
  end

  test "mapped types carry overrides", %{manifest: m} do
    type = AshRpc.Manifest.type_lookup(m)[AshRpc.Test.PostStats]

    assert Custom.type_field_name_overrides(type) == %{
             word_count_1: "wordCount1",
             is_featured?: "isFeatured"
           }
  end

  test "entrypoint actions carry expected input keys, field types and return classification",
       %{manifest: m} do
    action = AshRpc.Manifest.action_lookup(m)[{AshRpc.Test.Post, :word_count}]
    assert Custom.action_expected_input_keys(action) == %{"body" => :text}
    assert is_map(Custom.action_input_field_types(action))
    refute is_nil(Custom.action_return_classification(action))
  end

  test "custom {Mod, fun} output formatter" do
    m = AshRpc.Test.ManifestBuilder.build(output_formatter: {__MODULE__, :shout})

    author = resource(m, AshRpc.Test.Author)
    assert Custom.field_names(author)[:name] == "NAME"
    assert Custom.field_names(author)[:is_active?] == "isActive"
  end

  test "a formatter returning a non-string raises naming formatter and field" do
    assert_raise ArgumentError, ~r/#{inspect(__MODULE__)}.*:bad.*field :\w+/s, fn ->
      AshRpc.Test.ManifestBuilder.build(output_formatter: {__MODULE__, :bad})
    end
  end

  test "two fields formatting to the same client name raise" do
    assert_raise AshRpc.Manifest.NameCollisionError,
                 ~r/AshRpc.Test.Author.*:id and :name/s,
                 fn ->
                   AshRpc.Test.ManifestBuilder.build(output_formatter: {__MODULE__, :collide})
                 end
  end

  test "two action inputs formatting to one client name raise, naming the action" do
    assert_raise AshRpc.Manifest.NameCollisionError,
                 ~s(Client name collision in action :create_for_owner on AshRpc.Test.Post: ) <>
                   ~s(:title and :owner_id both map to "title"),
                 fn ->
                   AshRpc.Test.ManifestBuilder.build(
                     output_formatter: {__MODULE__, :owner_as_title}
                   )
                 end
  end

  test "two entrypoints with one wire name raise, naming the mapping source" do
    rows =
      for action <- [:read, :read_unviewed],
          do: %{
            resource: AshRpc.Test.Post,
            action: action,
            config: %{ash_rpc_test: %{name: "list_posts", opts: []}}
          }

    assert_raise ArgumentError,
                 ~s(duplicate wire entrypoint name "list_posts" from AshRpc.Test.MappingSource),
                 fn ->
                   rows
                   |> AshRpc.Test.ManifestBuilder.generate!()
                   |> Decorator.decorate(AshRpc.Test.MappingSource)
                 end
  end

  defp decorate_list_posts(entry_opts) do
    [
      %{
        resource: AshRpc.Test.Post,
        action: :read,
        config: %{ash_rpc_test: %{name: "list_posts", opts: entry_opts}}
      }
    ]
    |> AshRpc.Test.ManifestBuilder.generate!()
    |> Decorator.decorate(AshRpc.Test.MappingSource)
  end

  test "a malformed load_restrictions raises, naming the entrypoint" do
    for bad <- [
          nil,
          {:allowed, [:author]},
          {:deny, ["author"]},
          {:allow, [author: :name]},
          {:deny, [comments: ["post"]]},
          {:allow, nil},
          {:deny, [:author], :extra},
          {:allow, [:author | :comments]},
          {:deny, [comments: [:post | :author]]}
        ] do
      assert_raise ArgumentError,
                   ~s(invalid load_restrictions on wire entrypoint "list_posts": #{inspect(bad)}; ) <>
                     "expected :none, {:allow, tree} or {:deny, tree}, where a tree is an atom, " <>
                     "or a list of atoms and {atom, list} pairs",
                   fn -> decorate_list_posts(load_restrictions: bad) end
    end
  end

  test "an empty nested load tree raises, naming the entrypoint and the field" do
    for {bad, path, field} <- [
          {{:deny, [comments: []]}, "comments", "comments"},
          {{:allow, [:author, comments: []]}, "comments", "comments"},
          {{:allow, [comments: [post: []]]}, "comments.post", "post"}
        ] do
      assert_raise ArgumentError,
                   "empty nested tree for #{path} in load_restrictions on wire entrypoint " <>
                     ~s("list_posts": #{inspect(bad)}; write :#{field} instead of #{field}: [] ) <>
                     "to restrict the field itself",
                   fn -> decorate_list_posts(load_restrictions: bad) end
    end
  end

  test "well-formed load_restrictions decorate unchanged" do
    for ok <- [:none, {:allow, []}, {:deny, :author}, {:allow, [:author, comments: [:post]]}] do
      m = decorate_list_posts(load_restrictions: ok)
      assert AshRpc.Manifest.entrypoint_lookup(m)["list_posts"].load_restrictions == ok
    end
  end

  def owner_as_title(:owner_id), do: "title"
  def owner_as_title(field), do: AshRpc.FieldFormatter.format_field_name(field, :camel_case)

  def shout(field), do: field |> to_string() |> String.upcase()
  def bad(_field), do: :not_a_string
  def collide(field) when field in [:id, :name], do: "same"
  def collide(field), do: to_string(field)

  test "a relationship takes the pagination of its destination read action", %{manifest: m} do
    relationships = resource(m, AshRpc.Test.Author).relationships

    assert Custom.relationship_pagination(relationships[:posts]) == :mixed
    assert Custom.relationship_pagination(relationships[:unviewed_posts]) == :none
    assert Custom.relationship_read_action(relationships[:unviewed_posts]) == :read_unviewed
  end

  test "decorate/3 is idempotent", %{manifest: m} do
    assert Decorator.decorate(m, AshRpc.Test.MappingSource) == m
  end

  test "lookups are embedded and merge embedded resources", %{manifest: m} do
    lookups = m.custom.ash_rpc.lookups
    assert %Manifest.Resource{} = lookups.resource[AshRpc.Test.PostSettings]
    assert Map.has_key?(lookups.action, {AshRpc.Test.Post, :read})
  end

  describe "resource reverse maps" do
    test "client_field_names is the reverse of field_names, overrides included", %{manifest: m} do
      rpc = resource(m, AshRpc.Test.Author) |> Custom.ash_rpc()

      assert rpc.client_field_names["isActive"] == :is_active?
      assert rpc.client_field_names["name"] == :name
      assert rpc.client_field_names == Map.new(rpc.field_names, fn {k, v} -> {v, k} end)
    end

    test "calculation arguments are named with the output formatter", %{manifest: m} do
      rpc = resource(m, AshRpc.Test.Post) |> Custom.ash_rpc()

      assert rpc.calculation_argument_names[:excerpt] ==
               %{"length" => :length, "omissionText" => :omission_text}

      refute Map.has_key?(rpc.calculation_argument_names, :title_length)
    end
  end

  describe "type names" do
    test "a named type with overrides gets forward and reverse names", %{manifest: m} do
      type = Manifest.get_type(AshRpc.Manifest.type_lookup(m), AshRpc.Test.PostStats)
      rpc = Custom.ash_rpc(type)

      assert rpc.field_names[:word_count_1] == "wordCount1"
      assert rpc.client_field_names["wordCount1"] == :word_count_1
      assert rpc.field_name_overrides[:word_count_1] == "wordCount1"
    end

    test "inline union members and their typed-map fields are decorated", %{manifest: m} do
      union =
        m
        |> action(AshRpc.Test.Widget, :create)
        |> input_type(:attachments)
        |> Map.fetch!(:item_type)

      assert Custom.ash_rpc(union).client_member_names["file"] == :file
      file = Enum.find(union.members, &(&1.name == :file)).type
      assert Custom.ash_rpc(file).client_field_names["mimeType"] == :mime_type
      refute Map.has_key?(Custom.ash_rpc(file), :field_name_overrides)
    end

    test "inline return and resource field types are decorated", %{manifest: m} do
      returns = action(m, AshRpc.Test.Catalog, :assign).returns
      assert Custom.ash_rpc(returns).client_field_names["assigneeId"] == :assignee_id

      coords = m |> action(AshRpc.Test.Place, :create) |> input_type(:coordinates)
      assert Custom.ash_rpc(coords).client_field_names["latitude"] == :latitude
    end

    test "decorate_type/3 decorates a type built outside the manifest" do
      type =
        Ash.Info.Manifest.Generator.TypeResolver.resolve(Ash.Type.Map,
          fields: [mime_type: [type: :string], alt_text: [type: :string]]
        )

      decorated = Decorator.decorate_type(type, :camel_case, AshRpc.Test.MappingSource)

      assert Custom.ash_rpc(decorated).client_field_names ==
               %{"mimeType" => :mime_type, "altText" => :alt_text}
    end
  end

  describe "vocabulary" do
    test "fixed request names are formatted per scope", %{manifest: m} do
      vocab = AshRpc.Manifest.ash_rpc(m).vocabulary

      assert vocab.params["getBy"] == :get_by
      assert vocab.params["metadataFields"] == :metadata_fields
      assert vocab.params["input"] == :input
      assert vocab.params["identity"] == :identity
      assert vocab.page["after"] == :after
      assert vocab.query_opts["args"] == :args
      assert vocab.filter_ops["greaterThan"] == :greater_than
      assert vocab.filter_ops["isNil"] == :is_nil
      assert vocab.filter_ops["gte"] == :gte
      assert vocab.filter_ops["stringLength"] == :string_length
      assert vocab.filter_ops["and"] == :and
      assert vocab.filter_ops["input"] == :input
    end

    # :count and :limit are both only in the :page vocabulary. A pair also in
    # :query_opts would collide in two scopes, and which one raises would
    # follow the order the VM created the scope atoms in.
    defmodule CountAsLimit do
      def format(:count), do: "limit"
      def format(name), do: AshRpc.FieldFormatter.format_field_name(name, :camel_case)
    end

    test "two vocabulary names mapping to one string raise NameCollisionError" do
      assert_raise AshRpc.Manifest.NameCollisionError,
                   ~r/vocabulary :page: :count and :limit both map to "limit"/,
                   fn ->
                     AshRpc.Test.ManifestBuilder.build(output_formatter: {CountAsLimit, :format})
                   end
    end

    test "wire entrypoints carry a reverse map of their exposed metadata fields", %{manifest: m} do
      e = AshRpc.Manifest.entrypoint_lookup(m)["read_posts_with_metadata"]

      assert e.client_metadata_field_names == %{
               "totalScore" => :total_score,
               "meta1" => :meta_1,
               "isCached" => :is_cached?,
               "breakdown" => :breakdown,
               "extra" => :extra
             }
    end
  end

  defmodule NoInputFormatterSource do
    @moduledoc false
    @behaviour AshRpc.MappingSource
    @impl true
    defdelegate output_formatter, to: AshRpc.Test.MappingSource
    @impl true
    defdelegate exposed_resource?(resource), to: AshRpc.Test.MappingSource
    @impl true
    defdelegate field_names(resource), to: AshRpc.Test.MappingSource
    @impl true
    defdelegate argument_names(resource, action), to: AshRpc.Test.MappingSource
    @impl true
    defdelegate type_field_names(type), to: AshRpc.Test.MappingSource
    @impl true
    defdelegate entrypoint(entrypoint), to: AshRpc.Test.MappingSource
  end

  test "a mapping source without input_formatter/0 decorates cleanly" do
    manifest =
      AshRpc.Test.ManifestBuilder.generate!([
        %{
          resource: AshRpc.Test.Post,
          action: :read,
          config: %{ash_rpc_test: %{name: "list_posts", opts: []}}
        }
      ])

    assert %{output_formatter: :camel_case} =
             manifest |> Decorator.decorate(NoInputFormatterSource) |> AshRpc.Manifest.ash_rpc()
  end

  describe "mapping-source returns checked at decoration" do
    alias AshRpc.Manifest.DecoratorTest, as: T

    defp row(name, resource, action, opts \\ []),
      do: %{
        resource: resource,
        action: action,
        config: %{ash_rpc_test: %{name: name, opts: opts}}
      }

    defp decorate_rows(rows, source \\ AshRpc.Test.MappingSource, opts \\ []),
      do: rows |> AshRpc.Test.ManifestBuilder.generate!() |> Decorator.decorate(source, opts)

    test "a field_names/1 override that isn't an atom-to-string pair raises" do
      for {source, pair} <- [
            {T.AtomFieldOverride, ~s(:title => :heading)},
            {T.StringKeyFieldOverride, ~s("title" => "heading")}
          ] do
        assert_raise ArgumentError,
                     "#{inspect(source)}.field_names/1 returned the override #{pair} " <>
                       "for resource AshRpc.Test.Post; overrides map atom names to strings",
                     fn -> decorate_rows([row("list_posts", AshRpc.Test.Post, :read)], source) end
      end
    end

    test "an argument_names/2 override that isn't a string raises" do
      assert_raise ArgumentError,
                   "#{inspect(T.AtomArgOverride)}.argument_names/2 returned the override " <>
                     ":text => :body for action :word_count on AshRpc.Test.Post; " <>
                     "overrides map atom names to strings",
                   fn ->
                     decorate_rows(
                       [row("word_count", AshRpc.Test.Post, :word_count)],
                       T.AtomArgOverride
                     )
                   end
    end

    test "a type_field_names/1 override that isn't a string raises" do
      assert_raise ArgumentError,
                   "#{inspect(T.AtomTypeOverride)}.type_field_names/1 returned the override " <>
                     ":word_count_1 => :wordCount1 for type AshRpc.Test.PostStats; " <>
                     "overrides map atom names to strings",
                   fn ->
                     decorate_rows(
                       [row("stats_summary", AshRpc.Test.Post, :stats_summary)],
                       T.AtomTypeOverride
                     )
                   end
    end

    test "a metadata_field_names override that isn't a string raises" do
      assert_raise ArgumentError,
                   "AshRpc.Test.MappingSource.entrypoint/1 (metadata_field_names) returned the " <>
                     ~s(override :meta_1 => :meta1 for wire entrypoint "read_meta"; ) <>
                     "overrides map atom names to strings",
                   fn ->
                     decorate_rows([
                       row("read_meta", AshRpc.Test.Post, :read_with_metadata,
                         exposed_metadata_fields: [:meta_1],
                         metadata_field_names: %{meta_1: :meta1}
                       )
                     ])
                   end
    end

    test "a field_names/1 override for a name that isn't a field is left out of the reverse map" do
      m = decorate_rows([row("list_posts", AshRpc.Test.Post, :read)], T.StaleFieldOverride)
      post = resource(m, AshRpc.Test.Post)

      assert Custom.original_field_name(post, "title") == nil
      assert Custom.original_field_name(post, "views") == :view_count
      assert Custom.client_field_names(post)["title"] == :title

      Ash.create!(AshRpc.Test.Post, %{title: "Stale override #{System.unique_integer()}"})

      assert %{"success" => true, "data" => [%{"title" => _} | _]} =
               AshRpc.run_action(
                 AshRpc.Test.Profile,
                 %AshRpc.Context{},
                 %{"action" => "list_posts", "fields" => ["title"]},
                 manifest: m
               )
    end

    test "an argument_names/2 override for a name that isn't an input is left out of the reverse map" do
      m =
        decorate_rows(
          [row("word_count", AshRpc.Test.Post, :word_count)],
          T.StaleArgOverride
        )

      post = resource(m, AshRpc.Test.Post)

      assert Custom.original_argument_name(post, :word_count, "body") == :text
    end

    test "a metadata_field_names that isn't a map or keyword list raises" do
      assert_raise ArgumentError,
                   "AshRpc.Test.MappingSource.entrypoint/1 (metadata_field_names) returned nil " <>
                     ~s(for wire entrypoint "list_posts"; ) <>
                     "overrides are a map or keyword list of atom names to strings",
                   fn ->
                     decorate_rows([
                       row("list_posts", AshRpc.Test.Post, :read, metadata_field_names: nil)
                     ])
                   end
    end

    test "a formatter returning a non-string for an action argument name raises" do
      assert_raise ArgumentError,
                   "formatter {#{inspect(__MODULE__)}, :nil_for_shape} returned nil for field " <>
                     ":shape on action :payload on AshRpc.Test.Post; formatters must return a string",
                   fn ->
                     decorate_rows(
                       [row("payload", AshRpc.Test.Post, :payload)],
                       AshRpc.Test.MappingSource,
                       output_formatter: {__MODULE__, :nil_for_shape}
                     )
                   end
    end

    test "a formatter raising on an action argument name raises naming the action" do
      assert_raise ArgumentError,
                   "formatter {#{inspect(__MODULE__)}, :raise_for_shape} raised while formatting " <>
                     "field :shape on action :payload on AshRpc.Test.Post: no shape",
                   fn ->
                     decorate_rows(
                       [row("payload", AshRpc.Test.Post, :payload)],
                       AshRpc.Test.MappingSource,
                       output_formatter: {__MODULE__, :raise_for_shape}
                     )
                   end
    end

    test "entrypoint/1 returning something other than an entrypoint or nil raises" do
      assert_raise ArgumentError,
                   "#{inspect(T.MapEntrypoint)}.entrypoint/1 returned " <>
                     ~s(%{name: "list_posts"} for action :read on AshRpc.Test.Post; ) <>
                     "expected an %AshRpc.Entrypoint{} or nil",
                   fn ->
                     decorate_rows([row("list_posts", AshRpc.Test.Post, :read)], T.MapEntrypoint)
                   end
    end

    test "a wire entrypoint whose name isn't a string raises" do
      for bad <- [nil, :list_posts] do
        assert_raise ArgumentError,
                     "AshRpc.Test.MappingSource.entrypoint/1 returned a wire entrypoint name " <>
                       "that isn't a string for action :read on AshRpc.Test.Post: #{inspect(bad)}",
                     fn -> decorate_rows([row(bad, AshRpc.Test.Post, :read)]) end
      end
    end

    test "a wire entrypoint on a resource the mapping source doesn't expose raises" do
      assert_raise ArgumentError,
                   ~s(wire entrypoint "list_posts" from #{inspect(T.UnexposedPost)} is on ) <>
                     "AshRpc.Test.Post, which its exposed_resource?/1 doesn't expose; " <>
                     "expose the resource, or return nil from entrypoint/1",
                   fn ->
                     decorate_rows([row("list_posts", AshRpc.Test.Post, :read)], T.UnexposedPost)
                   end
    end

    test "a wire generic action may be on an unexposed resource" do
      m = decorate_rows([row("word_count", AshRpc.Test.Post, :word_count)], T.UnexposedPost)

      assert %AshRpc.Entrypoint{action: :word_count} =
               AshRpc.Manifest.entrypoint_lookup(m)["word_count"]
    end

    test "an entrypoint the mapping source serves off the wire may be on an unexposed resource" do
      m =
        decorate_rows(
          [%{resource: AshRpc.Test.Post, action: :read, config: %{}}],
          T.UnexposedPost
        )

      assert AshRpc.Manifest.entrypoint_lookup(m) == %{}
    end

    test "exposed_metadata_fields naming metadata the action doesn't have raises" do
      assert_raise ArgumentError,
                   ~s(exposed_metadata_fields of wire entrypoint "read_meta" names [:nope, :other], ) <>
                     "which action :read_with_metadata on AshRpc.Test.Post doesn't have; its " <>
                     "metadata fields are [:total_score, :meta_1, :is_cached?, :breakdown, :extra]",
                   fn ->
                     decorate_rows([
                       row("read_meta", AshRpc.Test.Post, :read_with_metadata,
                         exposed_metadata_fields: [:meta_1, :nope, :other]
                       )
                     ])
                   end
    end

    test "exposed_metadata_fields that isn't a list raises" do
      assert_raise ArgumentError,
                   ~s(exposed_metadata_fields of wire entrypoint "read_meta" must be a list ) <>
                     "of the action's metadata field names, got: nil",
                   fn ->
                     decorate_rows([
                       row("read_meta", AshRpc.Test.Post, :read_with_metadata,
                         exposed_metadata_fields: nil
                       )
                     ])
                   end
    end
  end

  def nil_for_shape(:shape), do: nil
  def nil_for_shape(name), do: AshRpc.FieldFormatter.format_field_name(name, :camel_case)

  def raise_for_shape(:shape), do: raise("no shape")
  def raise_for_shape(name), do: AshRpc.FieldFormatter.format_field_name(name, :camel_case)
end
