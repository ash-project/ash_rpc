# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.PlugTest do
  use ExUnit.Case, async: true

  defp post(params), do: Plug.Test.conn(:post, "/rpc", params)

  defmodule ErrorHandlingRouter do
    @moduledoc false
    use Plug.Router
    use Plug.ErrorHandler

    plug(:match)
    plug(:dispatch)

    post("/rpc", do: AshRpc.Plug.run(conn, AshRpc.Test.Profile))
  end

  defmodule RaisingRouter do
    @moduledoc false
    use Plug.Router
    use Plug.ErrorHandler

    plug(:match)
    plug(:dispatch)

    post("/rpc", do: AshRpc.Plug.run(conn, AshRpc.Test.RaisingProfile))
  end

  test "run/2 responds 200 with the JSON envelope" do
    conn =
      AshRpc.Plug.run(
        post(%{"action" => "create_post", "input" => %{"title" => "x"}, "fields" => ["title"]}),
        AshRpc.Test.Profile
      )

    assert conn.status == 200
    assert ["application/json" <> _] = Plug.Conn.get_resp_header(conn, "content-type")
    assert %{"success" => true, "data" => %{"title" => "x"}} = Jason.decode!(conn.resp_body)
  end

  test "validate/2 responds 200 with success false on errors" do
    conn =
      AshRpc.Plug.validate(
        post(%{"action" => "create_post", "input" => %{}}),
        AshRpc.Test.Profile
      )

    assert conn.status == 200
    assert %{"success" => false, "errors" => [_ | _]} = Jason.decode!(conn.resp_body)
  end

  describe "an exception raised while handling the request" do
    import ExUnit.CaptureLog

    @raising AshRpc.Test.RaisingProfile
    @raising_message ~r/action :raises_while_handling not found/

    test "is answered with its wire error, then reraised with only its error id logged" do
      for fun <- [&AshRpc.Plug.run/2, &AshRpc.Plug.validate/2] do
        log =
          capture_log(fn ->
            assert_raise RuntimeError, @raising_message, fn ->
              fun.(post(AshRpc.Test.RaisingProfiles.raising_request()), @raising)
            end
          end)

        assert_received {_ref, {500, headers, body}}

        assert {"content-type", "application/json" <> _} =
                 List.keyfind(headers, "content-type", 0)

        assert %{"success" => false, "errors" => [%{"type" => "internal_error", "errorId" => id}]} =
                 Jason.decode!(body)

        # The id links the reraised exception to the response; the stacktrace
        # is left to the app's error reporting.
        assert log =~ ~r/Error ID: #{id}.*RuntimeError.*raises_while_handling/s
        refute log =~ ~r/raises_while_handling not found[^\n]*\n +\(/
      end
    end

    test "reaches Plug.ErrorHandler, which sends no second response" do
      assert_raise Plug.Conn.WrapperError, @raising_message, fn ->
        RaisingRouter.call(
          post(AshRpc.Test.RaisingProfiles.raising_request()),
          RaisingRouter.init([])
        )
      end

      assert_received {_ref, {500, _headers, body}}
      assert %{"success" => false} = Jason.decode!(body)
      refute_received {_ref, {_status, _headers, _body}}
    end

    @tag :capture_log
    test "is a 500 when an action raised it" do
      assert_raise Ash.Error.Unknown, ~r/catalog index corrupted at shard 7/, fn ->
        AshRpc.Plug.run(post(%{"action" => "catalog_raise_unexpected"}), AshRpc.Test.Profile)
      end

      assert_received {_ref, {500, _headers, body}}

      assert %{"success" => false, "errors" => [%{"type" => "internal_error"}]} =
               Jason.decode!(body)
    end

    @tag :capture_log
    test "is a 500 when building the action raised it" do
      for fun <- [&AshRpc.Plug.run/2, &AshRpc.Plug.validate/2] do
        assert_raise RuntimeError, "catalog rules unreadable at shelf 3", fn ->
          fun.(post(%{"action" => "catalog_raise_while_building"}), AshRpc.Test.Profile)
        end

        assert_received {_ref, {500, _headers, body}}

        assert %{"success" => false, "errors" => [%{"type" => "internal_error"}]} =
                 Jason.decode!(body)
      end
    end

    @tag :capture_log
    test "is answered with the status it declares" do
      assert_raise AshRpc.Test.ConflictError, "conflict", fn ->
        AshRpc.Plug.run(
          post(%{"action" => "create_post", "input" => %{}, "fields" => ["id"]}),
          AshRpc.Test.ConflictingProfile
        )
      end

      assert_received {_ref, {409, _headers, body}}

      assert %{"success" => false, "errors" => [%{"type" => "internal_error"}]} =
               Jason.decode!(body)
    end

    test "propagates before any response under rescue_exceptions? false" do
      for fun <- [&AshRpc.Plug.run/2, &AshRpc.Plug.validate/2] do
        log =
          capture_log(fn ->
            assert_raise RuntimeError, @raising_message, fn ->
              fun.(
                post(AshRpc.Test.RaisingProfiles.raising_request()),
                AshRpc.Test.NonRescuingProfile
              )
            end
          end)

        refute log =~ "raises_while_handling"
        refute_received {_ref, {_status, _headers, _body}}
      end
    end
  end

  @tag :capture_log
  test "an unexpected error the action returns, not raises, is a 200" do
    conn = AshRpc.Plug.run(post(%{"action" => "catalog_return_error"}), AshRpc.Test.Profile)

    assert conn.status == 200

    assert %{"success" => false, "errors" => [%{"type" => "internal_error"}]} =
             Jason.decode!(conn.resp_body)
  end

  test "untyped data Jason can't encode raises, and Plug answers 500" do
    error =
      assert_raise Protocol.UndefinedError, fn ->
        AshRpc.Plug.run(post(%{"action" => "catalog_untyped_records_map"}), AshRpc.Test.Profile)
      end

    assert Exception.message(error) =~ "Jason.Encoder"
    assert Plug.Exception.status(error) == 500

    assert_raise Plug.Conn.WrapperError, fn ->
      ErrorHandlingRouter.call(
        post(%{"action" => "catalog_untyped_records_map"}),
        ErrorHandlingRouter.init([])
      )
    end

    assert_received {_ref, {500, _headers, "Something went wrong"}}
  end
end
