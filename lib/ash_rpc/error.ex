# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defprotocol AshRpc.Error do
  @moduledoc """
  Builds the error map a client receives for an exception.

  ash_rpc calls `to_error/1` on each error after `Ash.Error.to_error_class/1`
  and unwrapping, so an impl receives a single exception, never an error
  class. ash_rpc ships impls for the Ash errors a request commonly causes
  (see "Built-in impls"); add your own with `defimpl AshRpc.Error, for: …`.

  The map an impl returns then goes through the resource's and the profile's
  error handlers (see `AshRpc.ErrorHandler`), unless the profile's
  `c:AshRpc.Profile.show_raised_errors?/1` is true for the domain: then only
  `:fields` and `:path` are taken from the impl, and `message` is the
  exception's own message. An Ash error's `type` is then its underscored module
  name; an exception that isn't an Ash error arrives wrapped in
  `Ash.Error.Unknown.UnknownError`, so its `type` is `unknown_error`. The
  handlers still run.

  ## Error Format

  Each implementation returns an atom-keyed map with these keys:
  - `:message` - The message, a template: `%{name}` placeholders are filled
    from `:vars` by the client (see `AshRpc.ErrorFormatter`)
  - `:short_message` - A concise version of the message
  - `:type` - A machine-readable error type (e.g. `"invalid_changes"`, `"not_found"`)
  - `:vars` - The values for the placeholders
  - `:fields` - The affected field names (for field-level errors)
  - `:path` - Where the error is in the request
  - `:details` - (optional) A map with extra details, e.g. `:suggestion`
  - `:without_details` - (optional) Keys that replace the map's own when the
    profile's `c:AshRpc.Profile.show_error_details?/0` is `false`, such as a
    fixed `:message` for one built from the exception's own message. It is
    removed before the handlers, and `nil` replaces nothing.

  In `:path`, `:fields` and `vars.field`, an atom is an internal name and is
  replaced by its client name; a string is a name as the client sent it and
  is kept. Values are then made JSON-safe: atoms become strings, tuples
  lists, and structs other than dates, times, `Decimal` and `Ash.CiString`
  the string `"#Module<>"`, so put plain values in `:vars`. On the wire every
  key takes the output formatter (`shortMessage` under `:camel_case`), and
  `internal_error` errors also carry `errorId`.

  ## Without an impl

  There is no fallback impl. An Ash error without one becomes
  `internal_error`: the client gets a generic message and an `error_id`, and
  the error is logged under that id together with a stub impl to copy.
  Exceptions that are not Ash errors, and other terms, are wrapped by
  `Ash.Error.to_error_class/1` as `Ash.Error.Unknown.UnknownError`, whose
  impl gives `internal_error` the same way: the wrapped error is logged under
  the `error_id`, and its message never reaches the client. An impl that
  raises is logged and gives a generic error of type `error`.

  ## Built-in impls

  | Error | `type` |
  | --- | --- |
  | `Ash.Error.Changes.InvalidChanges` | `invalid_changes` |
  | `Ash.Error.Query.InvalidQuery` | `invalid_query` |
  | `Ash.Error.Invalid.NoSuchInput` | `unknown_input` |
  | `Ash.Error.Query.NoSuchField` | `unknown_field` |
  | `Ash.Error.Query.NoSuchFilterPredicate` | `unknown_filter_operator` |
  | `Ash.Error.Query.InvalidSort` | `invalid_sort` |
  | `Ash.Error.Query.InvalidCalculationArgument` | `invalid_calculation_argument` |
  | `Ash.Error.Query.InvalidFilterValue` | `invalid_filter_value` |
  | `Ash.Error.Query.UnsortableField` | `unsortable_field` |
  | `Ash.Error.Query.NotFound` | `not_found` |
  | `Ash.Error.Changes.Required`, `Ash.Error.Query.Required` | `required` |
  | `Ash.Error.Forbidden.Policy`, `Ash.Error.Query.ReadActionRequiresActor` | `forbidden` |
  | `Ash.Error.Forbidden.ForbiddenField` | `forbidden_field` |
  | `Ash.Error.Changes.InvalidAttribute` | `invalid_attribute` |
  | `Ash.Error.Changes.InvalidArgument`, `Ash.Error.Query.InvalidArgument`, `Ash.Error.Action.InvalidArgument` | `invalid_argument` |
  | `Ash.Error.Page.InvalidKeyset` | `invalid_keyset` |
  | `Ash.Error.Query.InvalidPage` | `invalid_page` |
  | `Ash.Error.Invalid.TenantRequired` | `tenant_required` |
  | `Ash.Error.Invalid.InvalidPrimaryKey` | `invalid_primary_key` |
  | `Ash.Error.Unknown.UnknownError` | `internal_error` (logged under its `error_id`) |

  No built-in impl puts a module name into a message it builds:
  `Ash.Error.Invalid.TenantRequired` sends `"Tenant required"` and
  `Ash.Error.Forbidden.ForbiddenField` `"Forbidden field %{field}"`, because
  Ash's own messages for them name the resource. Ash's "… changesets require
  a tenant to be specified" (an `Ash.Error.Changes.InvalidChanges` from a
  create, update or destroy without a tenant) is sent as `tenant_required`
  too. Any other `message` already set on the error is sent as it is.

  The profile's `c:AshRpc.Profile.show_error_details?/0` `false` replaces
  the messages built-in impls take from Ash (`Exception.message/1`) with
  fixed ones, and removes `details.suggestion` and `details.expected` from
  every error, an app impl's included.

  A policy error's `message` is `"forbidden"`, or Ash's policy breakdown when
  the profile's `c:AshRpc.Profile.show_policy_breakdowns?/0` is true.
  `unknown_input`, `unknown_field` and `unknown_filter_operator` also carry the
  profile's `c:AshRpc.Profile.stale_client_hint/0` in `details.hint`.

  With the optional `ash_authentication` dependency, ash_rpc also implements
  the protocol for `AshAuthentication.Errors.AuthenticationFailed`
  (`authentication_failed`; the message is always "Authentication failed",
  never what caused it) and `AshAuthentication.Errors.InvalidToken`
  (`invalid_token`; `"Invalid token"`, without AshAuthentication's reason,
  when the profile hides details). They exist only when `ash_authentication` is compiled
  before ash_rpc; without them those errors are `internal_error`. An app that
  adds `ash_authentication` after ash_rpc was compiled has to recompile it
  (`mix deps.compile ash_rpc --force`).

  ## Example Implementation

      defimpl AshRpc.Error, for: MyApp.CustomError do
        def to_error(error) do
          %{
            message: error.message,
            short_message: "Custom error occurred",
            type: "custom_error",
            vars: %{detail: error.detail},
            fields: [],
            path: error.path || []
          }
        end
      end
  """

  @doc """
  Builds the error map for one exception (see "Error Format").
  """
  @spec to_error(Exception.t()) :: map()
  def to_error(exception)
