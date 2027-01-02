# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.NestedQueryScopeTest do
  @moduledoc """
  A relationship selected with query options (`{"fields": …, "limit": …}`) is
  read with the request's actor, tenant, shared context and domain, and is
  authorized, exactly as one selected with a plain field list.
  """
  use ExUnit.Case, async: true

  # Reports what a read of a related resource runs with.
  defmodule ReportScope do
    use Ash.Resource.Preparation

    @impl true
    def prepare(query, _opts, context) do
      send(
        self(),
        {:prepared, context.actor, context.tenant, query.context[:shared],
         query.context[:accessing_from], context.authorize?, query.domain}
      )

      query
    end
  end

  # Allows everything and reports who asked: no SAT solver is needed, and an
  # unauthorized read is visible as a missing message.
  defmodule ReportAuthorizer do
    @behaviour Ash.Authorizer

    @impl true
    def initial_state(actor, _resource, _action, _domain), do: %{actor: actor}
    @impl true
    def strict_check_context(_state), do: []
    @impl true
    def strict_check(state, _context) do
      send(self(), {:authorized, state.actor})
      {:authorized, state}
    end

    @impl true
    def check_context(_state), do: []
    @impl true
    def check(_state, _context), do: :authorized
    @impl true
    def exception(_reason, _state), do: Ash.Error.Forbidden.exception([])
  end

  defmodule AllOwned do
    use Ash.Resource.ManualRelationship

    @impl true
    def load(records, _opts, %{query: query}) do
      owned = query |> Ash.Query.unset([:page]) |> Ash.read!()
      {:ok, Map.new(records, &{&1.id, owned})}
    end
  end

  defmodule Domain do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      allow_unregistered? true
    end
  end

  defmodule WhenRequestedDomain do
    use Ash.Domain, validate_config_inclusion?: false

    authorization do
      authorize :when_requested
    end

    resources do
      allow_unregistered? true
    end
  end

  defmodule Shelf do
    use Ash.Resource, domain: Domain, data_layer: Ash.DataLayer.Ets

    ets do
      private? true
    end

    attributes do
      uuid_primary_key :id, public?: true
      attribute :name, :string, public?: true
    end

    relationships do
      has_many :reports, AshRpc.NestedQueryScopeTest.Report, public?: true
      has_many :when_requested, AshRpc.NestedQueryScopeTest.WhenRequested, public?: true
      has_many :owned, AshRpc.NestedQueryScopeTest.Owned, public?: true

      has_many :owned_by_bo, AshRpc.NestedQueryScopeTest.Owned do
        public? true
        read_action :owned_by
        read_action_arguments %{owner: "bo"}
      end

      has_many :owned_latest, AshRpc.NestedQueryScopeTest.Owned do
        public? true
        read_action :latest
      end

      has_many :owned_second, AshRpc.NestedQueryScopeTest.Owned do
        public? true
        read_action :second
      end

      has_many :through_reports, AshRpc.NestedQueryScopeTest.Owned do
        public? true
        through [:reports, :shelf, :owned_by_bo]
      end

      has_many :unrelated_owned, AshRpc.NestedQueryScopeTest.Owned do
        public? true
        no_attributes? true
        read_action :latest
      end

      has_many :manual_owned, AshRpc.NestedQueryScopeTest.Owned do
        public? true
        manual AllOwned
        read_action :latest
      end

      has_many :homeless, AshRpc.NestedQueryScopeTest.Homeless, public?: true

      has_many :homeless_elsewhere, AshRpc.NestedQueryScopeTest.Homeless do
        public? true
        domain WhenRequestedDomain
      end

      has_one :one_homeless_elsewhere, AshRpc.NestedQueryScopeTest.Homeless do
        public? true
        domain WhenRequestedDomain
      end
    end

    actions do
      defaults [:read, create: [:name]]
    end
  end

  defmodule Report do
    use Ash.Resource,
      domain: Domain,
      data_layer: Ash.DataLayer.Ets,
      authorizers: [ReportAuthorizer],
      primary_read_warning?: false

    ets do
      private? true
    end

    attributes do
      uuid_primary_key :id, public?: true
    end

    relationships do
      belongs_to :shelf, Shelf, public?: true, attribute_public?: true
    end

    actions do
      defaults create: [:shelf_id]

      read :read do
        primary? true
        prepare ReportScope
      end
    end
  end

  defmodule WhenRequested do
    use Ash.Resource,
      domain: WhenRequestedDomain,
      data_layer: Ash.DataLayer.Ets,
      authorizers: [ReportAuthorizer],
      primary_read_warning?: false

    ets do
      private? true
    end

    attributes do
      uuid_primary_key :id, public?: true
    end

    relationships do
      belongs_to :shelf, Shelf, public?: true, attribute_public?: true
    end

    actions do
      defaults create: [:shelf_id]

      read :read do
        primary? true
        prepare ReportScope
      end
    end
  end

  defmodule Owned do
    use Ash.Resource,
      domain: Domain,
      data_layer: Ash.DataLayer.Ets,
      primary_read_warning?: false

    ets do
      private? true
    end

    attributes do
      uuid_primary_key :id, public?: true
      attribute :owner, :string, public?: true
    end

    relationships do
      belongs_to :shelf, Shelf, public?: true, attribute_public?: true
    end

    actions do
      defaults create: [:owner, :shelf_id]

      read :read do
        primary? true
        filter expr(owner == ^actor(:id))
      end

      read :latest do
        pagination offset?: true, required?: false
        prepare build(sort: [owner: :desc], limit: 2)
      end

      read :second do
        prepare build(sort: [owner: :asc], offset: 1)
      end

      read :owned_by do
        argument :owner, :string, allow_nil?: false
        pagination offset?: true, required?: false
        filter expr(owner == ^arg(:owner))
      end
    end
  end

  # Names no domain: reads only know it from the request.
  defmodule Homeless do
    use Ash.Resource, domain: nil, data_layer: Ash.DataLayer.Ets, primary_read_warning?: false

    ets do
      private? true
    end

    attributes do
      uuid_primary_key :id, public?: true
    end

    relationships do
      belongs_to :shelf, Shelf, public?: true, attribute_public?: true, domain: Domain
      belongs_to :parent, __MODULE__, public?: true, attribute_public?: true
      has_many :children, __MODULE__, public?: true, destination_attribute: :parent_id
    end

    actions do
      defaults create: [:shelf_id, :parent_id]

      read :read do
        primary? true
        prepare ReportScope
      end
    end
  end

  defmodule Source do
    @behaviour AshRpc.MappingSource

    @impl true
    def output_formatter, do: :camel_case
    @impl true
    def exposed_resource?(_resource), do: true
    @impl true
    def field_names(_resource), do: %{}
    @impl true
    def argument_names(_resource, _action), do: %{}
    @impl true
    def type_field_names(_type), do: nil

    @impl true
    def entrypoint(e),
      do: %AshRpc.Entrypoint{
        name: "#{e.action.name}_shelf",
        domain: Domain,
        resource: e.resource,
        action: e.action.name
      }
  end

  @actor %{id: "ada"}
  @context %AshRpc.Context{
    actor: @actor,
    tenant: "org_1",
    context: %{shared: %{locale: "nb"}, private_to_the_action: true}
  }

  setup_all do
    manifest =
      [{Shelf, :read}, {Shelf, :create}]
      |> AshRpc.Test.ManifestBuilder.generate!()
      |> AshRpc.Manifest.Decorator.decorate(Source)

    %{manifest: manifest}
  end

  setup do
    %{shelf: Ash.create!(Shelf, %{name: "A"})}
  end

  defp create!(resource, input),
    do: resource |> Ash.Changeset.for_create(:create, input, domain: Domain) |> Ash.create!()

  defp run(manifest, action, field, params \\ %{}) do
    params = Map.merge(%{"action" => action, "fields" => ["name", field]}, params)
    AshRpc.run_action(AshRpc.Test.Profile, @context, params, manifest: manifest)
  end

  defp messages do
    receive do
      message -> [message | messages()]
    after
      0 -> []
    end
  end

  test "its preparations and authorizer get the request's scope", %{manifest: manifest} do
    for {action, params} <- [
          {"read_shelf", %{}},
          {"create_shelf", %{"input" => %{"name" => "B"}}}
        ] do
      assert %{"success" => true} = run(manifest, action, %{"reports" => ["id"]}, params)
      plain = messages()

      assert [
               {:prepared, @actor, "org_1", %{locale: "nb"}, %{source: Shelf, name: :reports},
                true, Domain},
               {:authorized, @actor}
             ] = plain

      assert %{"success" => true} =
               run(manifest, action, %{"reports" => %{"fields" => ["id"], "limit" => 5}}, params)

      assert messages() == plain
    end
  end

  test "it is authorized in a domain that authorizes :when_requested", %{manifest: manifest} do
    for selection <- [["id"], %{"fields" => ["id"], "limit" => 5}] do
      assert %{"success" => true} = run(manifest, "read_shelf", %{"whenRequested" => selection})

      assert [{:prepared, @actor, _, _, _, true, WhenRequestedDomain}, {:authorized, @actor}] =
               messages()
    end
  end

  test "a read action filtered by the actor returns the actor's records",
       %{manifest: manifest, shelf: shelf} do
    for owner <- ["ada", "bo"], do: create!(Owned, %{owner: owner, shelf_id: shelf.id})

    for selection <- [["owner"], %{"fields" => ["owner"], "limit" => 5}] do
      assert %{"success" => true, "data" => [%{"owned" => [%{"owner" => "ada"}]}]} =
               run(manifest, "read_shelf", %{"owned" => selection})
    end
  end

  test "the relationship's read action gets its arguments, also at the end of a through path",
       %{manifest: manifest, shelf: shelf} do
    create!(Report, %{shelf_id: shelf.id})
    for owner <- ["ada", "bo"], do: create!(Owned, %{owner: owner, shelf_id: shelf.id})

    for field <- ["ownedByBo", "throughReports"],
        selection <- [["owner"], %{"fields" => ["owner"], "limit" => 5}] do
      assert %{"success" => true, "data" => [%{^field => [%{"owner" => "bo"}]}]} =
               run(manifest, "read_shelf", %{field => selection})
    end
  end

  # Ash prepares the query after the client's options are on it.
  test "the client's sort goes before the read action's own, whose limit wins",
       %{manifest: manifest, shelf: shelf} do
    for owner <- ["ada", "bo", "cy"], do: create!(Owned, %{owner: owner, shelf_id: shelf.id})

    for {selection, owners} <- [
          {["owner"], ["cy", "bo"]},
          {%{"fields" => ["owner"], "sort" => "owner"}, ["ada", "bo"]},
          {%{"fields" => ["owner"], "limit" => 1}, ["cy", "bo"]},
          {%{"fields" => ["owner"], "limit" => 3}, ["cy", "bo"]}
        ] do
      assert %{"success" => true, "data" => [%{"ownedLatest" => owned}]} =
               run(manifest, "read_shelf", %{"ownedLatest" => selection})

      assert Enum.map(owned, & &1["owner"]) == owners
    end
  end

  test "a read action's own offset replaces the client's",
       %{manifest: manifest, shelf: shelf} do
    for owner <- ["ada", "bo", "cy", "di"],
        do: create!(Owned, %{owner: owner, shelf_id: shelf.id})

    for opts <- [%{}, %{"offset" => 3}] do
      selection = Map.merge(%{"fields" => ["owner"], "limit" => 5}, opts)

      assert %{"success" => true, "data" => [%{"ownedSecond" => owned}]} =
               run(manifest, "read_shelf", %{"ownedSecond" => selection})

      assert Enum.map(owned, & &1["owner"]) == ["bo", "cy", "di"]
    end
  end

  # Ash returns these as a plain list of every record, whatever the page.
  test "page is refused on a relationship Ash doesn't page, whatever its read action allows",
       %{manifest: manifest, shelf: shelf} do
    create!(Report, %{shelf_id: shelf.id})
    for _ <- 1..2, do: create!(Owned, %{owner: "bo", shelf_id: shelf.id})
    selection = %{"fields" => ["owner"], "page" => %{"limit" => 1}}

    assert %{"success" => true, "data" => [%{"ownedByBo" => %{"results" => [_]}}]} =
             run(manifest, "read_shelf", %{"ownedByBo" => selection})

    for field <- ["throughReports", "unrelatedOwned", "manualOwned"] do
      assert %{"success" => true, "data" => [%{^field => [_, _]}]} =
               run(manifest, "read_shelf", %{field => ["owner"]})

      assert %{"success" => false, "errors" => [%{"type" => "pagination_not_supported"}]} =
               run(manifest, "read_shelf", %{field => selection})
    end
  end

  test "a through relationship is decorated with the read action its path ends in",
       %{manifest: manifest} do
    shelf = Enum.find(manifest.resources, &(&1.module == Shelf))

    assert AshRpc.Manifest.Custom.relationship_read_action(shelf.relationships.through_reports) ==
             :owned_by
  end

  test "checking a request doesn't run the related read action's preparations",
       %{manifest: manifest} do
    params = %{
      "action" => "read_shelf",
      "fields" => [%{"reports" => %{"fields" => ["id"], "limit" => 5}}]
    }

    for fun <- [&AshRpc.parse_action/4, &AshRpc.validate_action/4] do
      assert %{"success" => true} =
               fun.(AshRpc.Test.Profile, @context, params, manifest: manifest)

      assert messages() == []
    end
  end

  test "a related resource without a domain is read in the one its relationship names",
       %{manifest: manifest} do
    for {field, domain} <- [{"homeless", Domain}, {"homelessElsewhere", WhenRequestedDomain}],
        selection <- [["id"], %{"fields" => ["id"], "limit" => 5}] do
      assert %{"success" => true} = run(manifest, "read_shelf", %{field => selection})
      assert [{:prepared, @actor, _, _, _, true, ^domain}] = messages()
    end
  end

  test "below a relationship, a resource without a domain is read in that relationship's",
       %{manifest: manifest, shelf: shelf} do
    parent = create!(Homeless, %{shelf_id: shelf.id})
    create!(Homeless, %{parent_id: parent.id})

    plain = & &1
    with_opts = &%{"fields" => &1, "limit" => 5}

    for {field, outer} <- [
          {"homelessElsewhere", plain},
          {"homelessElsewhere", with_opts},
          {"oneHomelessElsewhere", plain}
        ],
        inner <- [plain, with_opts] do
      selection = outer.(["id", %{"children" => inner.(["id"])}])
      assert %{"success" => true} = run(manifest, "read_shelf", %{field => selection})

      assert [WhenRequestedDomain, WhenRequestedDomain] =
               for({:prepared, _, _, _, _, _, domain} <- messages(), do: domain)
    end
  end

  test "a related resource without a domain of its own is read, at any depth",
       %{manifest: manifest, shelf: shelf} do
    parent = create!(Homeless, %{shelf_id: shelf.id})
    child = create!(Homeless, %{parent_id: parent.id})

    for wrap <- [& &1, &%{"fields" => &1, "limit" => 5}] do
      selection = wrap.(["id", %{"children" => wrap.(["id"])}])

      assert %{"success" => true, "data" => [%{"homeless" => [homeless]}]} =
               run(manifest, "read_shelf", %{"homeless" => selection})

      assert homeless == %{"id" => parent.id, "children" => [%{"id" => child.id}]}
    end
  end
end
