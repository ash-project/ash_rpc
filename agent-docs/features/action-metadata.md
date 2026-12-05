<!--
SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# Action Metadata

Ash actions can declare `metadata` fields that are set on the result
(`Ash.Resource.put_metadata/3`) rather than stored as attributes. ash_rpc lets
the client request them with the `metadataFields` param. Request-time metadata
handling lives in `lib/ash_rpc/pipeline.ex`; the exposure helpers
(`metadata_enabled?/1`, `get_exposed_metadata_fields/2`) are in
`lib/ash_rpc/introspection.ex`. `AshRpc.Request` only carries the resolved
list (`show_metadata`).

Every example below is asserted in `test/action_metadata_test.exs`. The fixture
actions are the `*_with_metadata` actions on `AshRpc.Test.Post`
(`test/support/post.ex`). They set `total_score: 42`, `meta_1: "m1"`,
`is_cached?: true`, a typed-map `breakdown` and an unconstrained-map `extra`
(`AshRpc.Test.Changes.Metadata` in `test/support/changes.ex`).

## Declaring and exposing

Three layers decide what a client can get back:

1. **The Ash action** declares the metadata fields and their types
   (`metadata :total_score, :integer`, …). The type is used to format the value
   (see [Value formatting](#value-formatting)).
2. **`entrypoint.exposed_metadata_fields`** (default `[]`) lists the fields the
   client may request. An empty list turns metadata off for that wire action.
   The pipeline treats this list as final. Decoration raises `ArgumentError`
   for a wire entrypoint whose list isn't a list or names metadata the action
   doesn't have. A mapping source that wants "expose
   everything the action declares unless configured otherwise" can compute it
   with `AshRpc.Introspection.get_exposed_metadata_fields/2`.
3. **`entrypoint.metadata_field_names`** (default `%{}`) maps internal names to
   client names. It is needed for names the formatter can't round-trip, such as
   `meta_1` or `is_cached?`. A value that isn't a string raises `ArgumentError`
   at decoration.

The fixture rows in `test/support/manifest_builder.ex`:

```elixir
{"read_posts_with_metadata", AshRpc.Test.Post, :read_with_metadata,
 exposed_metadata_fields: [:total_score, :meta_1, :is_cached?, :breakdown, :extra],
 metadata_field_names: %{meta_1: "meta1", is_cached?: "isCached"}},
{"create_post_with_metadata", AshRpc.Test.Post, :create_with_metadata,
 exposed_metadata_fields: [:total_score, :meta_1, :is_cached?, :breakdown, :extra],
 metadata_field_names: %{meta_1: "meta1", is_cached?: "isCached"}},
```

A mapping source sets the same two fields on the `%AshRpc.Entrypoint{}` it
returns from `entrypoint/1` (see [decoration](decoration.md)).

## Resolving `metadataFields`

`parse_request` resolves the param into `request.show_metadata`
(`resolve_show_metadata/4` in `pipeline.ex`):

- If the param is a list, each client name is looked up in the
  entrypoint's `client_metadata_field_names` (the decorator's reverse map over
  every exposed field, overrides included; built on the fly for an entrypoint
  passed with `entrypoint:`). Any miss fails the request with one
  `unknown_metadata_fields` error: an internal name such as `"meta_1"`, another
  casing, a field the entrypoint doesn't expose, any name when it exposes
  nothing (including actions without metadata), or an entry that is not a
  name (`null`, a boolean, a number; reported as sent). `fields` lists the misses in
  request order and `details.allowedFields` the exposed client names
  (`test/action_metadata_test.exs` "internal names are not client names and are
  rejected").
- If the param is `[]`, every action type gets `[]`.
- If the param is absent: read actions get `[]`, and create, update and
  destroy actions get every exposed field.
- Any other value (a string, a map) is `invalid_metadata_fields_type`
  (`test/run_action_test.exs` "malformed request params").

## On read actions

Requested fields are merged into each returned record, next to the selected
fields. This works for plain lists, single records and page results
(`%{results: […]}`).

```elixir
AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
  "action" => "read_posts_with_metadata",
  "fields" => ["id", "title"],
  "metadataFields" => ["totalScore", "meta1", "isCached"]
})
#=> %{"success" => true,
#     "data" => [%{"id" => …, "title" => "First",
#                  "totalScore" => 42, "meta1" => "m1", "isCached" => true}, …]}
```

| Behaviour | Test (`describe "read actions"`) |
|---|---|
| Requested fields are merged into each record | "requested metadata fields are merged into each record" |
| Only the requested subset is merged | "only the requested subset of exposed fields is merged" |
| No `metadataFields` param, no metadata | "no metadataFields param merges no metadata" |
| A non-client name is rejected | "a non-client metadata name is rejected" |
| Requested but unexposed fields are rejected | "requested fields that are not exposed are rejected" |
| An entrypoint exposing nothing rejects every requested field | "an entrypoint exposing no metadata rejects every requested field" |
| An action without metadata rejects the param | "an action without metadata rejects metadataFields" |
| An empty list is not an error | "an empty metadataFields list is not an error" |

## On mutations

Create, update and destroy don't merge metadata into the record. The response
gets a top-level `metadata` key next to `data` instead. Without `metadataFields`,
it holds every exposed field. With `metadataFields`, it holds only those.
`"metadataFields": []` asks for none, and the response has no `metadata` key,
as on a read.

```elixir
AshRpc.run_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{
  "action" => "create_post_with_metadata",
  "input" => %{"title" => "Narrowed"},
  "fields" => ["id"],
  "metadataFields" => ["meta1", "totalScore"]
})
#=> %{"success" => true, "data" => %{"id" => …},
#     "metadata" => %{"meta1" => "m1", "totalScore" => 42}}
```

| Behaviour | Test (`describe "mutation actions"`) |
|---|---|
| Create returns every exposed field under `metadata`; `data` holds only the selected fields | "create returns every exposed field under a top-level metadata key" |
| `metadataFields` narrows the `metadata` object | "metadataFields narrows the mutation metadata object" |
| Update returns `metadata` next to the updated record | "update returns metadata alongside the updated record" |
| Destroy without `fields` returns `data: %{}` plus `metadata` | "destroy without fields returns empty data and the metadata" |
| `metadataFields: []` gives no `metadata` key (create, update, destroy) | "an empty metadataFields list returns no metadata key" |
| No `metadata` key when the entrypoint exposes nothing | "no metadata key when the entrypoint exposes none" |

A mutation with no field selection and no metadata to show returns `data: %{}`
straight away (`process_result/2`).

## Names

Output always uses the decorated client name (`client_metadata_field_names`):
the mapped name from `metadata_field_names` (`meta1`, `isCached`), else the
output formatter's (`total_score` → `totalScore`). `format_metadata/2` keys
each value by that binary name, so read metadata merged into a record never
takes the key of a field with the same internal name: `metadata :is_active?`
on Author's `read_with_activity_meta` comes back as `"isActive?"` next to the
attribute's `"isActive"`. A read entrypoint whose exposed metadata client name
equals a client name of one of the resource's public fields (overrides
included) fails decoration with `NameCollisionError`. Mutation metadata sits
apart from the record and isn't checked.
Tests: `describe "metadata field names"`, `describe "metadata named like a
resource field"`.

## Value formatting

Each value is formatted with `AshRpc.ValueFormatter` against the metadata
field's declared type (`format_metadata/2` in `pipeline.ex`), the same
type-driven dispatch used for attributes (see [formatting](formatting.md)).
`format_output` passes the `metadata` object through: it is already keyed by
client names and formatted.

| Behaviour | Test (`describe "metadata value formatting"`) |
|---|---|
| A typed map (`breakdown`, `:map` with `fields`) gets its nested keys formatted: `%{"topScore" => 9, "tagNames" => ["a", "b"]}` | "typed-map metadata has its nested keys formatted" |
| An unconstrained map (`extra`) passes through verbatim, keeping keys like `"_id"` and `"snake_key"` | "unconstrained-map metadata passes through verbatim on read", "… on create" |
| A resource struct (`owner` on `read_with_rich_meta`, an `Author`) keeps every field and relationship its resource has in the manifest, unloaded ones as `nil` ([values formatted without extraction](formatting.md#values-formatted-without-extraction)); a union value (`outcome`) is one member under its client name (`%{"blockedReason" => "waiting"}`); a recursive type (`tree`, `AshRpc.Test.TreeNode`) is formatted at every level | "resource, union and recursive metadata are sent in their declared shape" |
| A declared custom type with a struct value (`amount` on `read_with_amount_meta`, an `AshRpc.Test.Amount`) emits only its declared fields; the struct's `internal` key is dropped ([declared-only output](formatting.md#declared-only-output)) | `test/declared_output_test.exs` "action metadata with a struct value emits declared fields only" |
| A scalar struct at a typed scalar position comes back from `AshRpc.run_action/4` as its wire string, since metadata is formatted without extraction: a `:decimal` `Decimal.new("3")` → `"3"`, and likewise `Date`, `Time`, `DateTime`, `NaiveDateTime` (ISO 8601), `Duration` (`"PT1H"`) and `Ash.CiString`. JSON output is unchanged, except a `Duration`, which used to fail to encode ([values formatted without extraction](formatting.md#values-formatted-without-extraction)) | `test/declared_output_test.exs` "action metadata with a struct value emits declared fields only" (`value` is a `:decimal`) |

## Related

- [pipeline](pipeline.md): where `parse_request` and `process_result` sit
- [troubleshooting](../troubleshooting.md): metadata missing from a response
