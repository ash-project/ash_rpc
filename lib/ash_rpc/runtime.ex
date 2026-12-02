# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Runtime do
  @moduledoc """
  Everything a request needs from its profile and manifest, read once and
  passed through the pipeline instead of read from globals.

  `AshRpc.run_action/4` builds one per request with `new/2`. An extension that
  formats values or resolves client names outside a request builds one with
  `from_manifest/2` and passes it to functions such as
  `AshRpc.ValueFormatter.format/5`.
  """

  @typedoc """
  The profile (`nil` from `from_manifest/2` without one), the decorated
  manifest, and what its `custom.ash_rpc` decoration holds: the mapping source,
  the output formatter, the resource, type and action lookups, the wire
  entrypoints by name, and the request `vocabulary`.
  """
  @type t :: %__MODULE__{
          profile: module() | nil,
          manifest: Ash.Info.Manifest.t(),
          mapping_source: module(),
          output_formatter: AshRpc.MappingSource.formatter(),
          resource_lookup: map(),
          type_lookup: map(),
          action_lookup: map(),
          entrypoints: %{String.t() => AshRpc.Entrypoint.t()},
          vocabulary: %{atom() => %{String.t() => atom()}}
        }

  @enforce_keys [:manifest, :mapping_source, :output_formatter]
  defstruct [
    :profile,
    :manifest,
    :mapping_source,
    :output_formatter,
    resource_lookup: %{},
    type_lookup: %{},
    action_lookup: %{},
    entrypoints: %{},
    vocabulary: %{}
  ]

  @doc """
  Builds the runtime from `profile.manifest()`, or from the `:manifest` option.

  Raises `ArgumentError` naming the profile when the manifest has no
  `custom.ash_rpc` decoration.

      AshRpc.Runtime.new(MyApp.RpcProfile)
      AshRpc.Runtime.new(MyApp.RpcProfile, manifest: other_manifest)
  """
  @spec new(module(), keyword()) :: t()
  def new(profile, opts \\ []) when is_atom(profile) do
    manifest = Keyword.get_lazy(opts, :manifest, &profile.manifest/0)

    if is_nil(AshRpc.Manifest.ash_rpc(manifest)) do
      raise ArgumentError,
            "the manifest used by #{inspect(profile)} has no custom.ash_rpc decoration; " <>
              "decorate it with AshRpc.Manifest.Decorator.decorate/3 when building it"
    end

    from_manifest(manifest, profile)
  end

  @doc """
  Builds the runtime from a decorated manifest, with or without a profile.

  Without one, errors are handled as under a profile that keeps every
  default of `use AshRpc.Profile`. Raises `ArgumentError` when the manifest
  has no `custom.ash_rpc` decoration.

      runtime = AshRpc.Runtime.from_manifest(manifest)
      AshRpc.ValueFormatter.format(value, type, [], :output, runtime)
  """
  @spec from_manifest(Ash.Info.Manifest.t(), module() | nil) :: t()
  def from_manifest(%Ash.Info.Manifest{} = manifest, profile \\ nil) do
    rpc = AshRpc.Manifest.ash_rpc!(manifest)

    %__MODULE__{
      profile: profile,
      manifest: manifest,
      mapping_source: rpc.mapping_source,
      output_formatter: rpc.output_formatter,
      resource_lookup: rpc.lookups.resource,
      type_lookup: rpc.lookups.type,
      action_lookup: rpc.lookups.action,
      entrypoints: rpc.entrypoints,
      vocabulary: rpc.vocabulary
    }
  end
end
