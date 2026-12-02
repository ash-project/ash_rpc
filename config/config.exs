# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

import Config

if config_env() == :test do
  config :logger, level: :warning

  config :ash,
    validate_domain_resource_inclusion?: false,
    validate_domain_config_inclusion?: false,
    disable_async?: true,
    default_string_length_count: :codepoints

  config :ash_rpc, ash_domains: [AshRpc.Test.Domain]

  config :ash_rpc, AshRpc.Test.Endpoint,
    pubsub_server: AshRpc.Test.PubSub,
    secret_key_base: String.duplicate("a", 64),
    server: false
end

if config_env() == :dev do
  config :git_ops,
    mix_project: Mix.Project.get!(),
    types: [tidbit: [hidden?: true], important: [header: "Important Changes"]],
    repository_url: "https://github.com/ash-project/ash_rpc",
    github_handle_lookup?: true,
    version_tag_prefix: "v",
    manage_mix_version?: true,
    manage_readme_version: true
end
