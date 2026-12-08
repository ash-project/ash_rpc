# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.ParseActionTest do
  use ExUnit.Case, async: true

  @profile AshRpc.Test.Profile
  defp ctx, do: %AshRpc.Context{}

  defp parse(params), do: AshRpc.parse_action(@profile, ctx(), params)
  defp run(params), do: AshRpc.run_action(@profile, ctx(), params)

  test "an accepted request is a success with no data, and nothing runs" do
    params = %{"action" => "create_post", "input" => %{"title" => "x"}, "fields" => ["id"]}

    assert parse(params) == %{"success" => true}
    assert %{"data" => []} = run(%{"action" => "list_posts", "fields" => ["id"]})
  end

  test "input values are not validated: a missing required input is accepted" do
    assert parse(%{"action" => "create_post", "input" => %{}, "fields" => ["id"]}) ==
             %{"success" => true}
  end

  test "request errors are the ones run_action/4 returns" do
    for params <- [
          %{"action" => "list_posts", "fields" => ["id", "noSuchField"]},
          %{"action" => "list_posts", "fields" => []},
          %{"action" => "list_posts"},
          %{"action" => "create_post", "input" => %{"nope" => 1}, "fields" => ["id"]},
          %{"action" => "no_such_action", "fields" => ["id"]},
          %{"fields" => ["id"]}
        ] do
      assert %{"success" => false, "errors" => [_ | _]} = response = parse(params)
      assert response == run(params), inspect(params)
    end
  end

  test "unlike validate_action/4, a read without fields is rejected" do
    assert %{"success" => true} =
             AshRpc.validate_action(@profile, ctx(), %{"action" => "list_posts"})

    assert %{"success" => false, "errors" => [%{"type" => "missing_required_parameter"}]} =
             parse(%{"action" => "list_posts"})
  end

  test "what is inside a filter or sort value is not checked" do
    for params <- [
          %{"action" => "list_posts", "fields" => ["id"], "sort" => "excerpt"},
          %{"action" => "list_posts", "fields" => ["id"], "filter" => %{"noSuchField" => 1}}
        ] do
      assert parse(params) == %{"success" => true}
      assert %{"success" => false} = run(params)
    end
  end

  test "params that are not a map are invalid_request_format" do
    assert %{"success" => false, "errors" => [%{"type" => "invalid_request_format"}]} =
             AshRpc.parse_action(@profile, ctx(), "x")
  end

  test "takes the entrypoint option" do
    entrypoint = %AshRpc.Entrypoint{name: "adhoc", resource: AshRpc.Test.Post, action: :read}

    assert AshRpc.parse_action(@profile, ctx(), %{"fields" => ["id"]}, entrypoint: entrypoint) ==
             %{"success" => true}
  end
end
