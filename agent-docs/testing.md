<!--
SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# Testing

How ash_rpc's suite is laid out, how the fixture manifest is built and varied,
and the patterns each kind of test uses. Fixtures (`AshRpc.Test.*`) compile only
in `:test`; run `mix test`, never with a `MIX_ENV=test` prefix.

## Suite Layout

Each group matches a feature doc. Keep this table in sync with the
Documentation Index in `AGENTS.md`.

| Feature doc | Test files |
|-------------|------------|
| [decoration](features/decoration.md) | `test/manifest/decorator_test.exs`, `test/manifest/custom_test.exs`, `test/manifest/custom_types_test.exs`, `test/custom_type_fields_test.exs`, `test/manifest/redecorate_test.exs`, `test/untyped_struct_test.exs`, `test/entrypoint_test.exs`, `test/runtime_test.exs`, `test/profile_test.exs`, `test/unexposed_embedded_test.exs` |
| [pipeline](features/pipeline.md) | `test/run_action_test.exs`, `test/validation_test.exs`, `test/context_test.exs`, `test/plug_test.exs`, `test/channel_test.exs`, `test/multitenancy_test.exs`, `test/filter_sort_test.exs`, `test/structured_filter_test.exs`, `test/get_actions_test.exs` |
| [field selection](features/field-selection.md) | `test/field_selector_test.exs`, `test/untyped_struct_test.exs`, `test/typed_field_selection_test.exs`, `test/calculations_test.exs`, `test/aggregates_test.exs`, `test/nested_query_opts_test.exs`, `test/nested_query_scope_test.exs`, `test/default_page_type_test.exs`, `test/load_restrictions_test.exs`, `test/result_output_test.exs`, `test/result_processor_test.exs`, `test/field_extractor_test.exs`, `test/type_classification_test.exs`, `test/union_output_test.exs`, `test/keyword_tuple_test.exs`, `test/typed_struct_test.exs`, `test/generic_returns_test.exs`, `test/embedded_resources_test.exs` |
| [formatting](features/formatting.md) | `test/value_formatter_test.exs`, `test/declared_output_test.exs`, `test/field_formatter_test.exs`, `test/field_name_translation_test.exs`, `test/union_input_test.exs`, `test/unconstrained_map_test.exs`, `test/complex_input_test.exs`, `test/client_names_test.exs`, `test/filter_input_test.exs` |
| [action metadata](features/action-metadata.md) | `test/action_metadata_test.exs` |
| [errors](features/errors.md) | `test/errors_test.exs`, `test/error_protocol_test.exs`, `test/error_builder_golden_test.exs`, `test/error_formatter_test.exs`, `test/error_redaction_test.exs`, `test/ash_authentication_errors_test.exs` |

Six files belong to no feature doc:

- `test/fixtures_test.exs`: smoke tests for the fixtures themselves (ETS
  persistence, the generator seeing the fixture domain, row opts reaching
  `%AshRpc.Entrypoint{}`, an unknown row opt failing the build).
- `test/introspection_test.exs`: `AshRpc.Introspection` helpers (pagination
  predicates, return classification, metadata helpers, and the `@doc false`
  module predicates `ash_resource?/1`, `embedded_resource?/1` and
  `resource_instance_of?/1`).
- `test/doctest_test.exs`: runs the `iex>` examples in `lib/`. Add a `doctest`
  line when a module gains its first example; examples must run without the
  test fixtures, so they never name `AshRpc.Test.*`.
- `test/security_regression_test.exs`: values that must never reach the wire
  (`%Ash.ForbiddenField{}` contents, unserializable terms in error vars).
- `test/runtime_boundary_test.exs`: Rule 3's source guard. It walks the AST of
  `lib/ash_rpc.ex` and `lib/ash_rpc/**` (decoration excluded) for
  `Ash.Resource.Info`, `Ash.DataLayer` and `Application` env calls, apart from
  an allowlist of value-classification calls; a stale allowlist entry fails too.
- `test/agent_docs_paths_test.exs`: keeps `AGENTS.md` and `agent-docs/`
  pointing at things that exist. Backticked repo paths and relative links must
  resolve, and nothing may point into a dependency's files or out of the repo.
  A doc that names a moved or deleted file fails it.

## `AshRpc.Test.ManifestBuilder`

`test/support/manifest_builder.ex` is the fixture extension's manifest. It
generates an `Ash.Info.Manifest` from the `@entrypoints` rows and decorates it
with `AshRpc.Test.MappingSource`.

