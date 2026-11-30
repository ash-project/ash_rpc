# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.Test.Account do
  @moduledoc false
  use Ash.Resource, domain: AshRpc.Test.Domain, data_layer: Ash.DataLayer.Ets

  ets do
    private? true
  end

  attributes do
    uuid_primary_key :id, public?: true
    attribute :handle, :string, public?: true
    attribute :email, :string, public?: true
    attribute :embedding, :vector, constraints: [dimensions: 3], public?: true
    # Not public: must never reach the wire, even from a bare struct result.
    attribute :secret, :string
    attribute :internal_notes, :string
  end

  actions do
    defaults [:read, create: [:handle, :email, :embedding, :secret, :internal_notes]]

    # Fail the way AshAuthentication's strategies do, for the error impls.
    action :sign_in, :boolean do
      argument :one_time_code, :string, allow_nil?: false

      run fn _input, _context ->
        {:error,
         AshAuthentication.Errors.AuthenticationFailed.exception(
           field: :one_time_code,
           strategy: :password,
           caused_by: %{message: "no account with handle alice"}
         )}
      end
    end

    action :confirm, :boolean do
      argument :confirmation_token, :string, allow_nil?: false

      run fn _input, _context ->
        {:error,
         AshAuthentication.Errors.InvalidToken.exception(
           type: :confirmation,
           field: :confirmation_token,
           reason: "expired"
         )}
      end
    end
  end
end
