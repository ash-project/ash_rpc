# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Test.RaisingProfiles do
  @moduledoc false

  # The test manifest with `list_posts` pointing at `action`, which the
  # manifest doesn't have, so handling a `list_posts` request raises inside
  # the pipeline (`Introspection.get_action!/3`), wherever the request comes
  # from. The exception's message names `action`: tests that check a log for
  # it each raise under a name of their own, since logs of async tests mix.
  def manifest(action) do
    AshRpc.Test.ManifestBuilder.manifest()
    |> update_in(
      [Access.key!(:custom), :ash_rpc, :entrypoints, "list_posts"],
      &%{&1 | action: action}
    )
  end

  @doc "The request that raises under these profiles."
  def raising_request, do: %{"action" => "list_posts", "fields" => ["id"]}
end

defmodule AshRpc.Test.RaisingProfile do
  @moduledoc false
  use AshRpc.Profile

  @impl AshRpc.Profile
  def manifest, do: AshRpc.Test.RaisingProfiles.manifest(:raises_while_handling)
end

defmodule AshRpc.Test.NonRescuingProfile do
  @moduledoc false
  use AshRpc.Profile

  @impl AshRpc.Profile
  def manifest, do: AshRpc.Test.RaisingProfiles.manifest(:raises_while_handling)

  @impl AshRpc.Profile
  def rescue_exceptions?, do: false
end

defmodule AshRpc.Test.ConflictError do
  @moduledoc false
  defexception message: "conflict", plug_status: 409
end

defmodule AshRpc.Test.ConflictingProfile do
  @moduledoc false
  use AshRpc.Profile, manifest: AshRpc.Test.ManifestBuilder

  # Raises while an action's errors are handled. An exception raised inside an
  # action reaches ash_rpc wrapped in an Ash error class instead, and its
  # status is then the class's.
  @impl AshRpc.Profile
  def error_handler(nil), do: nil
  def error_handler(_domain), do: raise(AshRpc.Test.ConflictError)
end

defmodule AshRpc.Test.ChannelRaisingProfile do
  @moduledoc false
  use AshRpc.Profile

  @impl AshRpc.Profile
  def manifest, do: AshRpc.Test.RaisingProfiles.manifest(:raises_in_channel)
end

defmodule AshRpc.Test.ChannelNonRescuingProfile do
  @moduledoc false
  use AshRpc.Profile

  @impl AshRpc.Profile
  def manifest, do: AshRpc.Test.RaisingProfiles.manifest(:raises_in_channel)

  @impl AshRpc.Profile
  def rescue_exceptions?, do: false
end
