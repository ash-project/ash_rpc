# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Test.LogForwarder do
  @moduledoc false

  # A `:logger` handler that sends the events logged by the process under
  # test to it, metadata included. `capture_log` only gives the text.
  def log(%{meta: %{pid: pid}} = event, %{config: %{pid: pid}}), do: send(pid, {:logged, event})
  def log(_event, _config), do: :ok
end
