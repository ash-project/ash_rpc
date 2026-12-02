# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Manifest do
  @moduledoc """
  The `custom.ash_rpc` decoration on an `%Ash.Info.Manifest{}`: readers for
  its parts, `fetch!/1` to resolve a module's manifest, `put_lookups/1` to
  rebuild its lookups, and `redecorate/2`.

  The readers other than `ash_rpc/1` raise `ArgumentError` on an undecorated
  manifest.
  """

  alias Ash.Info.Manifest

  @doc "The `custom.ash_rpc` payload, or `nil` for an undecorated manifest or any other term."
  @spec ash_rpc(Manifest.t() | term()) :: map() | nil
  def ash_rpc(%Manifest{custom: %{ash_rpc: data}}), do: data
  def ash_rpc(_), do: nil

  @doc "Like `ash_rpc/1`, but raises `ArgumentError` for an undecorated manifest."
  @spec ash_rpc!(Manifest.t()) :: map()
  def ash_rpc!(manifest) do
    ash_rpc(manifest) ||
      raise ArgumentError,
            "manifest has no custom.ash_rpc decoration; build it with AshRpc.Manifest.Decorator.decorate/3"
  end

  @doc """
  Returns the manifest owned by `module`, loading `module` first
  (`Code.ensure_loaded!/1`).

  A Spark DSL module (an extension's manifest DSL module, for example) must
  persist it under `:manifest`, or `fetch!/1` raises `ArgumentError`. Any
  other module must export `manifest/0`. The manifest is returned as
  stored: `AshRpc.Runtime.new/2` raises later if it isn't decorated.
  """
  @spec fetch!(module()) :: Manifest.t()
  def fetch!(module) when is_atom(module) do
    Code.ensure_loaded!(module)

    if function_exported?(module, :spark_dsl_config, 0) do
      Spark.Dsl.Extension.get_persisted(module, :manifest) ||
        raise ArgumentError, "#{inspect(module)} is a Spark DSL module that persists no :manifest"
    else
      module.manifest()
    end
  end

  @doc "The mapping source the manifest was decorated with."
  @spec mapping_source(Manifest.t()) :: module()
  def mapping_source(m), do: ash_rpc!(m).mapping_source

  @doc "The output formatter the manifest was decorated with."
  @spec output_formatter(Manifest.t()) :: AshRpc.MappingSource.formatter()
  def output_formatter(m), do: ash_rpc!(m).output_formatter

  @doc """
  Reverse maps of the fixed request names, `%{scope => %{client_name => atom}}`,
  for the scopes `:params`, `:page`, `:query_opts` and `:filter_ops`.
  """
  @spec vocabulary(Manifest.t()) :: %{atom() => %{String.t() => atom()}}
  def vocabulary(m), do: ash_rpc!(m).vocabulary

  @doc "Wire entrypoints by name."
  @spec entrypoint_lookup(Manifest.t()) :: %{String.t() => AshRpc.Entrypoint.t()}
  def entrypoint_lookup(m), do: ash_rpc!(m).entrypoints

  @doc "Decorated resources by module, embedded resources included."
  @spec resource_lookup(Manifest.t()) :: Manifest.resource_lookup()
  def resource_lookup(m), do: ash_rpc!(m).lookups.resource

  @doc "Named types (`manifest.types`) by module."
  @spec type_lookup(Manifest.t()) :: Manifest.type_lookup()
  def type_lookup(m), do: ash_rpc!(m).lookups.type

  @doc "Manifest entrypoint actions by `{resource, action_name}`."
  @spec action_lookup(Manifest.t()) :: Manifest.action_lookup()
  def action_lookup(m), do: ash_rpc!(m).lookups.action

  @doc """
  Rebuilds `custom.ash_rpc.lookups` (`%{resource:, type:, action:}`) from the
  manifest as it is now. `AshRpc.Manifest.Decorator.decorate/3` calls it.
  Call it again only after changing the resources, types or entrypoint
  actions of a decorated manifest yourself. Raises `ArgumentError` on an
  undecorated manifest.
  """
  @spec put_lookups(Manifest.t()) :: Manifest.t()
  def put_lookups(%Manifest{} = manifest) do
    lookups = %{
      resource: build_resource_lookup(manifest),
      type: Manifest.type_lookup(manifest),
      action: Manifest.action_lookup(manifest)
    }

    rpc = manifest |> ash_rpc!() |> Map.put(:lookups, lookups)
    %Manifest{manifest | custom: Map.put(manifest.custom, :ash_rpc, rpc)}
  end

  @doc false
  # Resource lookup including embedded resources, which Ash keeps in
  # `manifest.types` as `kind: :embedded_resource` entries. Only `put_lookups/1`
  # and the decorator call it; extensions read `resource_lookup/1`.
  @spec build_resource_lookup(Manifest.t()) :: %{module() => Manifest.Resource.t()}
  def build_resource_lookup(%Manifest{} = manifest) do
    embedded =
      for %Manifest.Type{
            kind: :embedded_resource,
            module: mod,
            resource: %Manifest.Resource{} = r
          } <-
            manifest.types,
          into: %{},
          do: {mod, r}

    Map.merge(embedded, Manifest.resource_lookup(manifest))
  end

  @doc """
  Re-runs `AshRpc.Manifest.Decorator.decorate/3` with the stored mapping
  source. Meant for tests that vary the output formatter.

  `opts` takes only `:output_formatter`; other keys are ignored. Without it,
  the formatter is the source's `c:AshRpc.MappingSource.output_formatter/0`
  again, not the stored one. `decorate/3`'s other options are not re-applied,
  so the mapping source's callbacks take their place, and declared custom type
  definitions already in the manifest are kept as they are.

  Raises `ArgumentError` for an undecorated manifest or a mapping source that
  isn't loaded.
  """
  @spec redecorate(Manifest.t(), keyword()) :: Manifest.t()
  def redecorate(%Manifest{} = manifest, opts) do
    source = mapping_source(manifest)

    unless Code.ensure_loaded?(source) do
      raise ArgumentError,
            "mapping source #{inspect(source)} stored on the manifest is not loaded"
    end

    AshRpc.Manifest.Decorator.decorate(
      manifest,
      source,
      Keyword.take(opts, [:output_formatter])
    )
  end
end