end

defimpl AshRpc.Error, for: Ash.Error.Changes.InvalidChanges do
  # Before ash-project/ash 0d52dcf (after v3.42.0), a create, update or
  # destroy without a tenant gets this string error, naming the resource
  # module; it is sent as `TenantRequired`, the error reads and bulk actions
  # get. Remove this once ash_rpc requires an Ash release with that fix.
  @tenant_required ~r/\A[A-Z][\w.]* changesets require a tenant to be specified\z/

  def to_error(%{message: message} = error) when is_binary(message) do
    if Regex.match?(@tenant_required, message) do
      %Ash.Error.Invalid.TenantRequired{vars: error.vars, path: error.path}
      |> AshRpc.Error.to_error()
    else
      invalid_changes(error)
    end
  end

  def to_error(error), do: invalid_changes(error)

  defp invalid_changes(error) do
    vars = Map.new(error.vars || [])
    fields = List.wrap(error.fields)

    %{
      message: error.message || Exception.message(error),
      short_message: "Invalid changes",
      vars: vars,
      type: "invalid_changes",
      fields: fields,
      path: error.path || [],
      without_details: if(is_nil(error.message), do: without_details(fields, vars))
    }
  end

  defp without_details([], _vars), do: %{message: "Invalid changes"}

  defp without_details([field | _], vars),
    do: %{message: "%{field} is invalid", vars: Map.put(vars, :field, field)}
end

defimpl AshRpc.Error, for: Ash.Error.Query.InvalidQuery do
  # Exception.message/1 on an InvalidQuery without a message inspects the whole
  # struct, offending value included, so fall back to a static message.
  def to_error(error) do
    %{
      message: Map.get(error, :message) || "Invalid query",
      short_message: "Invalid query",
      vars: Map.new(error.vars || []),
      type: "invalid_query",
      fields: List.wrap(Map.get(error, :fields) || Map.get(error, :field)),
      path: error.path || []
    }
  end
end

# An input the action doesn't accept, including a private (`public? false`)
# argument. `input` is the key as the client sent it. It is always a top-level
# action input, so the path Ash sets (an input index) is dropped.
defimpl AshRpc.Error, for: Ash.Error.Invalid.NoSuchInput do
  def to_error(error) do
    %{
      message: "Unknown input %{field}",
      short_message: "Unknown input",
      vars: %{field: error.input},
      type: "unknown_input",
      fields: [error.input],
      path: []
    }
  end
