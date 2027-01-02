<!--
SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# Field Selection

How the `fields` param becomes an Ash `select`/`load` and an extraction
template, and how the result is cut back down to what the client asked for.
Examples use the `AshRpc.Test.*` fixtures and the wire names in
`test/support/manifest_builder.ex`.

## Entry Point

Field processing runs inside `parse_request` (see [pipeline](pipeline.md)).
`AshRpc.RequestedFieldsProcessor` is a public delegator. What it delegates to
(`FieldSelector`, `FieldSelector.Validation`, `Atomizer`), and
`LoadRestrictions` and `FieldExtractor`, are `@moduledoc false`, so HexDocs
doesn't show them:

```elixir
runtime = AshRpc.Runtime.new(AshRpc.Test.Profile)

{:ok, {select, load, template}} =
  AshRpc.RequestedFieldsProcessor.process(runtime, AshRpc.Test.Post, :read, [:id, %{author: [:name]}])

# select   => [:id]                         attributes to select
# load     => [author: [:name]]             relationships/calculations/aggregates to load
# template => [:id, {:author, [:name]}]     extraction template for ResultProcessor
```

`process(runtime, resource, action_name, requested_fields, opts \\ [])` returns
`{:ok, {select, load, template}}` or `{:error, reason}`. Every selection error
is thrown inside `FieldSelector` and caught by `FieldSelector.process/5`, so it
reaches the client as an `ErrorBuilder` error (see [errors](errors.md)). The
pipeline passes the entrypoint's `enable_filter?`, `enable_sort?` and
normalized `load_restrictions` as `opts`; they default to `true`, `true` and
`:none`.

Flow:

1. **Atomizer** (`lib/ash_rpc/field_processing/atomizer.ex`). At each resource
   level, client names that match a field-name override become internal atoms
   (`"isActive"` → `:is_active?` on `AshRpc.Test.Author`). Nested selections are
   left as sent and translated when selection recurses into the destination
   type. Names without an override stay strings and are resolved by the
   selector. `atomize_requested_fields/3` is public for callers that
   pre-process selections; the pipeline doesn't call it.
