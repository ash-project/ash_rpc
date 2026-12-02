# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.LoadRestrictions do
  @moduledoc false

  # Enforcement of an entrypoint's `load_restrictions`: `:none`,
  # `{:allow, tree}` or `{:deny, tree}`, where `tree` is a load tree in keyword
  # syntax (`AshRpc.Entrypoint.load_tree/0`), such as
  # `[:author, comments: [:post]]`. The user-facing rules (what counts as a
  # load, allow and deny semantics, not authorization) are in the
  # `AshRpc.Entrypoint` moduledoc, section "Load restrictions".
  #
  # `normalize/1` turns the tree into path lists once per request (in
  # `AshRpc.Pipeline.parse_request/4`). `AshRpc.FieldProcessing.FieldSelector`
  # calls `check!/2` at every point where it appends to the Ash load
  # statement, so no load reaches Ash unchecked, and there is no second
  # traversal that could disagree with field selection.
  #
  # Paths are lists of internal names from the selection root: field names,
  # and union member names for a member's fields
  # (`[:content, :text, :display_text]`).

  # Normalized paths: each a list of internal names from the selection root.
  @type paths :: [[atom()]]
  # Normalized restrictions, as `normalize/1` returns them and `check!/2`
  # takes them.
  @type t :: :none | {:allow, paths()} | {:deny, paths()}

  @doc false
  # Normalizes an `AshRpc.Entrypoint` `load_restrictions` value into path
  # lists. `{:allow, tree}` and `{:deny, tree}` keep their tag, and a bare atom
  # is wrapped (`{:deny, :author}` gives `{:deny, [[:author]]}`).
  #
  # Entries that are neither an atom nor `{atom, list}` are dropped, and any
  # other value, `:none` included, gives `:none`: a misspelled tag such as
  # `{:allowed, [...]}` would restrict nothing. Decoration rejects such values
  # on wire entrypoints (`ArgumentError`), but an `%AshRpc.Entrypoint{}`
  # passed with `entrypoint:` is not decorated and so not checked.
  # `{:allow, []}` allows no load.
  #
  #     normalize({:deny, [:author, comments: [:post]]})
  #     #=> {:deny, [[:author], [:comments, :post]]}
  @spec normalize(term()) :: t()
  def normalize({:allow, allowed_loads}), do: {:allow, normalize_paths(List.wrap(allowed_loads))}
  def normalize({:deny, denied_loads}), do: {:deny, normalize_paths(List.wrap(denied_loads))}
  def normalize(_), do: :none

  @doc false
  # Checks one load path against `normalize/1`'s restrictions. Returns `:ok`,
  # or throws `{:load_not_allowed, [path]}` / `{:load_denied, [path]}`. It
  # throws rather than raises so that field selection's `catch` returns the
  # reason as an error, which `AshRpc.ErrorBuilder` names by client names from
  # the selection root. `path` is the internal path (atoms).
  #
  # With `{:allow, [comments: [:post]]}`, `[:comments]` and
  # `[:comments, :post]` pass and `[:comments, :post, :author]` throws
  # `load_not_allowed`. With `{:deny, [comments: [:post]]}`, `[:comments]`
  # passes and `[:comments, :post, :author]` throws `load_denied`.
  @spec check!([atom()], t()) :: :ok
  def check!(_path, :none), do: :ok

  def check!(path, {:allow, allowed_paths}) do
    if path_allowed?(path, allowed_paths) do
      :ok
    else
      throw({:load_not_allowed, [path]})
    end
  end

  def check!(path, {:deny, denied_paths}) do
    if path_denied?(path, denied_paths) do
      throw({:load_denied, [path]})
    else
      :ok
    end
  end

  # Normalize restriction paths to a list of path lists
  # For simple atoms: [:user] => [[:user]]
  # For nested specs: [comments: [:todo]] => [[:comments, :todo]] (NOT [:comments])
  #
  # The key distinction:
  # - {:deny, [:user]} - denies user and all children
  # - {:deny, [comments: [:todo]]} - only denies comments.todo, NOT comments itself
  defp normalize_paths(restrictions) when is_list(restrictions) do
    Enum.flat_map(restrictions, fn
      field when is_atom(field) ->
        # Simple atom - this path itself is restricted
        [[field]]

      {field, nested} when is_atom(field) and is_list(nested) ->
        # Nested specification - only the nested paths are restricted
        # NOT the parent field itself
        normalize_paths(nested)
        |> Enum.map(fn nested_path -> [field | nested_path] end)

      _ ->
        []
    end)
  end

  defp normalize_paths(_), do: []

  # Check if a path is allowed by an {:allow, paths} restriction
  # A path is allowed ONLY if:
  # 1. It exactly matches an allowed path, OR
  # 2. It's a prefix of an allowed path (intermediate load needed to reach deeper allowed paths)
  #
  # Note: Unlike {:deny, paths}, we do NOT allow children of allowed paths automatically.
  # If you want to allow user.todos, you must explicitly add [user: [:todos]] to the allow list.
  defp path_allowed?(path, allowed_paths) do
    Enum.any?(allowed_paths, fn allowed_path ->
      # Exact match or path is a prefix (intermediate load)
      path == allowed_path or List.starts_with?(allowed_path, path)
    end)
  end

  # Check if a path is denied by a {:deny, paths} restriction
  # A path is denied if it matches or starts with a denied path
  defp path_denied?(path, denied_paths) do
    Enum.any?(denied_paths, fn denied_path ->
      # Path is denied if:
      # 1. It exactly matches a denied path, OR
      # 2. It starts with a denied path (loading something under a denied field)
      path == denied_path or List.starts_with?(path, denied_path)
    end)
  end
end
