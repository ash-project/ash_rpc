# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Test.Profile do
  @moduledoc false
  use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder

  # The suite checks the full errors; `error_details_test.exs` covers the default.
  @impl AshRpc.Profile
  def show_error_details?, do: true
end
