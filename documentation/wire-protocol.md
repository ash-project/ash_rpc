<!--
SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# Wire protocol

What a client sends to an ash_rpc endpoint and what it gets back. The
endpoint is whatever the extension mounts: `AshRpc.Plug` takes the request as
the decoded JSON body, `AshRpc.Channel` as the event payload, and
`AshRpc.run_action/4` as a map.

## Names

Every name in a request is a client name: the output formatter's form of
the internal name, unless the extension's mapping source overrides it. Names
are matched exactly. Under `:camel_case`, `viewCount` is a field and
`view_count` is unknown. The examples on this page use `:camel_case`.

Request params, page keys, query option keys and filter operators follow the
same formatter (`getBy`, `metadataFields`, `hasMore`, `greaterThan`).

## Request params

The params are a JSON object; anything else (a string, a list, `null`) is
`invalid_request_format`.

| Param | Value | Used by |
|---|---|---|
| `action` | The entrypoint's wire name (a string; anything else, `true` and `false` included, is `invalid_action_type`) | Every request |
| `input` | A map of the action's inputs (arguments and accepted attributes) | Create, update, destroy, generic actions, read arguments |
| `fields` | The field selection (see below) | Required for reads and for generic actions whose return takes a selection; optional for create, update and destroy |
| `identity` | Which record an update or destroy targets | Update, destroy |
| `getBy` | A map of the entrypoint's `get_by` fields | Reads with `get_by` |
| `filter` | A filter (see below) | List reads |
| `sort` | A sort string or a list of them | List reads |
| `page` | `limit`, `offset`, `count`, `after`, `before`; or `false` | Paginated list reads; `false` on any list read |
| `tenant` | A string or an integer (anything else, `true` and `false` included, is `invalid_tenant_type`); overrides the transport's tenant | Any |
| `metadataFields` | A list of action metadata field names | Entrypoints that expose metadata |

Unknown top-level keys are ignored. An unknown key inside `input` is an
`unknown_input` error, one per key, and so is an unknown key nested inside
a typed input value.

A union value, in `input`, a filter or calculation arguments, is a map with
exactly one key naming its member: `{"count": {"label": "5"}}`. The value is
cast to that member only. Anything else is `invalid_union_input`.

## Field selection

`fields` is a list. A string selects an attribute, an aggregate or a
calculation without arguments. A map selects something that takes a nested
selection:

```json
[
  "id",
  "title",
  {"author": ["name"]},
  {"settings": ["themeName"]},
  {"excerpt": {"args": {"length": 20}}},
  {"scoredStats": {"args": {"boost": 2}, "fields": ["wordCount"]}}
]
```

- A relationship, an embedded resource or a typed map, struct, keyword or
  tuple value takes a list of its own fields. `null`, a string, a number or
  a map in its place is `unsupported_field_combination` (a map is a
  to-many relationship's query envelope only). Named bare (or with
  `[]`), it is `requires_field_selection`, except inside a typed map, struct,
  keyword or tuple, where a typed field named bare comes back whole. An
  embedded resource always needs its list.
- A calculation or relationship is returned only where it can be loaded.
  Selected in the value of an aggregate, of a typed map, struct, keyword or
  tuple field, or of a union member in a generic action's return, it is
  `invalid_field_selection`.
- A calculation with arguments takes `{"args": {…}}`, plus `"fields"` when
  its return needs a selection.
- A union takes the names of the members to return, and a member whose value
  needs a selection takes its own list: `{"content": ["note", {"text":
  ["body"]}]}`. The value comes back as `{"memberName": value}` for the
  active member.
- A to-many relationship can take query options instead of a plain list:

  ```json
  {"comments": {
    "fields": ["id", "body"],
    "filter": {"rating": {"greaterThan": 2}},
    "sort": "-rating",
    "page": {"limit": 5, "offset": 0}
  }}
  ```

  The keys are `fields`, `filter`, `sort`, `page`, `limit` and `offset`.
  `page` returns the page shape below in place of the list; it is
  `pagination_not_supported` when the relationship's read action has no
  pagination, and on manual, `no_attributes?` and `through` path relationships.
  If a preparation of the relationship's read action sets a sort, a limit or an
  offset, `sort` goes before that sort, but that limit or offset replaces
  `limit` or `offset`. A filter or sort error here fails the request before a
  create, update, destroy or generic action runs.

An entrypoint can restrict which relationships, calculations and aggregates
may be loaded (`load_not_allowed`, `load_denied`); see `AshRpc.Entrypoint`.

## Filter

A filter is a map of field names to conditions, or a list of such maps:

```json
{
  "title": {"in": ["a", "b"]},
  "viewCount": {"greaterThan": 10, "isNil": false},
  "author": {"name": {"eq": "Ann"}},
  "or": [{"slug": {"isNil": true}}, {"slug": "intro"}],
  "excerpt": {"input": {"length": 20}, "eq": "Hello"}
}
```

- A condition maps operators to values. A bare value means `eq`.
- Operators and functions are Ash's built-in ones under their client names
  (`eq`, `notEq`, `in`, `greaterThan`, `lessThanOrEqual`, `isNil`,
  `contains`, …), plus the aliases `gt`, `lt`, `gte`, `lte`, `equals` and
  `notEquals`.
