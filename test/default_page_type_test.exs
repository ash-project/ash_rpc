# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.DefaultPageTypeTest do
  @moduledoc """
  A bare `{ limit }` on a read that allows both offset and keyset pagination
  follows `config :ash, :default_page_type`, top level and nested. ash_rpc
  passes the page keys on as sent, so Ash picks the type. The config is
  global, hence `async: false`; the default (`:offset`) is covered in
  `test/nested_query_opts_test.exs`.
  """
  use ExUnit.Case, async: false

  alias AshRpc.Test.{Comment, Post}

  @profile AshRpc.Test.Profile

  setup do
    previous = Application.fetch_env(:ash, :default_page_type)
    Application.put_env(:ash, :default_page_type, :keyset)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:ash, :default_page_type, value)
        :error -> Application.delete_env(:ash, :default_page_type)
      end
    end)

    post = Ash.create!(Post, %{title: "Paged"})

    for body <- ["a", "b", "c"],
        do: Ash.create!(Comment, %{body: body, rating: 1, post_id: post.id})

    :ok
  end

  defp run(params), do: AshRpc.run_action(@profile, %AshRpc.Context{}, params)

  test "a bare limit at the top level gives a keyset page" do
    assert %{"success" => true, "data" => page} =
             run(%{
               "action" => "list_comments",
               "fields" => ["body"],
               "sort" => "body",
               "page" => %{"limit" => 2}
             })

    assert page["type"] == :keyset
    assert page["hasMore"] == true
    assert [%{"body" => "a"}, %{"body" => "b"}] = page["results"]
    assert is_binary(page["nextPage"])
  end

  test "a bare limit on a nested relationship gives a keyset page" do
    assert %{"success" => true, "data" => [post]} =
             run(%{
               "action" => "list_posts",
               "fields" => [
                 %{
                   "comments" => %{
                     "page" => %{"limit" => 2},
                     "sort" => "body",
                     "fields" => ["body"]
                   }
                 }
               ]
             })

    page = post["comments"]
    assert page["type"] == :keyset
    assert page["hasMore"] == true
    assert [%{"body" => "a"}, %{"body" => "b"}] = page["results"]
    assert is_binary(page["nextPage"])
  end
end