2. **FieldSelector** (`lib/ash_rpc/field_processing/field_selector.ex`).
   Every string name resolves by exact lookup against the current scope with
   `AshRpc.ClientNames`: resource fields (`resource_field/3`), a calculation's
   `args` keys (`calc_arg/4`; a miss is `invalid_calculation_args`; each value
   is formatted with its argument's type by
   `ValueFormatter.format_calculation_args/4`, and a rejected one is
   `unknown_input` / `invalid_union_input` under the argument), typed map,
   keyword, tuple and TypedStruct fields (`type_field/3`) and union members
   (`union_member/3`). Envelope keys (`args`, `fields`, `page`, `filter`,
   `sort`, `limit`, `offset`) resolve through the `:query_opts` vocabulary, so
   they follow the output formatter; nested `page` keys go through `:page` and
   nested `filter`/`sort` through `AshRpc.FilterInput`. A miss stays the
   client's string and fails as `unknown_field` (or the type's variant) with
   the name as sent: under `:camel_case`, `"view_count"` is unknown
   (`test/field_selector_test.exs` "strict field names"). A client name only
   ever resolves to an existing atom, so a client can't grow the atom table: an unknown name, a
   batch of them or one over the 255-character atom limit is `unknown_field`
   and leaves no atom behind ("atom safety with a resource context").
   Type-driven recursion on `AshRpc.Introspection.classify_type/2`, the same
   dispatch `ValueFormatter` and `ResultProcessor` use (see
   [formatting](formatting.md)). The selection is applied to the action's return
   type: an array of the resource for a list read, the resource for a get or a
   mutation, `action.returns` for a generic action. A generic action without
   `returns` gets a synthetic `kind: :any` type that dispatches as a
   primitive: it takes no field selection, and any non-empty `fields` is
   `invalid_field_selection` (`test/typed_field_selection_test.exs` "an
   action without a return value").

   | `classify_type/2` result | Handler |
   |---|---|
   | `{:array, item}` | recurse into the item type |
   | `{:resource, mod}` (resource or embedded resource) | `select_resource_fields/4` |
   | `{:union, type}` | `select_union_fields/5` |
   | `{:typed_struct, type}` or `{:fields, type}` tuple, overrides or not | `select_tuple_fields/4` |
   | `{:typed_struct, type}` (a type with field-name overrides) | `select_typed_struct_fields/4` |
   | `{:fields, type}` map/keyword/struct with `fields` constraints | `select_typed_map_fields/5` |
   | anything else | primitive: any nested selection is `invalid_field_selection` |

   A generic action's `return_classification`
   (`Introspection.return_classification/2`, stored at decoration) agrees with
   this dispatch: a `:struct` with `fields` and no `instance_of` classifies as
   `:typed_map` / `:array_of_typed_map`, so it needs a `fields` selection like
   a typed map (`test/generic_returns_test.exs`, `test/introspection_test.exs`).

   `:type_ref` types are resolved through `runtime.type_lookup` before
   dispatch. Resource fields are looked up in the manifest resource's `fields`
   map (attributes, calculations and aggregates share it), then in
   `relationships`; no match is `unknown_field`.
3. **ResultProcessor** (`lib/ash_rpc/result_processor.ex`). `process/4` walks
   the Ash result against the template in one pass, using the same type
   dispatch. Pages (`%Ash.Page.Offset{}` / `%Ash.Page.Keyset{}`) go through
   `build_page_map/2`, for top-level and nested pagination alike.
   `AshRpc.FieldExtractor` normalizes a struct, keyword list or tuple to a
   map before its selected fields are read.

## Unified Field Format

Everything goes in one `fields` list. Nested selections are maps.

```elixir
[
  "id",
  "titleLength",                                          # calculation without arguments
  %{"author" => ["name", "isProlific"]},                  # relationship + nested calculation
  %{"excerpt" => %{"args" => %{"length" => 5}}},          # scalar calculation with arguments
  %{"scoredStats" => %{"args" => %{"boost" => 2}, "fields" => ["wordCount1"]}}
]
```

Only `args` and `fields` are recognized inside a calculation map. A map that
also has `page`, `filter`, `sort`, `limit` or `offset` is a
[query envelope](#nested-relationship-query-options).

Calculations fall into three categories (`get_resource_field_info_from_spec/5`):

| Category | When | Syntax |
|---|---|---|
| `:calculation` | No arguments, primitive return | `"titleLength"` |
| `:calculation_complex` | No arguments, return needs a selection (resource, embedded, union, typed map) | `%{"selfPost" => ["title", %{"author" => ["name"]}]}` |
| `:calculation_with_args` | Declares any argument (even with defaults) | `%{"calc" => %{"args" => %{…}}}`, plus `"fields"` when the return needs a selection |

Asserted in `test/calculations_test.exs`:

- "a calculation without arguments is selected by name": `["id", "titleLength"]` → `%{"id" => …, "titleLength" => 11}`.
- "a scalar calculation with arguments takes args only": `%{"excerpt" => %{"args" => %{"length" => 5}}}` → `%{"excerpt" => "Hello"}`.
- "an explicit nil for an optional argument is accepted and reaches the load": `"omissionText" => nil` stays in the load args (`excerpt: %{length: 2, omission_text: nil}`), not dropped.
- "a typed-map calculation takes args and fields; unselected keys are absent": `Post.scored_stats(boost:)` returns `AshRpc.Test.PostStats`; selecting `["wordCount1"]` gives `%{"scoredStats" => %{"wordCount1" => 5}}` with no `isFeatured` key.
- "a resource-returning calculation nests relationships": `Post.self_post` loads through (`{:self_post, {%{}, [:title, author: [:name]]}}`).
- "a member's calculation is loaded": a union-valued calculation (`Comment.attachment_echo`) loads through too when a member's selection loads something (`{:attachment_echo, {%{}, [file: [:label]]}}`).
- "a calculation of a row is invalid_field_selection, with or without args": Loads aren't carried through a typed map or struct (Ash can't load through a map, keyword or tuple), so a calculation selected under one of its fields (`report.rows` → `displayCategory`) is `invalid_field_selection` naming that field (`vars.fieldType` `"typed value"`), wherever the typed value sits.
- "calculations mix with attributes, relationships and nested calculations".

## Selection Errors

| Wire `type` | Cause | Test |
|---|---|---|
| `requires_field_selection` | A relationship, embedded resource, union, typed value or complex calculation requested by bare name, or with missing/empty `fields` | calculations_test "a complex calculation requested as a bare name", "a complex calculation with args but missing or empty fields" |
| `invalid_calculation_args` | `args` that are not a map, `args` on a calculation that takes none, an `args` key the calculation doesn't define, or a calculation with arguments sent without `args` | calculations_test "args on a calculation that takes none", "an args key the calculation doesn't define is invalid_calculation_args", "missing args on a calculation that takes arguments" |
| `invalid_field_format` | A calculation with arguments requested as a bare name (internal reason `calculation_requires_args`) | calculations_test "calculation_requires_args: a calculation with arguments requested as a bare name" |
| `unknown_input` | A key in a structured calculation argument value that isn't a client name of its type (`path` runs through the calculation, `args` and the argument) | calculations_test "structured calculation arguments" describe |
| `invalid_field_selection` | A `fields` key on a scalar calculation, a nested selection on a primitive aggregate, or a calculation or relationship selected in a value Ash can't load through (an aggregate's, a typed value's or tuple's, a union member's in a generic action's return) | calculations_test "invalid_field_selection: a fields key on a scalar calculation"; aggregates_test "nested selection on a primitive aggregate is invalid_field_selection", "a calculation of an aggregate's value is invalid_field_selection"; calculations_test "a calculation of a row is invalid_field_selection, with or without args" |
| `field_does_not_support_nesting` | A nested list on a scalar calculation or attribute | calculations_test "field_does_not_support_nesting: nested fields on a scalar calculation" |
| `unknown_field` | No such field on the resource or in a nested selection (`path` names the parent). A key that is neither a string nor an atom (an integer, a list, a map, from a `run_action/4` caller) is one too, named by its `inspect/1` form (`"1"`, `"%{}"`) | calculations_test "an unknown calculation name", "an unknown field inside a calculation's selection"; aggregates_test "an unknown aggregate is unknown_field, bare or with nested fields"; field_selector_test "from Elixir" ("… is unknown_field") |
| `unknown_map_field` | Unknown key in a typed map without field-name overrides | calculations_test "unknown_map_field: an unknown key in a typed-map return" |
| `duplicate_field` | The same name twice at one level (string names are resolved to internal names first, so `"isActive"` and `:is_active?` collide) | calculations_test "duplicate_field: the same calculation requested twice with different args" |