- `and`, `or` and `not` combine statements. A relationship nests a filter on
  its destination.
- A calculation with arguments takes them under `input`.

## Sort

A comma-separated string or a list of strings: `"-viewCount,title"` or
`["-viewCount", "title"]`. Anything else, or a list entry that isn't a
string (a map, a number, `true`), is `invalid_sort`. No prefix or `+` sorts
ascending, and `-` descending. `++` sorts ascending with `nil`s first, and `--` descending with
`nil`s last.

## Pagination

`page` on a list read whose action paginates. Offset pages take `limit`,
`offset` and `count` (a boolean: also return the total). Keyset pages take
`limit`, `after` or `before` (a cursor from an earlier page) and `count`.
Without `page`, Ash decides: a read whose pagination is required, or that
paginates by default, still returns a page, and any other read returns a
plain list.

`"page": false` asks for a plain list: it turns off pagination that isn't
required, including a read that paginates by default. It is accepted on any
list read (a read without pagination already returns a list). On a read whose
pagination is required it is `pagination_required`. A client that always
sends `page`, as a map or `false`, always knows which shape comes back. Only
the top-level `page` takes `false`.

## Single records

- A read entrypoint marked `get?` returns one record or a `not_found` error.
- A read entrypoint with `get_by` fields takes them in `getBy`:
  `{"getBy": {"slug": "intro"}}`. The entrypoint can return `null` instead of
  `not_found`.
- An update or destroy takes the target in `identity`: the primary key as a
  scalar (`"identity": "6f1…"`), a composite primary key or a named identity
  as a map of its fields (`"identity": {"slug": "intro"}`). An entrypoint
  can also find its target from the actor alone and take no identity.

## Action metadata

`metadataFields` names the metadata fields to return, from those the
entrypoint exposes. A read merges them into each record. A create, update or
destroy returns them in a top-level `metadata` key next to `data`.

Without `metadataFields`, a read returns no metadata, and a create, update
or destroy returns every exposed field. `"metadataFields": []` returns none:
the response has no `metadata` key.

## Responses

Every response is a map with `success`.

| Request | `data` |
|---|---|
| A list read | A list of records, or a page (below) |
| A `get?` or `getBy` read | One record, or `null` where the entrypoint allows it |
| A create, update or destroy | The record cut to `fields`, or `{}` without `fields` |
| A generic action | Its return value, cut to `fields` when it takes a selection |
| Validation (`validate_action`) | No `data`: `{"success": true}` |

An offset page:

```json
{"results": [], "hasMore": true, "limit": 20, "offset": 40, "count": 95, "type": "offset"}
```

A keyset page:

```json
{"results": [], "hasMore": true, "limit": 20, "after": null, "before": null, "count": null,
 "previousPage": "g2wAAAABbQAAAAEx", "nextPage": "g2wAAAABbQAAAAE1", "type": "keyset"}
```

Values come back under client names, and typed values carry only their
declared fields. A value whose type declares no shape (an unconstrained map
or a `:term`) is sent as the action produced it.

## Errors

A failure is `{"success": false, "errors": [...]}`. Over HTTP, `AshRpc.Plug`
sends it with status 200, except when the server raised an exception: the body
is the same, but the status is the exception's, usually 500. Read the body of a
JSON response whatever its status. Each error is a map:

| Key | Content |
|---|---|
| `type` | A machine-readable error type, such as `not_found` or `unknown_field` |
| `message` | A template: the client fills its `%{name}` placeholders from `vars` |
| `shortMessage` | A short, fixed message |
| `vars` | The values for the placeholders |
| `fields` | The affected fields, by client name, or as sent for a name the server doesn't know. Field selection errors give a dotted path from the selection root, such as `"author.posts"` |
| `path` | Where the error is, as client names and list indexes. For an `unknown_input` error, the keys leading to the unknown key inside `input` (`[]` for a top-level key), with the key itself in `fields`; for an `invalid_union_input` error, the keys down to the union value itself (`["slot"]` for a top-level `slot` input). Filter errors start at `filter`, and field selection errors at the selected field |
| `details` | Extra data for some types: `hint`, `suggestion`, `expected`, `allowedFields`, `expectedKeys`, `reason`, … The texts for developers (`hint`, `suggestion`, `expected`) are left out unless the server is set to show them, so don't rely on them |
| `errorId` | On `internal_error` only: the id the server logged the error under |

```json
{
  "type": "unknown_input",
  "message": "Unknown input %{field}",
  "shortMessage": "Unknown input",
  "vars": {"field": "titel"},
  "fields": ["titel"],
  "path": [],
  "details": {}
}
```

`AshRpc.ErrorBuilder` lists the types ash_rpc returns when it rejects a
request, and `AshRpc.Error` the types it gives Ash errors.
`AshRpc.ErrorFormatter` formats an error's keys and renames its `%{name}`
placeholders with them, so they stay in step under any formatter. Filling
the placeholders is left to the client.
