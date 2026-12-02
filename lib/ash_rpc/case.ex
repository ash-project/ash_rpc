# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Case do
  @moduledoc """
  The standard casing conversions between snake_case, camelCase and
  PascalCase. `AshRpc.FieldFormatter`'s built-in `:camel_case`,
  `:pascal_case` and `:snake_case` formatters use them, and extensions that
  need the same casing (for example for generated identifiers) can call them
  directly.

  `AshRpc.FieldFormatter.format_field_name/2` returns a name that is already
  in the target casing unchanged. These functions don't check: each converts
  from the casing its name gives as the source.
  """

  @doc """
  Converts a snake_case name to PascalCase.

      iex> AshRpc.Case.snake_to_pascal_case(:user_name)
      "UserName"

      iex> AshRpc.Case.snake_to_pascal_case("user_name")
      "UserName"
  """
  @spec snake_to_pascal_case(atom() | String.t()) :: String.t()
  def snake_to_pascal_case(snake) when is_atom(snake) do
    snake
    |> Atom.to_string()
    |> snake_to_pascal_case()
  end

  def snake_to_pascal_case(snake) when is_binary(snake) do
    Macro.camelize(snake)
  end

  @doc """
  Converts a snake_case name to camelCase.

      iex> AshRpc.Case.snake_to_camel_case(:user_name)
      "userName"

      iex> AshRpc.Case.snake_to_camel_case("user_name")
      "userName"
  """
  @spec snake_to_camel_case(atom() | String.t()) :: String.t()
  def snake_to_camel_case(snake) when is_atom(snake) do
    snake
    |> Atom.to_string()
    |> snake_to_camel_case()
  end

  def snake_to_camel_case(snake) when is_binary(snake) do
    case Macro.camelize(snake) do
      <<first::utf8, rest::binary>> -> String.downcase(<<first::utf8>>) <> rest
      "" -> ""
    end
  end

  @doc """
  Converts a camelCase name to snake_case.

      iex> AshRpc.Case.camel_to_snake_case(:userName)
      "user_name"

      iex> AshRpc.Case.camel_to_snake_case("userName")
      "user_name"
  """
  @spec camel_to_snake_case(atom() | String.t()) :: String.t()
  def camel_to_snake_case(camel) when is_binary(camel) do
    Macro.underscore(camel)
  end

  def camel_to_snake_case(camel) when is_atom(camel) do
    camel
    |> Atom.to_string()
    |> camel_to_snake_case()
  end

  @doc """
  Converts a PascalCase name to snake_case.

      iex> AshRpc.Case.pascal_to_snake_case(:UserName)
      "user_name"

      iex> AshRpc.Case.pascal_to_snake_case("UserName")
      "user_name"
  """
  @spec pascal_to_snake_case(atom() | String.t()) :: String.t()
  def pascal_to_snake_case(pascal) when is_atom(pascal) do
    pascal
    |> Atom.to_string()
    |> pascal_to_snake_case()
  end

  def pascal_to_snake_case(pascal) when is_binary(pascal) do
    Macro.underscore(pascal)
  end
end