end

# A filter or sort name that is not a client name of the resource.
# `AshRpc.FilterInput` reports these misses as Ash's NoSuchField, naming the
# field as the client sent it, with `path` where it sits: `[:sort]`, or the
# filter path to its parent (`[:filter, "author", "posts"]`).
defimpl AshRpc.Error, for: Ash.Error.Query.NoSuchField do
  def to_error(error) do
    field = to_string(error.field)

    %{
      message: "Unknown field %{field}",
      short_message: "Unknown field",
      vars: %{field: field},
      type: "unknown_field",
      fields: [field],
      path: error.path || []
    }
  end
end

# A filter operator the field doesn't support, named as the client sent it
defimpl AshRpc.Error, for: Ash.Error.Query.NoSuchFilterPredicate do
  def to_error(error) do
    operator = to_string(error.key)

    %{
      message: "Unknown filter operator %{operator}",
      short_message: "Unknown filter operator",
      vars: %{operator: operator},
      type: "unknown_filter_operator",
      fields: [operator],
      path: error.path || []
    }
  end
end

# A sort that is not a string or a list of strings (`AshRpc.FilterInput`), or
# one Ash rejects. The rejected value is not echoed back: Ash's own uses hold
# internal names.
defimpl AshRpc.Error, for: Ash.Error.Query.InvalidSort do
  def to_error(error) do
    %{
      message: "Invalid sort",
      short_message: "Invalid sort",
      vars: %{},
      type: "invalid_sort",
      fields: [],
      path: error.path || [],
      details: %{
        expected:
          "A string or a list of strings, each a field name with an optional +, -, ++ or -- prefix"
      }
    }
  end
end

# A calculation argument value Ash rejects, or a missing required one. From
# field selection the path is Ash's (`[:load]`, `[:load, relationship]`) and
# continues at the calculation's `args`, where `AshRpc.Errors` names the
# argument. `AshRpc.FilterInput` checks filter arguments itself, with the full
# path, so `[:filter]` (and `[:sort]`) only come from server-side callers: the
# path continues at the calculation (and its `input`). The message is fixed:
# a type's cast error string could echo the value.
defimpl AshRpc.Error, for: Ash.Error.Query.InvalidCalculationArgument do
  def to_error(error) do
    path = error.path || []

    suffix =
      case List.last(path) do
        :filter -> [error.calculation, :input]
        :sort -> [error.calculation]
        _ -> [error.calculation, :args]
      end

    %{
      message: if(error.message == "is required", do: "is required", else: "is invalid"),
      short_message: "Invalid calculation argument",
      vars: %{field: error.field},
      type: "invalid_calculation_argument",
      fields: [error.field],
      path: path ++ suffix
    }
  end
end

# A filter value Ash rejects. `AshRpc.FilterInput` reports what it can check
# (an `in` that is not a list, a value the operator's or the field's type
# can't cast, a boolean statement) with its full path; whatever Ash still
# rejects has only Ash's `[:filter]`. Ash's message names internal fields and
# echoes the value, so it is dropped.
defimpl AshRpc.Error, for: Ash.Error.Query.InvalidFilterValue do
  def to_error(error) do
    %{
      message: "Invalid filter value",
      short_message: "Invalid filter value",
      vars: %{},
      type: "invalid_filter_value",
      fields: [],
      path: error.path || [],
      details: %{}
    }
  end
end

# A sort field that can't be sorted on. `AshRpc.FilterInput` reports
# relationships (`reason` `:relationship`), calculations with required
# arguments (`:requires_arguments`) and fields the manifest marks unsortable,
# naming the field as sent; Ash reports others by internal name (`:type`,
# `:to_many`), which `AshRpc.Errors` names for the client. Ash's message names
# the resource module, so it is not used.
defimpl AshRpc.Error, for: Ash.Error.Query.UnsortableField do
  def to_error(error) do
    %{
      message: "Cannot sort on %{field}",
      short_message: "Unsortable field",
      vars: %{field: error.field},
      type: "unsortable_field",
      fields: [error.field],
      path: error.path || [],
      details: if(error.reason, do: %{reason: to_string(error.reason)}, else: %{})
    }
  end
end

defimpl AshRpc.Error, for: Ash.Error.Query.NotFound do
  def to_error(error) do
    %{
      message: Exception.message(error),
      short_message: "Not found",
      vars: Map.new(error.vars || []),
      type: "not_found",
      fields: [],
      path: error.path || [],
      without_details: %{message: "Not found"}
    }
  end
end