An unknown key inside a typed struct (a type with field-name overrides, such
as `PostStats`) is `unknown_field` with `vars.kind` `"field constrained"`.

## Aggregates

Aggregates are selected by name (`"commentCount"`, `"hasComments"`,
`"avgRating"`, `"firstCommentBody"`, `"commentBodies"`, …) and always count as
loads. A nested selection on an aggregate with a primitive return is
`invalid_field_selection` (`vars.fieldType` `"aggregate"`). An aggregate
returning an embedded resource or a union takes a selection of its value's
attributes; Ash can't load through an aggregate, so a calculation selected in
it is `invalid_field_selection` naming the aggregate, without a hint ("a
calculation of an aggregate's value is invalid_field_selection"). Aggregates appear
in mutation results too, and the client can sort and filter by them. See
`test/aggregates_test.exs`: "each Post aggregate is computed over its
comments", "Author.post_count counts the author's posts", "create returns
empty-aggregate values for a new post", "update returns aggregates reflecting
existing comments", and the "sort and filter by aggregates" describe.

## Nested Relationship Query Options

A has_many or many_to_many relationship accepts an envelope instead of a plain
field list:

```elixir
%{"comments" => %{
  "page" => %{"limit" => 2, "offset" => 0, "count" => true},
  "filter" => %{"rating" => %{"greaterThan" => 2}},
  "sort" => "-rating",
  "fields" => ["id", "body"]
}}
```

`validate_query_opts!/7` checks, in order:

1. the field is a relationship (otherwise `invalid_query_opts`, or `unknown_field` if there is no such field);
2. it is to-many (otherwise `invalid_query_opts`);
3. the destination is exposed (otherwise `unknown_field`);
4. every key is an envelope key (`fields`, `page`, `filter`, `sort`, `limit`, `offset`, `args`, by their client names); others are `invalid_query_opts` with the keys as sent in `vars.keys` and `path` at the relationship (e.g. `["comments"]`). A map with no envelope key at all is a plain nested selection, not an envelope;
5. no `args` key (otherwise `invalid_query_opts`);
6. `page` only if the relationship's read action paginates and Ash pages the relationship (not a manual, `no_attributes?` or `through` path one; decorated as `Custom.relationship_pagination/1`; otherwise `pagination_not_supported`);
7. `filter`: the entrypoint's `enable_filter?`, then the relationship's `filterable?` (otherwise `filter_not_supported` with `details.reason` `disabled` / `unsupported`);
8. `sort`: `enable_sort?`, then `sortable?` (`sort_not_supported`, same reasons);
9. `page` is not mixed with bare `limit`/`offset` (otherwise `invalid_query_opts`);
10. bare `limit`/`offset` are non-negative integers (otherwise `invalid_query_opts`, `path` ending at the key, e.g. `["comments", "limit"]`);
11. `fields` is non-empty (otherwise `requires_field_selection`);
12. `fields` is a list (otherwise `unsupported_field_combination`).

An unknown key inside a nested `page` is `invalid_pagination` with
`details.reason` `"unknown_keys"` and the keys in `vars.keys` (parsed, then
re-formatted with the output formatter, so `foo_bar` reads `fooBar`); a
non-map nested `page` has reason `"not_a_map"` (`test/nested_query_opts_test.exs`
"an unknown page key on a mixed-pagination relationship is invalid_pagination",
"a nested page that is not a map is invalid_pagination"). Allowed page
keys are `limit`, `offset`, `count` for offset pagination and `limit`, `after`,
`before`, `count` for keyset pagination.

The load becomes `{rel, %Ash.Query{}}` built with `Ash.Query.new/1` plus
`filter_input`, `sort_input`, `page`, `limit`, `offset` and the nested
select/load. The extraction template is the same as for a plain nested list.
The query is deliberately left unprepared (no `for_read`): Ash prepares it when it
loads the relationship, as it does for a plain nested list, with the
relationship's read action and arguments and the parent query's actor, tenant,
shared context and domain. It skips a query that is already prepared, so
preparing it here means supplying all of that by hand, and a missing actor can
leave the read unauthorized. The cost is the order: the read action's
preparations run after the client's options, so the client's `sort` goes before
one a preparation adds, but a `limit` or `offset` a preparation sets replaces
the client's bare one (`test/nested_query_scope_test.exs`). At the top level,
where the client's options come last, a preparation's sort goes first.

Behaviour, all asserted in `test/nested_query_opts_test.exs`:

- With `page`, the relationship value is the top-level page shape: offset pages
  have `count`, `hasMore`, `limit`, `offset`, `results`, `type`; keyset pages
  have `after`, `before`, `count`, `hasMore`, `limit`, `nextPage`,
  `previousPage`, `results`, `type` and no `offset` ("a paged has_many returns
  the top-level offset page shape", "a keyset-only relationship returns the
  keyset page shape with cursors").
- An empty keyset page has nil cursors ("an empty keyset page past the last
  cursor has nil cursors").
- An offset-only relationship (`Post.comments_offset`) pages with its own read
  action ("an offset-only relationship pages with its own read action").
- An envelope without `page` keeps the plain array ("filter, sort and limit
  without page keep the plain array shape"), and works on a create result.
  A filter or sort error in it refuses a create, update, destroy or generic
  action before it runs, with the error a read gets (see
  [pipeline.md](pipeline.md), stage 2).
- many_to_many works through the join resource (`Post.tags` via
  `AshRpc.Test.PostTag`; the "many_to_many envelopes" describe).
- Nested filter and sort obey the entrypoint flags: `list_posts_no_filter` /
  `list_posts_no_sort` give `disabled` (the "entrypoint flags gate nested
  envelopes" describe).

A bare `limit` on a relationship whose read allows both offset and keyset
pagination follows `config :ash, :default_page_type` (default `:offset`):
ash_rpc passes the page keys on as sent and Ash picks the type
(`test/default_page_type_test.exs`, `async: false` because the config is
global).

Top-level `filter`, `sort` and `page` are validated in `parse_request`, not
here; see [pipeline](pipeline.md).

## Strictness and Exposure

- Every requested name must resolve. There is no silent drop: unknown names are
  `unknown_field` / `unknown_map_field`, duplicates are `duplicate_field`, and
  a resource field, union or typed value that needs a selection and doesn't
  get one is `requires_field_selection`. Inside a typed map, struct or tuple, a
  bare typed sub-field is taken whole (`test/custom_type_fields_test.exs` "a
  bare typed field inside it comes back whole …"), except an embedded
  resource, which is `requires_field_selection` as on a resource.
- A calculation selected where Ash can't load it is `invalid_field_selection`,
  never missing from the result: in an aggregate's value, in a typed map's,
  struct's or tuple's field, or in a union member of a generic action's return
  that isn't a resource (the pipeline loads only a resource return).
- Strict exposure: selecting through a relationship whose destination the
  mapping source doesn't expose is `unknown_field`, both for plain nested lists
  and for envelopes. `Post.secret` points at `AshRpc.Test.Secret`, which is
  deliberately left out of `@exposed` in `test/support/mapping_source.ex`
  (`test/field_selector_test.exs` "a relationship to an unexposed resource is
  unknown_field"). Embedded resources are not reached through relationships:
  one the mapping source doesn't expose is selectable under formatter-only
  names, as an attribute or a union member (`test/unexposed_embedded_test.exs`).

## Embedded Resources and Typed Values

Embedded resources go through the same resource branch as regular resources,
with the same syntax as relationships. Attributes go to `select` and the
embedded resource's calculations to `load`. For
`%{"settings" => ["themeName", "themeLabel"]}` on `Post.settings`
(`AshRpc.Test.PostSettings`, with the `theme_label` calculation), the load is
`[{:settings, [:theme_label]}]` (`test/load_restrictions_test.exs` "an
embedded resource calculation is a load"), and the wire result is
`%{"settings" => %{"themeName" => "dark", "themeLabel" => "theme:dark"}}`
(`test/typed_field_selection_test.exs` "nested fields select attributes and
load calculations"). A bare `"settings"` is `requires_field_selection` with
`vars.fieldType` `Embedded resource` ("a bare embedded field is
requires_field_selection"). The same goes for an embedded resource named bare
(or with `[]`) as a field of a typed map, struct or tuple
(`catalog_digest` `["settingsRows"]`, `catalog_labelled_settings`,
`Place.labelled_settings`; "an embedded resource named bare in a typed map or
tuple"): its calculations aren't loaded there.

Typed values need an explicit selection:

- Typed struct: a type with field-name overrides. `AshRpc.Test.PostStats`
  exposes `word_count_1` / `is_featured?` as `wordCount1` / `isFeatured`, so
  `"fields" => ["wordCount1"]` on the `stats_summary` action returns
  `%{"wordCount1" => 3}`.
- Typed map without overrides (the `totals` action) and tuple (`location`) use
  the type's decorated client names (`ClientNames.type_field/3`).
- A tuple is selected and extracted as a tuple whether or not its type has
  field-name overrides: `AshRpc.Test.GeoPoint` (`lat_1` → `lat1`, …) on
  `Place.location`, `Place.route` (an array), the `origin` calculation and
  the `place_geo_point` action returns only the requested elements, with a
  `%{field_name:, index:}` template (`test/keyword_tuple_test.exs` "tuple
  NewType with client field-name overrides"). An element with a nested
  selection is a `{field, nested_template}` entry without an index, so
  extraction takes element positions from the type's `element_types`, not
  the template (`test/keyword_tuple_test.exs` "selection nested into a tuple
  element", the `place_labelled_points` action). Ash can't load through a
  tuple, so a calculation selected in an element's embedded value is
  `invalid_field_selection` (`vars.fieldType` `typed value`), on a read's
  tuple attribute as in a generic return ("a calculation in a tuple element's
  embedded value").
- Declared custom type (a custom `use Ash.Type` with fields from the mapping
  source, see [decoration](decoration.md#declared-custom-types)): a typed map
  through its `:type_ref`. `%{"palette" => ["primary", "accentColor"]}` on
  `Project.palette` returns those keys under client names; a bare `"palette"`
  is `requires_field_selection`, and an unknown sub-field is
  `unknown_map_field` (`test/typed_field_selection_test.exs` "custom types",
  `test/custom_type_fields_test.exs`, which also covers arrays, union members,
  calculations and `first` aggregates of one).
- Templates key nested typed fields by internal name (the `payload` union's
  `stats` member → `[stats: [:word_count_1]]`). A tuple element is
  `%{index:, field_name:}` (tuple `location` → `[%{index: 0, field_name: :lat}]`).
- An empty selection on a typed return is `requires_field_selection` from
  `RequestedFieldsProcessor.process/5`: pathless at the top level, naming the
  field when nested (`[%{"byKind" => []}]`). On the wire a top-level
  `"fields" => []` is caught earlier as `empty_fields_array`, and a missing
  `fields` is `missing_required_parameter`.
- Query options on a typed struct, typed map, tuple or union field are
  `invalid_query_opts`, never a crash.
- A nested selection that is not a list (a map, JSON `null`, a string, a number) for
  a union attribute, a field of a typed map, struct or declared custom type,
  or a tuple element whose type takes a selection, is
  `unsupported_field_combination`, as for a resource field. `vars.fieldType`
  is the selected type's kind (`union`, `typed value`, `embedded resource`,
  `tuple`), checked by `require_list_selection!/3` in each type's handler.
  A union also takes a map of members. Each entry of a multi-key map
  (`[%{"start" => ["x"], "finish" => ["y"]}]`) is selected as its own
  one-key map, in a tuple as in a typed map (`test/typed_field_selection_test.exs`
  "a nested selection that is not a list").

See `test/typed_field_selection_test.exs`: "sanity: typed returns select
fields", the "query options on typed fields are rejected, not crashed on" and
"requires_field_selection on typed values" describes.

## Union Output Selection

Select union members by name. A member whose value is a resource or typed value
takes a nested list:

```elixir
# Ledger.count is a union of number: :integer and label: :string
%{"count" => ["number", "label"]}           # => %{"count" => %{"number" => 3}}
%{"stats" => ["wordCount1"]}                # payload action: member with nested fields
```

- A bare union field (`"count"`) is `requires_field_selection`
  (`test/union_input_test.exs` "output selection must name members").
- A member that needs nested fields (embedded resource, typed map) named bare
  or with `[]` (`%{"content" => [%{"text" => []}]}`) is
  `requires_field_selection` with `vars.fieldType` `Union member`
  (`test/union_output_test.exs` "a bare complex member requires field
  selection", "an empty selection on an embedded member requires field
  selection"). A scalar member takes `[]` or a bare name. A member
  selection that is not a list (`%{"content" => %{"text" => "x"}}`) is
  `unsupported_field_combination` with `vars.fieldType` `union member`
  ("a member selection that is not a list is unsupported_field_combination").
- A generic action returning a union (`payload`) with `fields: []` or no
  `fields` is `requires_field_selection` with `vars.fieldType` `Union` and no
  `fields` ("an empty or missing selection is requires_field_selection").
- In a generic action's union return, a calculation or relationship selected
  in a member's value (embedded or resource) is `invalid_field_selection`
  (`vars.fieldType` `union member`): the pipeline loads a generic action's
  return only when it is a resource ("a calculation of an embedded member is
  invalid_field_selection", "a relationship of a resource member is
  invalid_field_selection", `catalog_settings_payload`). On a read the member
  calculation is loaded. `FieldSelector` tracks this with `ctx.loads_carried?`,
  set when selection enters a resource.
- `ResultProcessor.extract_union_value/4` returns `%{member => value}` for the
  active member, and `nil` when the active member wasn't requested. In arrays,
  items whose member wasn't requested are dropped and items that were `nil` are
  kept (`test/result_output_test.exs` "array items whose union member wasn't
  requested are dropped, nil items kept").
- Union member calculations are loads, so load restrictions apply to them.

Union *input* (the wrapped `%{"member" => value}` format) is in
[formatting](formatting.md).

## Untyped Data Output

Untyped data is a value whose declared type has no shape.
`Introspection.untyped_data_type?/2` is the definition: an unconstrained `:map`,
`Ash.Type.Term`, an array of either, or a named type defined as an
unconstrained map. `Ash.Type.Vector` (and `File`, `Function`) is `:term`-kind
but typed, and so are custom Ash types, including a NewType over `:term`: the
manifest carries only its module, not its subtype, so its values normalize. Untyped data is sent exactly as the action produced it:
no normalization, no extraction and no output formatting.

- A generic action with an untyped return needs no `fields` param; sending
  them is `invalid_field_selection`. Its value is the response's `data`,
  unchanged: keys untouched (snake_case, camelCase and nested keys alike)
  (`test/unconstrained_map_test.exs` "returns the payload verbatim without a
  fields selection", on `echo_map`; `test/untyped_struct_test.exs` "untyped
  data is sent wholesale"). `Pipeline.process_result/2` short-circuits it.
- An untyped attribute (`Post.data`), typed-map field, union member or
  calculation value inside a field-selected typed container comes back the
  same way: `ResultProcessor.extract_value/5` returns it as is, before it
  classifies the type. An untyped attribute is selected by bare name
  (`test/unconstrained_map_test.exs` "a stored value is sent as stored,
  nothing converted"). A `ForbiddenField` or `NotLoaded` as the
  whole value is still redacted or skipped first.
- A generic action returning a `:union` (or an array of unions) is extracted
  against `action.returns` like any typed container, so an untyped member is
  sent as is there too. Its run must return `%Ash.Union{}` values: a bare
  member value or map (or such an item in an array) is the
  `invalid_union_return` error, not guessed into a member
  (`test/union_output_test.exs` "generic action returning a union"). It is a
  server-side bug, so it is also logged (`Logger.error`) with the resource,
  action, entrypoint and the offending value's type (`a string`, `a map`),
  never the value, which may hold data the client must not see.
- The exception: a typed resource selected whole has no per-field types, so
  its untyped attributes are still normalized (`test/untyped_struct_test.exs`
  "a typed resource selected whole normalizes its untyped attributes").
  A resource struct normalized that way keeps its manifest fields; one whose
  resource isn't in the manifest becomes `%{}`.
- Jason encodes maps, lists, binaries, numbers, atoms,
  `DateTime`/`Date`/`Time`/`NaiveDateTime`, `Decimal`, `Ash.CiString` and
  `Ash.Union`, which encodes only its value (so the wire shape is `value`, not
  `{member: value}`). Anything else fails the encode: structs without a
  `Jason.Encoder` (plain, resource, TypedStruct), tuples, keyword lists,
  `Duration`, `ForbiddenField`, `NotLoaded`. `AshRpc.Plug` raises and Plug
  answers 500 (`test/plug_test.exs` "untyped data Jason can't encode raises,
  and Plug answers 500"). A channel reply crashes the channel. Callers of
  `run_action/4` get the raw value and encode it themselves.
- The encode error message `inspect`s the value. `ForbiddenField` shows only
  `field`/`type`, and `sensitive?` attributes are hidden, but other private
  attributes of a resource struct appear in the server log.
- `false` values survive extraction against a field template under atom or
  string keys (the `regression:` cases in the "ResultProcessor.extract_value/5
  on plain maps with a field template" describe).
- Typed maps, typed structs and declared custom types read each field by its
  atom key, else by its string form, so a stored value with string keys is
  extracted too, both by sub-field and as a bare typed field
  (`test/custom_type_fields_test.exs` "a declared type's value with string
  keys").

## Load Restrictions

`entrypoint.load_restrictions` is `:none`, `{:allow, tree}` or
`{:deny, tree}` (see [decoration](decoration.md)). Allow and deny are mutually
exclusive by construction: it is a single tagged tuple. Trees use keyword
syntax: `[:author]`, `[comments: [:post]]`.

- Decoration raises `ArgumentError` for a wire entrypoint whose
  `load_restrictions` is anything else (a misspelled tag, a non-atom entry, an
  improper list): `normalize/1` would read it as `:none` or drop the entry
  (`test/manifest/decorator_test.exs` "a malformed load_restrictions raises,
  naming the entrypoint"). It raises too for an empty nested tree
  (`[comments: []]`), which `normalize/1` reads as no entry under `:deny` and
  as forbidding `comments` under `:allow`; `:comments` restricts the field
  itself ("an empty nested load tree raises, naming the entrypoint and the
  field").
- `AshRpc.LoadRestrictions.normalize/1` runs once in `parse_request` and turns
  the tree into path lists (`[comments: [:post]]` → `[[:comments, :post]]`).
- `FieldSelector` calls `LoadRestrictions.check!/2` with `path ++ [name]` at
  every point where it appends to the load statement: simple calculation or
  aggregate, nested relationship, nested or complex calculation, calculation
  with args, query envelope, and embedded or union attributes that carry nested
  loads. A load can't reach Ash without being checked, and there is no second
  traversal.
- The first offending path fails the request.

Fixture entrypoints (`manifest_builder.ex`): `list_posts_allow_author`
(`{:allow, [:author]}`), `list_posts_allow_nested`
(`{:allow, [comments: [:post]]}`), `list_posts_allow_nested_calc`,
`list_posts_deny_author`, `list_posts_deny_nested`,
`list_posts_deny_nested_calc`, `list_comments_allow_post` and
`list_comments_keyset_allow_post` (`{:allow, [:post]}` on `Comment`'s `:read`
and `:keyset_only`). Paths through other fields, on `Project` and `Widget`:
`list_projects_deny_note_meta` (`{:deny, [:first_note_meta]}`),
`list_projects_allow_meta_calc` and `list_projects_deny_meta_calc`
(`[metadata: [:display_category]]`, inside an embedded resource),
`list_projects_deny_note_meta_calc` (`[first_note_meta: [:display_category]]`,
inside an aggregate's embedded value), `list_projects_deny_self_notes`
(`[self: [:notes]]`, inside a calculation with args returning a resource),
`list_widgets_allow_text_display` and `list_widgets_deny_text_display`
(`[content: [text: [:display_text]]]`, keyed by a union member) and
`list_widgets_deny_block_display` (`[blocks: [text: [:display_text]]]`, an
array of unions).

Rules, all in `test/load_restrictions_test.exs`:

- Calculations and aggregates count as loads ("top-level calculations and
  aggregates count as loads"). Plain attributes never do; an embedded or union
  attribute counts only when its selection carries nested loads.
- Allow: intermediate relationships of an allowed nested path are allowed ("an
  intermediate relationship of an allowed nested path loads"), but children of
  an allowed relationship are not ("a child of an allowed relationship is not
  implicitly allowed").
- Deny: children of a denied relationship are denied ("children of a denied
  relationship are denied"), and a nested deny leaves the parent loadable ("a
  nested deny leaves the parent loadable").
- Restrictions apply inside query envelopes, offset and keyset pages,
  `count: true`, embedded resource calculations and union member calculations
  (the "query envelopes", "pagination" and "nested calculations" describes).
- A path runs through every field on the way, not only relationships: an
  embedded resource, an aggregate's value, a calculation returning a resource
  (its args are kept), and a union member by name, `[content: [text:
  [:display_text]]]`, the same in an array of unions. A nested deny there
  leaves the field's attributes and the other members selectable (the
  "restrictions inside …" and "restrictions keyed by a union member"
  describes).

Wire errors: `load_not_allowed` with `details.disallowedPaths`, and
`load_denied` with `details.deniedPaths`. Paths are dotted client names, from
the selection root (`"comments.weightedRating"`, `"author.isProlific"`; the
"wire errors" describe). `LoadRestrictions.check!/2` throws the internal path
(`[:author, :is_prolific?]`) and `ErrorBuilder` names it; a string path in a
reason is kept as given.
From "load_not_allowed carries the disallowed paths":

```elixir
AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
  "action" => "list_posts_allow_author",
  "fields" => ["id", %{"comments" => ["id"]}]
})
# errors: [%{
#   "type" => "load_not_allowed",
#   "shortMessage" => "Load not allowed",
#   "fields" => ["comments"],
#   "path" => [],
#   "vars" => %{"fields" => "comments"},
#   "details" => %{"disallowedPaths" => ["comments"]}
# }]
```

Load restrictions shape an entrypoint's surface (typically to keep expensive
loads off endpoints that don't need them). They are **not** authorization: Ash
policies still run on every load.
