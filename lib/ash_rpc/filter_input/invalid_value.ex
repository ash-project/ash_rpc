# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.FilterInput.InvalidValue do
  @moduledoc false

  # An invalid part of a filter, raised by `AshRpc.FilterInput` and added to
  # the query as an Ash error, so it reaches the error handlers.
  # `AshRpc.Errors` renders `reason` with `AshRpc.ErrorBuilder` under `path`
  # (whatever the profile's `show_raised_errors?/1` says):
  #
  # - `{:unknown_input, key, path}` and the union reasons
  #   `{:invalid_union_input, :not_a_map, path}`,
  #   `{:invalid_union_input, :no_member_key, members, path}` and
  #   `{:invalid_union_input, :multiple_member_keys, found, members, path}`:
  #   a key in an operator value that is not a client name of its type, or a
  #   malformed union value, as `AshRpc.ValueFormatter.format_input/3` reports
  #   them, one per reason. The reason's own `path` is relative to the value
  #   and is appended to this error's `path`, so the client's `path` ends at
  #   the key or the union value. Also a calculation `input` argument name
  #   that is not a client name (`{:unknown_input, name, []}` at the `input`
  #   key). The client gets the same `unknown_input` / `invalid_union_input`
  #   error an action input would produce.
  # - `:invalid_calculation_input`: a calculation `input` that is not a map
  #   (`invalid_calculation_args`).
  # - `:invalid_filter_statement`: a filter statement that is not a map or a
  #   list, or an empty `and`/`or`, at the statement (`invalid_filter`).
  # - `{:invalid_filter_value, expected}`: an operator value of the wrong
  #   shape (`invalid_filter_value`, with `details.expected`).
  # - `{:invalid_calculation_argument, client_name, :required | :invalid}`: a
  #   calculation argument that is missing or that its type rejects, at the
  #   calculation's `input` (`invalid_calculation_argument`).
  #
  # `path` locates the value in the request: `:filter`, then the keys as the
  # client sent them (fields, relationships, `and`/`or`/`not`, list indexes)
  # down to the operator (the field, for a bare `eq` value; `input` and the
  # argument, for a calculation argument value). In a relationship's query
  # options in field selection, Ash prefixes it with `[:load, relationship]`,
  # so the client's path starts at the relationship
  # (`["comments", "filter", …]`).

  use Splode.Error, fields: [:reason], class: :invalid

  @type t :: %__MODULE__{
          reason:
            AshRpc.ValueFormatter.input_error()
            | :invalid_calculation_input
            | :invalid_filter_statement
            | {:invalid_filter_value, String.t()}
            | {:invalid_calculation_argument, String.t(), :required | :invalid},
          path: [atom() | String.t() | non_neg_integer()]
        }

  @impl true
  def message(%{reason: reason, path: path}),
    do: "Invalid filter value at #{inspect(path)}: #{inspect(reason)}"
end
