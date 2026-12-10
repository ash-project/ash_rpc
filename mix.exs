# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.MixProject do
  use Mix.Project

  @version "0.2.0"
  @source_url "https://github.com/ash-project/ash_rpc"

  @description """
  Client-agnostic RPC runtime for Ash: runs wire requests as Ash actions and returns \
  client-formatted responses, for extensions that expose Ash to typed clients.
  """

  def project do
    [
      app: :ash_rpc,
      version: @version,
      elixir: "~> 1.18",
      description: @description,
      source_url: @source_url,
      homepage_url: @source_url,
      package: package(),
      docs: docs(),
      start_permanent: Mix.env() == :prod,
      consolidate_protocols: Mix.env() != :test,
      elixirc_paths: elixirc_paths(Mix.env()),
      usage_rules: usage_rules(),
      aliases: aliases(),
      deps: deps()
    ]
  end

  # Read by `mix usage_rules.sync`: link the usage rules relevant to developing
  # this library into AGENTS.md as `@deps/...` references. No spark or igniter
  # rules: ash_rpc defines no Spark DSLs or Igniter tasks, and usage_rules only
  # links direct dependencies.
  defp usage_rules do
    [
      file: "AGENTS.md",
      usage_rules: [
        {:ash, link: :at, except: [:migrations, :generating_code]},
        {:ex_check, link: :at},
        {:usage_rules, link: :at, except: [:otp]}
      ]
    ]
  end

  def application, do: [extra_applications: [:logger]]

  defp package do
    [
      maintainers: [
        "Torkild Kjevik <torkild.kjevik@boitano.no>"
      ],
      licenses: ["MIT"],
      files:
        ~w(lib .formatter.exs mix.exs README.md CHANGELOG.md usage-rules.md documentation LICENSES),
      links: %{
        "GitHub" => @source_url,
        "Changelog" => "#{@source_url}/blob/main/CHANGELOG.md",
        "Discord" => "https://discord.gg/HTHRaaVPUc",
        "Website" => "https://ash-hq.org",
        "Forum" => "https://elixirforum.com/c/elixir-framework-forums/ash-framework-forum"
      }
    ]
  end

  defp docs do
    [
      main: "readme",
      source_ref: "v#{@version}",
      source_url: @source_url,
      # Add "CHANGELOG.md" here once the first release has created it.
      extras: [
        "README.md",
        "documentation/building-an-extension.md",
        "documentation/wire-protocol.md"
      ],
      groups_for_extras: [
        Guides: ["documentation/building-an-extension.md"],
        Reference: ["documentation/wire-protocol.md"]
      ],
      nest_modules_by_prefix: [AshRpc.Manifest],
      groups_for_modules: [
        "Running requests": [
          AshRpc,
          AshRpc.Plug,
          AshRpc.Channel,
          AshRpc.Context
        ],
        "Extension behaviours": [
          AshRpc.Profile,
          AshRpc.MappingSource,
          AshRpc.Entrypoint
        ],
        "Manifest decoration": [
          AshRpc.Manifest,
          AshRpc.Manifest.Decorator,
          AshRpc.Manifest.Custom,
          AshRpc.Manifest.NameCollisionError,
          AshRpc.Manifest.UntypedStructError
        ],
        Errors: [
          AshRpc.Error,
          AshRpc.ErrorHandler,
          AshRpc.DefaultErrorHandler,
          AshRpc.ErrorFormatter,
          AshRpc.ErrorBuilder
        ],
        "Extension toolkit": [
          AshRpc.Runtime,
          AshRpc.Introspection,
          AshRpc.ClientNames,
          AshRpc.FieldFormatter,
          AshRpc.ValueFormatter,
          AshRpc.RequestedFieldsProcessor,
          AshRpc.FilterInput,
          AshRpc.ResultProcessor,
          AshRpc.Case
        ]
      ],
      before_closing_head_tag: fn type ->
        if type == :html do
          """
          <script>
            if (location.hostname === "hexdocs.pm") {
              var script = document.createElement("script");
              script.src = "https://plausible.io/js/script.js";
              script.setAttribute("defer", "defer")
              script.setAttribute("data-domain", "ashhexdocs")
              document.head.appendChild(script);
            }
          </script>
          """
        end
      end
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:ash, "~> 3.40 and >= 3.40.1"},
      {:jason, "~> 1.0"},
      {:plug, "~> 1.14", optional: true},
      {:phoenix, "~> 1.7", optional: true},
      {:ash_authentication, "~> 4.0", optional: true},
      # ash_authentication 4.x pins assent below 0.3, which has a security advisory
      # fixed in 0.3.2. The override is dev/test only (consumers resolve their own);
      # drop it once ash_authentication 5.0 allows assent 0.3.
      {:assent, "~> 0.3.2", only: [:dev, :test], override: true},
      {:credo, ">= 0.0.0", only: [:dev, :test], runtime: false},
      {:dialyxir, ">= 0.0.0", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.37", only: [:dev, :test], runtime: false},
      {:sobelow, ">= 0.0.0", only: [:dev, :test], runtime: false},
      {:mix_audit, ">= 0.0.0", only: [:dev, :test], runtime: false},
      {:usage_rules, "~> 1.2", only: [:dev], runtime: false},
      {:git_ops, "~> 2.0", only: [:dev], runtime: false},
      {:ex_check, "~> 0.12", only: [:dev, :test]}
    ]
  end

  defp aliases do
    [
      sobelow: "sobelow --skip",
      credo: "credo --strict",
      sync_usage_rules: ["usage_rules.sync"]
    ]
  end
end