defimpl AshRpc.Error, for: [Ash.Error.Changes.Required, Ash.Error.Query.Required] do
  # A template: Ash's own message names the field in server casing, while
  # vars.field carries the client name.
  def to_error(error) do
    %{
      message: required_message(error.type),
      short_message: "Required field",
      vars: Map.new(error.vars || []) |> Map.put(:field, error.field),
      type: "required",
      fields: List.wrap(error.field),
      path: error.path || []
    }
  end

  defp required_message(type) when is_atom(type) and not is_nil(type),
    do: "#{type} %{field} is required"

  defp required_message(_type), do: "%{field} is required"
end

defimpl AshRpc.Error, for: Ash.Error.Forbidden.Policy do
  # Breakdowns are applied by AshRpc.Errors when the profile's
  # show_policy_breakdowns?/0 is true, so the protocol never leaks one.
  def to_error(error) do
    %{
      message: "forbidden",
      short_message: "Forbidden",
      vars: Map.new(error.vars),
      type: "forbidden",
      fields: [],
      path: error.path || []
    }
  end
end

# Ash's message names the resource module, so the message is fixed and
# names the field through `vars.field` (its client name).
defimpl AshRpc.Error, for: Ash.Error.Forbidden.ForbiddenField do
  def to_error(error) do
    %{
      message: "Forbidden field %{field}",
      short_message: "Forbidden field",
      vars: Map.new(error.vars || []) |> Map.put(:field, error.field),
      type: "forbidden_field",
      fields: List.wrap(error.field),
      path: error.path || []
    }
  end
end

defimpl AshRpc.Error, for: Ash.Error.Changes.InvalidAttribute do
  def to_error(error) do
    %{
      message: error.message || Exception.message(error),
      short_message: "Invalid attribute",
      vars: Map.new(error.vars || []) |> Map.put(:field, error.field),
      type: "invalid_attribute",
      fields: List.wrap(error.field),
      path: error.path || [],
      without_details: if(is_nil(error.message), do: %{message: "%{field} is invalid"})
    }
  end
end

defimpl AshRpc.Error,
  for: [
    Ash.Error.Changes.InvalidArgument,
    Ash.Error.Query.InvalidArgument,
    Ash.Error.Action.InvalidArgument
  ] do
  def to_error(error) do
    message = Map.get(error, :message)

    %{
      message: message || Exception.message(error),
      short_message: "Invalid argument",
      vars: Map.new(error.vars || []) |> Map.put(:field, Map.get(error, :field)),
      type: "invalid_argument",
      fields: List.wrap(Map.get(error, :field)),
      path: error.path || [],
      without_details: if(is_nil(message), do: %{message: "%{field} is invalid"})
    }
  end
end

defimpl AshRpc.Error, for: Ash.Error.Page.InvalidKeyset do
  def to_error(error) do
    %{
      message: Exception.message(error),
      short_message: "Invalid keyset",
      vars: Map.new(error.vars || []),
      type: "invalid_keyset",
      fields: [],
      path: error.path || [],
      without_details: %{message: "Invalid keyset"}
    }
  end
end

defimpl AshRpc.Error, for: Ash.Error.Query.InvalidPage do
  def to_error(error) do
    %{
      message: Exception.message(error),
      short_message: "Invalid pagination",
      vars: Map.new(error.vars || []),
      type: "invalid_page",
      fields: [],
      path: error.path || [],
      without_details: %{message: "Invalid pagination"}
    }
  end
end

# Ash's message names the resource module, so the message is fixed.
defimpl AshRpc.Error, for: Ash.Error.Invalid.TenantRequired do
  def to_error(error) do
    %{
      message: "Tenant required",
      short_message: "Tenant required",
      vars: Map.new(error.vars || []),
      type: "tenant_required",
      fields: [],
      path: error.path || []
    }
  end
end

defimpl AshRpc.Error, for: Ash.Error.Invalid.InvalidPrimaryKey do
  def to_error(error) do
    %{
      message: Exception.message(error),
      short_message: "Invalid primary key",
      vars: Map.new(error.vars || []),
      type: "invalid_primary_key",
      fields: [],
      path: error.path || [],
      without_details: %{message: "Invalid primary key"}
    }
  end
end

defimpl AshRpc.Error, for: Ash.Error.Query.ReadActionRequiresActor do
  def to_error(error) do
    %{
      message: Exception.message(error),
      short_message: "Authentication required",
      vars: Map.new(error.vars || []),
      type: "forbidden",
      fields: [],
      path: error.path || []
    }
  end
end

# An exception that isn't an Ash error, or another term, wrapped by
# `Ash.Error.to_error_class/1`: logged under an error id, sent as `internal_error`.
defimpl AshRpc.Error, for: Ash.Error.Unknown.UnknownError do
  def to_error(error), do: AshRpc.Errors.unknown_error(error)
end
