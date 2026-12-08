# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Request do
  @moduledoc false

  # The request `AshRpc.Pipeline.parse_request/4` builds and the later stages
  # read: the resolved entrypoint and its manifest action (`action.get?` set
  # for `get?`/`get_by` entrypoints), actor, tenant and Ash context, the Ash
  # `select`/`load` and `extraction_template` from field selection, the action
  # `input`, and `identity`, `get_by`, `filter`, `sort`, `pagination` and
  # `show_metadata`. Filter and sort errors are not returned by stage 1: they
  # are kept in `query_errors` and added to the query when the action runs.

  @type t :: %__MODULE__{
          resource: module(),
          action: Ash.Info.Manifest.Action.t(),
          tenant: term(),
          actor: term(),
          context: map(),
          select: list(atom()),
          load: list(),
          extraction_template: list(),
          input: map(),
          identity: term(),
          get_by: map() | nil,
          filter: map() | nil,
          sort: String.t() | nil,
          pagination: map() | false | nil,
          show_metadata: list(atom()),
          query_errors: [Exception.t()],
          runtime: AshRpc.Runtime.t(),
          entrypoint: AshRpc.Entrypoint.t()
        }

  defstruct [
    :resource,
    :action,
    :entrypoint,
    :tenant,
    :actor,
    :context,
    :select,
    :load,
    :extraction_template,
    :input,
    :identity,
    :get_by,
    :filter,
    :sort,
    :pagination,
    :runtime,
    show_metadata: [],
    query_errors: []
  ]
end
