# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.RequestedFieldsProcessor do
  @moduledoc """
  Field selection: turns a request's `fields` into the attributes to select,
  the Ash load statement, and the extraction template the pipeline cuts the
  result down with.

  The selection applies to what the action returns: a non-`get?` read
  selects on each of its records, a `get?` read and a create, update or
  destroy on the one record, and a generic action on its `returns` type.
  Selection reads the runtime's `resource_lookup`, `action_lookup`,
  `type_lookup` and `vocabulary`; the runtime is passed explicitly by every
  caller.
  """

  alias AshRpc.FieldProcessing.{Atomizer, FieldSelector}

  @typedoc """
  The attributes to select, the Ash load statement, and the extraction
  template, as `process/5` returns them.
  """
  @type select_result :: {select :: [atom()], load :: [term()], template :: [term()]}

  @doc """
  Applies `resource`'s field-name overrides to the top level of a field
  selection.

  Only top-level names and the keys of top-level maps name fields on
  `resource`, so only they are mapped; nested selections belong to each
  field's destination type and are left as sent. Only names with an override
  become atoms; other names stay strings. `process/5` maps names at every
  level as it recurses and doesn't need this; it is for callers that
  pre-process selections (for example an extension validating stored
  queries).

      # With an override `is_active?: "isActive"` on MyApp.User:
      atomize_requested_fields(["id", "isActive", %{"posts" => ["title"]}], MyApp.User, runtime)
      #=> ["id", :is_active?, %{"posts" => ["title"]}]
  """
  defdelegate atomize_requested_fields(requested_fields, resource, runtime), to: Atomizer

  @doc """
  Processes the field selection `requested_fields` for `action_name` on
  `resource`.

  - `runtime` - The `AshRpc.Runtime`.
  - `resource` - The Ash resource module.
  - `action_name` - The action name (an atom).
  - `requested_fields` - The selection: field names, maps of a field name to
    its nested selection, and `{name, nested}` tuples. String names are
    client names, resolved by exact lookup; atom names are internal names.
  - `opts`:
    - `:enable_filter?` and `:enable_sort?` (default `true`) gate `filter` and
      `sort` in nested relationship query options.
    - `:load_restrictions` (default `:none`) is the entrypoint's load
      restrictions in path form: `{:allow, paths}` or `{:deny, paths}`, each
      path a list of internal names from the selection root
      (`[[:author], [:comments, :post]]` for the tree
      `[:author, comments: [:post]]`).

  Returns `{:ok, {select, load, extraction_template}}`. In the template, plain
  names come before `{name, nested}` pairs. An action missing from the
  runtime's action lookup is `{:error, {:action_not_found, action_name}}`.
  Any other rejection is `{:error, reason}` with the field-selection reason
  for one of the error types listed in `AshRpc.ErrorBuilder`; rejected
  calculation argument values give a list of reasons, one per value.

  With a runtime whose manifest exposes `MyApp.Todo` and its `user`
  relationship:

      process(runtime, MyApp.Todo, :read, ["id", "title", %{"user" => ["id", "name"]}])
      #=> {:ok, {[:id, :title], [{:user, [:id, :name]}], [:id, :title, {:user, [:id, :name]}]}}
  """
  @spec process(AshRpc.Runtime.t(), module(), atom(), list(), keyword()) ::
          {:ok, select_result()} | {:error, term()}
  def process(runtime, resource, action_name, requested_fields, opts \\ []) do
    FieldSelector.process(runtime, resource, action_name, requested_fields, opts)
  end
end
