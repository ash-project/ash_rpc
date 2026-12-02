# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Manifest.NameCollisionError do
  @moduledoc """
  Raised during decoration when two names in one namespace map to the same
  client name: a resource's fields and relationships, a calculation's
  arguments, a type's fields (`client_name:` specs included), a union's
  members, an action's inputs, an entrypoint's exposed metadata fields (and,
  for a read, those against the resource's field client names), or the
  request vocabulary under a custom formatter.

  `message` names the place and each clash:
  `Client name collision in resource MyApp.Post: :active and :is_active? both map to "active"`.
  Fix the formatter or the mapping source's overrides
  (`c:AshRpc.MappingSource.field_names/1`,
  `c:AshRpc.MappingSource.argument_names/2`,
  `c:AshRpc.MappingSource.type_field_names/1`, an entrypoint's
  `metadata_field_names`).
  """

  @typedoc "The error; `message` names the namespace and each clash."
  @type t :: %__MODULE__{message: String.t()}

  defexception [:message]
end