- `manifest/0`: the default manifest (camelCase in and out), built once and
  cached in `:persistent_term`. `AshRpc.Test.Profile` resolves to it. Never
  mutate it; build a variant instead.
- `build/1`: a fresh, decorated manifest; `opts` go to
  `AshRpc.Manifest.Decorator.decorate/3` (e.g. `output_formatter:`), apart
  from `mapping_source:`, which swaps `AshRpc.Test.MappingSource` for a
  test-local source (e.g. one that delegates and adds overrides).
- `generate!/1`: an **undecorated** manifest for any `:action_entrypoints` form.
  Use it to test decoration itself or the "no decoration" error.

Rows are `{name, resource, action}` or `{name, resource, action, opts}`. The
mapping source's `entrypoint/1` builds the entrypoint with
`struct!(%AshRpc.Entrypoint{…}, opts)`, so row opts set entrypoint fields
directly and a typo fails the build (`test/fixtures_test.exs` "an unknown
entrypoint opt fails the manifest build"):

```elixir
{"get_post_by_slug_nullable", AshRpc.Test.Post, :get_by_slug,
 get_by: [:slug], not_found_error?: false},
{"list_posts_allow_author", AshRpc.Test.Post, :read, load_restrictions: {:allow, [:author]}},
```

See [development workflows](development-workflows.md) for adding a wire action
or a fixture resource.

## Varying the Manifest

Formatters are fixed at decoration (see [decoration](features/decoration.md)).
Changing application config in a test has no effect. Build a variant manifest
and pass it with the `manifest:` option; this is `async: true` safe.

```elixir
manifest = AshRpc.Test.ManifestBuilder.build(output_formatter: :pascal_case)
# or: AshRpc.Manifest.redecorate(AshRpc.Test.ManifestBuilder.manifest(), output_formatter: :pascal_case)

assert %{"Success" => true, "Data" => %{"ViewCount" => 0}} =
         AshRpc.run_action(
           AshRpc.Test.Profile,
           %AshRpc.Context{},
           %{"action" => "create_post", "input" => %{"title" => "x"}, "fields" => ["viewCount"]},
           manifest: manifest
         )
```

Asserted by `test/run_action_test.exs` "manifest: option changes output casing".
`redecorate/2` reads only `:output_formatter`
(`test/manifest/redecorate_test.exs`).

The `entrypoint:` option runs a request against an entrypoint struct you pass in
instead of resolving `params["action"]`. To test a variant, take one from the
lookup and change a field (`test/validation_test.exs` "the read_action used for
the lookup is the entrypoint's"):

```elixir
entrypoint = %{
  AshRpc.Manifest.entrypoint_lookup(AshRpc.Test.ManifestBuilder.manifest())["update_post"]
  | read_action: :no_such_read
}

AshRpc.validate_action(AshRpc.Test.Profile, %AshRpc.Context{}, %{"identity" => id, "input" => %{}},
  entrypoint: entrypoint
)
```

## Patterns

Test modules use `use ExUnit.Case, async: true`. The ETS fixtures are
`private? true`, so each test process sees only its own data and needs no
cleanup. A module uses `async: false` when it touches state shared by the
whole VM, and says why. Five use it: `AshRpc.ClientNamesAtomTest` in
`test/client_names_test.exs` (it counts atoms, and the atom table is
VM-wide), `test/default_page_type_test.exs` (it sets
`config :ash, :default_page_type`), `test/error_redaction_test.exs` (it
captures the log), `AshRpc.MultitenancyChannelTest` in
`test/multitenancy_test.exs` (it starts the named PubSub and endpoint that
`test/channel_test.exs` also starts), and `test/structured_filter_test.exs`,
the one exception: it records no reason, and none is known (a candidate for
`async: true`).

**Seeding.** Create records with plain Ash calls, as the suite does
(`test/load_restrictions_test.exs` `seed!/0`):

```elixir
author = Ash.create!(AshRpc.Test.Author, %{name: "Ada"})
post = Ash.create!(AshRpc.Test.Post, %{title: "Hello", author_id: author.id})
```

**Wire test.** Call `AshRpc.run_action/4` with a `%AshRpc.Context{}` and assert
on the response map. The source must be a `Plug.Conn`, a `Phoenix.Socket` or an
`%AshRpc.Context{}`; a bare map is not accepted.

```elixir
@profile AshRpc.Test.Profile

defp ctx, do: %AshRpc.Context{}
defp run(params), do: AshRpc.run_action(@profile, ctx(), params)

test "create then read" do
  assert %{"success" => true, "data" => %{"title" => "a"}} =
           run(%{"action" => "create_post", "input" => %{"title" => "a"}, "fields" => ["title"]})
end
```

**Parse only.** To assert on a pipeline reason before it becomes an error map,
stop after stage one with `AshRpc.Pipeline.parse_request/4`
(`test/load_restrictions_test.exs` `parse/1`):

```elixir
defp parse(params) do
  AshRpc.Pipeline.parse_request(AshRpc.Runtime.new(@profile), ctx(), params)
end

assert {:error, {:filter_not_supported, :top_level, :unsupported}} =
         parse(%{"action" => "get_post", "fields" => ["title"], "filter" => %{"title" => %{"eq" => "Alpha"}}})
```

(`test/filter_sort_test.exs` "a filter on a get entrypoint is unsupported, not disabled".)

**Channel test.** Start the PubSub and `AshRpc.Test.Endpoint`, join
`AshRpc.Test.RpcChannel`, push `"run"`/`"validate"` (`test/channel_test.exs`):

```elixir
import Phoenix.ChannelTest
@endpoint AshRpc.Test.Endpoint

setup_all do
  start_supervised!({Phoenix.PubSub, name: AshRpc.Test.PubSub})
  start_supervised!(AshRpc.Test.Endpoint)
  _ = AshRpc.Test.ManifestBuilder.manifest()
  :ok
end

setup do
  {:ok, _, socket} =
    AshRpc.Test.Socket
    |> socket("user", %{ash_actor: nil, ash_tenant: nil})
    |> subscribe_and_join(AshRpc.Test.RpcChannel, "rpc:lobby")

  %{socket: socket}
end

test "run replies ok with the result body", %{socket: socket} do
  ref = push(socket, "run", %{"action" => "create_post", "input" => %{"title" => "c"}, "fields" => ["title"]})
  assert_reply(ref, :ok, %{"success" => true, "data" => %{"title" => "c"}})
end
```

Warming the cached manifest in `setup_all` keeps the first push inside
`assert_reply`'s timeout.

**Tenant.** Seed with `tenant:`, then send the `tenant` param, or set the tenant
on the source (`%AshRpc.Context{tenant: …}`, `Ash.PlugHelpers.set_tenant/2` on a
conn, or the `ash_tenant` socket assign). The param wins over the source
(`test/multitenancy_test.exs`):

```elixir
Ash.create!(AshRpc.Test.Note, %{title: "one"}, tenant: "w1")

assert %{"success" => true, "data" => [%{"title" => "one"}]} =
         AshRpc.run_action(@profile, %AshRpc.Context{}, %{
           "action" => "list_notes",
           "fields" => ["title"],
           "tenant" => "w1"
         })
```

**Error golden test.** `test/error_builder_golden_test.exs` renders every reason
in `AshRpc.Test.ErrorCases.cases/0` and compares it with the inline `@golden`
map. "the snapshot covers every case" fails if a case has no snapshot entry.
An `internal_error`'s fresh `errorId` (and its copy in `message`) is replaced
by `"<error-id>"` before comparing.
Update `@golden` only for an intentional wire change; add a case to
`test/support/error_cases.ex` when you add an `ErrorBuilder` clause (see
[errors](features/errors.md)).

## Fixtures (`test/support/`)

| File | Purpose |
|------|---------|
| `domain.ex` | `AshRpc.Test.Domain`: the twenty-three fixture resources (embedded types are not listed) |
| `mapping_source.ex` | `AshRpc.Test.MappingSource`: `@exposed` list, overrides (`Author` `isActive`/`isProlific`, `word_count` argument `text` → `body`, `set_viewed` argument `is_viewed?` → `isViewed`, Author `by_activity` argument `is_active?` → `onlyActive`, `PostStats` `wordCount1`/`isFeatured`, plus the theme overrides listed with each fixture below), custom-type fields (`custom_type_fields/1`: `Palette` explicitly, every composite type from `composite_types/1` at its default constraints, non-null, malformed entries skipped, `nil` when no entry is left; `custom_type_fields_hint/1` "Declare its fields in the mapping source."), row opts → `%AshRpc.Entrypoint{}` via `struct!/2` |
| `manifest_builder.ex` | `AshRpc.Test.ManifestBuilder`: `@entrypoints` wire rows; `manifest/0`, `build/1`, `generate!/1`. Declared custom types: `catalog_amount_result`, `catalog_string_keyed_palette`, `catalog_string_keyed_palette_box`, `create_swatch`, `list_swatches`, `create_swatch_box`, `list_swatch_boxes` |
| `profile.ex` | `AshRpc.Test.Profile`: `use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder`, with `show_error_details?/0` `true` so tests see the full errors; the other callbacks default |
| `raising_profiles.ex` | Profiles under which handling a request raises: `RaisingProfile` and `ChannelRaisingProfile` (rescued), `NonRescuingProfile` and `ChannelNonRescuingProfile` (`rescue_exceptions?/0` `false`), `ConflictingProfile` (raises `ConflictError`, `plug_status: 409`) |
| `log_forwarder.ex` | `AshRpc.Test.LogForwarder`: a `:logger` handler that sends the test process its own log events, for asserting on metadata |
| `error_handler_profiles.ex` | Profiles whose `error_handler/1` misbehaves, all backed by `AshRpc.Test.PartialErrorHandler`: `PartialHandlerProfile` (redacts `invalid_attribute`, no clause for anything else), `RaisingHandlerProfile` (raises), `ThrowingHandlerProfile` (throws) |
| `endpoint.ex` | `AshRpc.Test.Socket`, `AshRpc.Test.Endpoint`, and `AshRpc.Test.RpcChannel` (`use AshRpc.Channel`, joins `"rpc:*"`) |
| `error_cases.ex` | `AshRpc.Test.ErrorCases`: one reason per `ErrorBuilder` clause, for the golden test |
| `formatters.ex` | `AshRpc.Test.Formatters.upcase/1`: a custom output formatter with no inverse (`ManifestBuilder.build(output_formatter: {AshRpc.Test.Formatters, :upcase})`) |
| `post.ex` | `AshRpc.Test.Post`: the main resource. Typed-map `stats`, embedded `settings`, unconstrained `data`, `unique_slug` identity; relationships to `author`, unexposed `secret`, `comments` (plus offset-only/keyset-only variants), `tags`; calculations with and without args (`title_shout` is `field? false`); aggregates; metadata actions, including `read_with_amount_meta` (an `Amount` struct metadata value, row `read_posts_with_amount_meta`) and `read_with_rich_meta` (an `Author` record, a union with a multi-word member and a recursive `TreeNode` as metadata, row `read_posts_with_rich_meta`); a `read_unviewed` read filtered to `view_count == 0` (the `read_action:` of `update_post_scoped`); `unfilterable_comments` / `unsortable_comments` (`filterable?`/`sortable?` false) `secrets` (has_many to the unexposed `Secret`) and `vouchers` (has_many to the unexposed, struct-input-decorated `Voucher`); `create_for_owner` with a required multi-word `owner_id` (`create_post_for_owner`); `set_viewed` with a mapped `is_viewed?` → `isViewed`, an inline change and a private `audit_note` argument (`set_post_viewed`); generic actions returning `:map`, typed map, tuple, union and nothing; the union `payload` returns a bare member value by default, a bare map with `shape: "map"` and an `%Ash.Union{}` with `shape: "union"`, and `payloads` an array of unions with a bare item when `bare: true` (rows `payload`, `payloads`) |
| `account.ex` | `AshRpc.Test.Account`: non-public `secret` and `internal_notes` attributes, and an `embedding` vector with `dimensions: 3` (`create_account`, `list_accounts`); generic `sign_in` and `confirm`, which fail with AshAuthentication's `AuthenticationFailed` (with a `caused_by`) and `InvalidToken` on a multi-word argument (`sign_in_account`, `confirm_account`) |
| `author.ex` | `AshRpc.Test.Author`: `is_active?` / `is_prolific?` (name overrides), `post_count` aggregate, `unviewed_posts` (has_many through Post's unpaginated `read_unviewed`, so its pagination is `:none`), `name_active` identity, actor-scoped `me` / `update_me` / `destroy_me`, `read_with_activity_meta` (metadata `is_active?`, named like the attribute; no row, the metadata tests decorate a scratch manifest), `by_activity` (a required argument `is_active?` named like the attribute, mapped to `onlyActive`; row `list_authors_by_activity`) |
| `bookmark.ex` | `AshRpc.Test.Bookmark`: `domain: nil`, listed in `AshRpc.Test.Domain`, so its actions get their domain only from the entrypoint (`create_bookmark`, `list_bookmarks`, `update_bookmark`, `destroy_bookmark`, `echo_bookmark`) |
| `comment.ex` | `AshRpc.Test.Comment`: has_many target. Union `attachment` (embedded `file` / string `note`), embedded `meta` (`ProjectMeta`, for its `display_category` calculation under a load restriction), `weighted_rating` calc, `post_title` aggregate (`first` over `post`), union calc `attachment_echo` (`Calculations.AttachmentEcho`, a `file` member with a `label` calculation), reads with offset+keyset, offset-only, keyset-only, `default_limited` (offset, `required?: true`, `default_limit: 5`; wire `list_comments_page_required`), `paged_by_default` (offset, `paginate_by_default?: true`, `default_limit: 2`; wire `list_comments_paged_by_default`) and a `rated` read filtered by a `min_rating` argument |
| `comment_attachment.ex` | `AshRpc.Test.CommentAttachment`: embedded union member with a `label` calculation |
| `tag.ex` | `AshRpc.Test.Tag`: many_to_many target with a paginated read |
| `post_tag.ex` | `AshRpc.Test.PostTag`: join resource for `Post.tags`, with a composite primary key and a `position` attribute (`create_post_tag`, `update_post_tag`, `destroy_post_tag`) |
| `note.ex` | `AshRpc.Test.Note`: attribute multitenancy (`workspace_id`), has_many `replies` |
| `note_reply.ex` | `AshRpc.Test.NoteReply`: multitenant child of `Note` with a paginated read |
| `ledger.ex` | `AshRpc.Test.Ledger`: union `count` and arrays allowing nil items; `count` deliberately collides with the page-map key (`page_ledgers`); `slot`, a typed map with a union `choice` field; `choice_label` calculation with a union `choice` argument and an optional `slot` argument of the same typed map (`Calculations.ChoiceLabel`); `balance` (the constrained NewType `NonNegative`) and `code` (`:atom`, `unsafe_to_atom?`) for filter value casting |
| `non_negative.ex` | `AshRpc.Test.NonNegative`: a constrained NewType over `:integer` (`min: 0`), the type of `Ledger.balance`; a filter value is coerced without its constraints (`gt: -1` stays valid) |
| `secret.ex` | `AshRpc.Test.Secret`: in the domain but deliberately **not exposed**, for strict-exposure tests; `post_id` is the destination of `Post.secrets` |
| `voucher.ex` | `AshRpc.Test.Voucher`: in the domain and **not exposed**, but taken as a struct input by `Catalog.redeem_voucher`, so it is decorated with formatter-only names and `exposed: false`; `post_id` is the destination of `Post.vouchers`, which stays `unknown_field` |
| `unlisted_embed.ex` | `AshRpc.Test.UnlistedEmbed`: an embedded resource nothing references, so it is **outside the manifest**: resource structs of a module not in `resource_lookup` (`%{}` on output) |
| `post_settings.ex` | `AshRpc.Test.PostSettings`: embedded resource with a `theme_label` calculation |
| `post_stats.ex` | `AshRpc.Test.PostStats`: `Ash.Type.NewType` map with fields `word_count_1` and `is_featured?` (client names via `type_field_names/1`) |
| `calculations.ex` | Module calculations. For `Post`: `Excerpt` (arg `length`, optional multi-word `omission_text` appended to the slice), `ScoredStats` (arg `boost`, returns `PostStats`), `EchoStats` (`echo_stats`: returns its structured `PostStats` arg `probe`), `SelfPost` (returns the record). For `Widget`: `FeaturedPost` (`strict_loads?: false`, wraps the loaded `post` in a union). For `Project`: `ProjectSummary` (a fixed `ProjectStats`), `ProjectReport` (two `ProjectMeta` rows, the second with a `detail`, `total: 2`), `SelfRecords`, `IsLate` and `DaysLeft` (module calcs over `due_date`, so ETS needs no date functions). For `Place`: `Origin` (a fixed `GeoPoint`). For `Ledger`: `ChoiceLabel` (its union `choice` argument's value as a string) |
| `changes.ex` | `Changes.Metadata` (the metadata values every `*_with_metadata` action sets), the read preparation and change that put them, `PutAmountMetadata` (the `Amount` struct for `read_with_amount_meta`), `PutRichMetadata` (the record, union and tree for `read_with_rich_meta`), `PutActivityMetadata` (`is_active?: "META"` for Author's `read_with_activity_meta`), and `MergeData` for `merge_post_data` |
| `widget.ex` | `AshRpc.Test.Widget`: union theme. `content` (`:type_and_value`; embedded `text`/`checklist` members tagged by `content_type`, scalar `note`/`priority_value`), `status` (`:map_with_tag`, untyped `simple`/`detailed` maps tagged by `status_type`), `blocks` (array of unions with an embedded `text` member and a string `note`, for load restrictions keyed by a member in an array), `attachments` (array of tagged typed-map `file`/`image` members and a string `url`), `caption` and the union `aside` (a `quote` member), which reach the unexposed embedded `QuoteBlock`, `belongs_to :post`, `featured` calc (`WidgetItem`). Rows `create_widget`, `list_widgets`, `get_widget` |
| `text_block.ex` | `AshRpc.Test.TextBlock`: embedded `content` member (`text`, `word_count`, `content_type`) with a `display_text` calc and an `is_long` calc (a second member calculation for load restrictions) |
| `checklist_block.ex` | `AshRpc.Test.ChecklistBlock`: embedded `content` member (`title`, typed-map `items` array, `is_active?` → `isActive`) with a `total_items` calc |
| `quote_block.ex` | `AshRpc.Test.QuoteBlock`: an embedded resource the test mapping source does **not expose**, reached through `Widget.caption` and the `quote` member of the `Widget.aside` union. It is decorated with formatter-only names and `exposed: false`; the mapping source's `field_names/1` and `argument_names/2` raise for it, so decoration must not ask (`test/unexposed_embedded_test.exs`) |
| `widget_item.ex` | `AshRpc.Test.WidgetItem`: `Ash.Type.NewType` union with one `:struct` member (`post`, `instance_of: Post`) |
| `place.ex` | `AshRpc.Test.Place`: keyword `options` and tuple `coordinates` with `fields`, `location` (`GeoPoint`, a tuple with name overrides) and `route` (an array of it), the `origin` calculation (`Calculations.Origin`, a fixed `GeoPoint`), `labelled_settings` (a tuple with a `PostSettings` element, for field selection only), generic actions returning a keyword (`keyword_options`), a tuple (`coordinates_info`), a tuple with typed-map elements (`labelled_points`) and a `GeoPoint` (`geo_point`). Rows `create_place`, `list_places`, `get_place`, `place_keyword_options`, `place_coordinates_info`, `place_labelled_points`, `place_geo_point` |
| `geo_point.ex` | `AshRpc.Test.GeoPoint`: tuple NewType (`lat_1`, `lng_1`, `is_verified?` → `lat1`, `lng1`, `isVerified` via `type_field_names/1`); also used by `Intake.location` |
| `project.ex` | `AshRpc.Test.Project`: embedded `metadata` and `history` (array), declared custom `palette`, custom `trail`/`strict_trail` (`Trail`), `due_date`/`started_at`/atom `priority`, `:duration` `estimate` and `{:array, :duration}` `breaks`, TypedStruct `stats`, `has_many :notes`; calcs `summary`, `report` (typed map with embedded rows), `report_for` (`report` with an optional `prefix` arg), `self` (arg `prefix`, and optional unused `enabled` boolean and `data` untyped-map args), `is_late`, `days_left`; `first` aggregates `first_note_meta` and `first_note_author_info`; generic `process_meta` and `process_meta_batch` taking embedded arguments. Rows `create_project`, `update_project`, `list_projects`, `get_project`, `process_project_meta`, `process_project_meta_batch` |
| `project_note.ex` | `AshRpc.Test.ProjectNote`: has_many target of `Project` with embedded `meta` and a tagged union `author_info` (`meta` member tagged by `info_type`, string `anonymous`). Row `create_project_note` |
| `project_meta.ex` | `AshRpc.Test.ProjectMeta` (embedded: `category`, `priority_score`, `is_urgent`, `deadline`, atom `status`, nested `detail`, `info_type` tag, non-public `internal_notes` its actions still accept; calcs `display_category` and `adjusted_priority` with required arg `multiplier`) and `AshRpc.Test.ProjectMetaDetail` (`note`, `level`) |
| `project_stats.ex` | `AshRpc.Test.ProjectStats`: `Ash.TypedStruct` with a nested typed-map `metrics` field; `all_done?` → `allDone` |
| `trail.ex` | `AshRpc.Test.Trail`: hand-rolled `use Ash.Type` stored as `{:array, :string}`; casts a dotted string or a list of labels, and `strict?: true` rejects a string with a message |
| `missing_post_reactor.ex` | `AshRpc.Test.MissingPostReactor`: a Reactor whose one step fails with `NotFound`, so `Catalog.find_post_via_reactor` returns an error class wrapping a `RunStepError` |
| `palette.ex` | `AshRpc.Test.Palette`: hand-rolled `use Ash.Type` with map storage, declared through the test mapping source (`primary`, `secondary` required, optional multi-word `accent_color`); a typed map on the wire, selected by sub-field |
| `amount.ex` | `AshRpc.Test.Amount`: composite custom type (`currency`, `value`, `breakdown`) whose values are `AshRpc.Test.AmountValue` structs with an undeclared `internal` key; `AshRpc.Test.AmountBreakdown`, a TypedStruct reached only through `Amount`'s declared fields. Returned by `Catalog.amount_result` (`catalog_amount_result`) |
| `swatch.ex` | `AshRpc.Test.Swatch` (`palette`, `{:array, Palette}` `palettes`, union `choice` with a `palette` member, composite `amount`, calculation `palette_echo`) and `AshRpc.Test.SwatchBox` (`has_many :swatches`, `first` aggregate `first_palette`): declared custom types in arrays, unions, calculations and aggregates. Rows `create_swatch`, `list_swatches`, `create_swatch_box`, `list_swatch_boxes` |
| `catalog.ex` | `AshRpc.Test.Catalog`: generic actions, plus the primary read the data layer needs and `read_with_session_meta`. Returns `{:array, :struct}` of `Post`, `{:array, :uuid}`, `TaskStats` and an array of it, `{:array, PostStats}`, unconstrained `{:array, :map}`, `:date`, `{:array, :date}`, a typed-map `digest` (with a `PostSettings` array), a union with a `PostSettings` member (`settings_payload`), a tuple with a `PostSettings` element (`labelled_settings`), `struct_summary` and `struct_summaries` (`:struct` with `fields` and no `instance_of`, classified as typed maps); struct arguments (`assign`, `assign_many`, `instance_of: Author`; `redeem_voucher`, `instance_of: Voucher`); `find_post_via_reactor`, run by `MissingPostReactor`; `raise_unexpected` and `raise_invalid_argument` (an Ash error naming the argument `shelf_code`, client name `shelf`), which raise when run, `raise_while_building`, which raises while its input is built (so for `validate_action` too), and `return_error`. Its `handle_rpc_error/2` tells the `rpc_error_listener` process in the Ash context. Rows `catalog_<action>`. Untyped data, sent as produced: `untyped_records_map` (`:map`), `untyped_records_term` and `untyped_records_list` (`:term`) holding `Account` and `TaskStats` structs Jason can't encode, `untyped_value_structs` (values Jason encodes: `DateTime`, `Decimal`, an atom, an `Ash.Union`), `untyped_forbidden_field` (a `ForbiddenField`), rows `catalog_untyped_*`. Typed and accepted, not in `@entrypoints`: `empty_typed_struct` (`EmptyStats`). Not in `@entrypoints`, because decoration rejects them: `plain_struct_result`, `plain_struct_empty_fields` (`instance_of: PlainSession, fields: []`), `empty_struct_fields` (`fields: []` and no `instance_of`, returning a `PlainSession`), `bare_struct_result`, `plain_struct_list`, `plain_struct_in_typed_map`, `plain_struct_argument`, `plain_struct_id_argument`, `plain_struct_in_union`, `plain_struct_named`, `plain_struct_in_embedded`, `typed_struct_instance_of`, the read `read_with_session_meta` (untyped metadata), and `composite_plain_result`, `composite_typed_struct_instance_of`, `composite_storage_key`, `composite_plain_list`, `composite_nested`, `composite_new_type` and `composite_argument` (declared composite custom types from `composite_types.ex` with an untyped struct inside), and the undeclared map-like custom types `undeclared_custom_result` and `composite_disabled` (`DisabledPoint`), `typed_struct_fields_custom` (`TypedStructFieldsPoint`) and `switch_map_argument` (`StorageSwitchNewType` with `as_map?: true`). Also kept out: `tree_result` (a recursive named type, accepted; it only proves the walk terminates), and the accepted `composite_typed_struct_entry`, `opaque_custom_result` (`Palette`, declared), `switch_string_argument` (`as_map?: false`, not map-like), `composite_recursive`, `composite_new_type_plain_argument` / `composite_new_type_clean_argument` / `composite_new_type_default_argument` (`ConstrainedPointNewType` with `plain?: true`, `plain?: false` or no constraints: fields come from the defaults), and `composite_deepening` (`DeepeningPoint`, a recursive named type). Declared composite: `amount_result` (`Amount`, row `catalog_amount_result`). Declared `Palette` values with string keys: `string_keyed_palette` (returned directly) and `string_keyed_palette_box` (a typed-map field), rows `catalog_string_keyed_palette` and `catalog_string_keyed_palette_box` |
| `plain_session.ex` | `AshRpc.Test.PlainSession` (a plain `defstruct`, no Ash type) and `AshRpc.Test.PlainSessionType` (NewType over `:struct` with `instance_of: PlainSession`, no fields) |
| `session_holder.ex` | `AshRpc.Test.SessionHolder`: embedded resource with a public `PlainSession` attribute |
| `session_log.ex` | `AshRpc.Test.SessionLog`: exposed domain resource with a `PlainSession` attribute; `read`, `create` accepting it, and a generic `ping`. `AshRpc.Test.SessionOwner`: exposed, `belongs_to :log, SessionLog`, so its `read` reaches the attribute through a relationship. No rows |
| `composite_types.ex` | Custom `use Ash.Type` fixtures for declared and undeclared custom types. Composite, declared by the test mapping source and walked through their definitions; rejected for an untyped struct inside: `PlainPoint` (`point` a `PlainSession`), `TypedStructPoint` (`instance_of: TaskStats`), `StoredPoint` (a storage key), `PlainPoints` (an array entry), `OuterPoint` (`PlainPoint` inside), `PlainPointNewType` (a NewType over `PlainPoint`). Declared and accepted: `TaskStatsPoint` (the TypedStruct as the type), `RecursivePoint` (lists itself), `ConstrainedPoint` (entries depend on a `plain?` constraint) and `ConstrainedPointNewType` (a NewType over it), declared at their default constraints (`plain?: false`) whatever the use gives, and `DeepeningPoint` (lists itself with a growing `depth`: one recursive named type). Map storage but undeclared, so rejected: `DisabledPoint` (`composite?/1` false), `TypedStructFieldsPoint` (only `typed_struct_fields/0`). `StorageSwitch` (`:map` storage only with `as_map?: true`, never declared) and `StorageSwitchNewType`: map-like only where the use's constraints make it so. Unit-test only: `CompositeOnly` (`:string` storage, composite, no entries: map-like, undeclared), `MalformedPoint`, `RaisingPoint` (`:string` storage, `composite?/1` raises), `MapRaisingPoint` (`:map` storage, `composite?/1` raises: storage is checked first). `AshRpc.Test.PointLog`: exposed domain resource with a `PlainPoint` attribute `location`; its `read` is rejected. No rows |
| `tree_node.ex` | `AshRpc.Test.TreeNode`: self-referential typed-map NewType (the untyped-struct walk terminates) |
| `task_stats.ex` | `AshRpc.Test.TaskStats`: `Ash.TypedStruct`; `completed?` → `completed`, `is_urgent?` → `isUrgent`. `AshRpc.Test.EmptyStats`: a TypedStruct with no fields (typed, accepted) |
| `intake.ex` | `AshRpc.Test.Intake`: input theme, every value shape carrying name overrides (`is_active?` → `isActive`, `version_1` → `version1`; `search` arguments `includeDeleted`, `filterBy1`); typed map, NewType maps, keyword and tuple NewTypes, embedded and nested embedded values, a `:type_and_value` and a `:map_with_tag` union; generic `process_data` with a NewType argument. Rows `create_intake`, `update_intake`, `search_intakes`, `process_intake_data` |
| `intake_types.ex` | `Intake`'s NewTypes with `type_field_names/1` overrides: `IntakeStats` (`last_updated_at` deliberately unmapped), `IntakeDeep` holding `IntakeInner`, keyword `IntakePrefs`, union member `IntakeData`, argument type `IntakeInput` |
| `intake_embedded.ex` | `Intake`'s embedded resources with `field_names/1` overrides: `IntakeProfile` (`bioText1`, `isPublic`), `IntakeSection` (`level1`, nested `profile`), `IntakeStatus` (`isFinal`, and its `status_type` tag → `statusKind`; the `status` union member) |

## Regression Tests

The `regression:` prefix marks the false-value extraction cases in
`test/unconstrained_map_test.exs` (a `false` under an atom or string key must
survive result extraction). Test names carry no external ticket or advisory
references.
