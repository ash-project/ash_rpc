# SPDX-FileCopyrightText: 2025 ash_rpc contributors <https://github.com/ash-project/ash_rpc/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshRpc.ErrorBuilderGoldenTest do
  @moduledoc false
  # Wire output of every AshRpc.ErrorBuilder clause, captured before the error
  # modules were refactored. Any diff here is a wire change for clients.
  use ExUnit.Case, async: true

  alias AshRpc.Test.ErrorCases

  @golden %{
    "invalid_metadata_fields_type" => %{
      "errors" => [
        %{
          "details" => %{"expected" => "Array of metadata field names"},
          "fields" => [],
          "message" => "metadataFields parameter must be an array",
          "path" => ["metadataFields"],
          "shortMessage" => "Invalid metadataFields type",
          "type" => "invalid_metadata_fields_type",
          "vars" => %{"received" => "\"totalScore\""}
        }
      ],
      "success" => false
    },
    "invalid_get_by_format" => %{
      "errors" => [
        %{
          "details" => %{"expected" => "Map of getBy field names to values"},
          "fields" => [],
          "message" => "getBy parameter must be a map",
          "path" => ["getBy"],
          "shortMessage" => "Invalid getBy value",
          "type" => "invalid_get_by",
          "vars" => %{"received" => "\"alpha\""}
        }
      ],
      "success" => false
    },
    "invalid_query_opt_value" => %{
      "errors" => [
        %{
          "details" => %{"expected" => "A non-negative integer"},
          "fields" => ["author.posts"],
          "message" => "%{key} for relationship %{field} must be a non-negative integer",
          "path" => ["author", "posts", "limit"],
          "shortMessage" => "Invalid query options",
          "type" => "invalid_query_opts",
          "vars" => %{"field" => "author.posts", "key" => "limit"}
        }
      ],
      "success" => false
    },
    "invalid_action_type" => %{
      "errors" => [
        %{
          "details" => %{"expected" => "The name of an RPC action"},
          "fields" => [],
          "message" => "action parameter must be a string",
          "path" => ["action"],
          "shortMessage" => "Invalid action type",
          "type" => "invalid_action_type",
          "vars" => %{"received" => "123"}
        }
      ],
      "success" => false
    },
    "invalid_tenant_type" => %{
      "errors" => [
        %{
          "details" => %{"expected" => "A string or an integer"},
          "fields" => [],
          "message" => "tenant parameter must be a string or an integer",
          "path" => ["tenant"],
          "shortMessage" => "Invalid tenant type",
          "type" => "invalid_tenant_type",
          "vars" => %{"received" => "%{\"id\" => 1}"}
        }
      ],
      "success" => false
    },
    "unknown_query_opts" => %{
      "errors" => [
        %{
          "details" => %{"expected" => "fields, page, filter, sort, limit, offset"},
          "fields" => ["author.posts"],
          "message" => "Unknown query option keys for relationship %{field}: %{keys}",
          "path" => ["author", "posts"],
          "shortMessage" => "Invalid query options",
          "type" => "invalid_query_opts",
          "vars" => %{"field" => "author.posts", "keys" => "bogus, Sort"}
        }
      ],
      "success" => false
    },
    "invalid_filter_statement" => %{
      "errors" => [
        %{
          "details" => %{
            "expected" =>
              "A map of field names, relationships and and/or/not to conditions, or a list of such maps"
          },
          "fields" => [],
          "message" => "Invalid filter statement",
          "path" => [],
          "shortMessage" => "Invalid filter",
          "type" => "invalid_filter",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "invalid_calculation_input" => %{
      "errors" => [
        %{
          "details" => %{"expected" => "Map of argument names to values"},
          "fields" => [],
          "message" => "Calculation input must be a map",
          "path" => [],
          "shortMessage" => "Invalid calculation arguments",
          "type" => "invalid_calculation_args",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "invalid_get_by_non_scalar" => %{
      "errors" => [
        %{
          "details" => %{
            "suggestion" => "Provide a scalar value for each getBy field"
          },
          "fields" => ["slug"],
          "message" =>
            "getBy values must be scalar equality operands. Non-scalar value provided for: %{fields}",
          "path" => ["getBy"],
          "shortMessage" => "Invalid getBy value",
          "type" => "invalid_get_by",
          "vars" => %{"fields" => "slug"}
        }
      ],
      "success" => false
    },
    "invalid_identity_non_scalar" => %{
      "errors" => [
        %{
          "details" => %{
            "suggestion" => "Provide a scalar value for each identity field"
          },
          "fields" => ["slug", "isActive"],
          "message" =>
            "Identity values must be scalar equality operands. Non-scalar value provided for: %{fields}",
          "path" => ["identity"],
          "shortMessage" => "Invalid identity",
          "type" => "invalid_identity",
          "vars" => %{"fields" => "slug, isActive"}
        }
      ],
      "success" => false
    },
    "load_not_allowed_internal_path" => %{
      "errors" => [
        %{
          "details" => %{
            "disallowedPaths" => ["author.postCount"],
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" =>
              "Remove these fields from your request or check the entrypoint's load_restrictions"
          },
          "fields" => ["author.postCount"],
          "message" => "Loading the following fields is not allowed: %{fields}",
          "path" => [],
          "shortMessage" => "Load not allowed",
          "type" => "load_not_allowed",
          "vars" => %{"fields" => "author.postCount"}
        }
      ],
      "success" => false
    },
    "invalid_calculation_arg_value" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes."
          },
          "fields" => ["bogusKey"],
          "message" => "Unknown input %{field}",
          "path" => ["author", "fullName", "args", "probe", "inner", 0],
          "shortMessage" => "Unknown input",
          "type" => "unknown_input",
          "vars" => %{"field" => "bogusKey"}
        }
      ],
      "success" => false
    },
    "invalid_calculation_arg_value_union" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Provide union input in the format: {\"member_name\": value}"
          },
          "fields" => [],
          "message" => "Union input must be a map with exactly one member key",
          "path" => ["fullName", "args", "probe", "inner"],
          "shortMessage" => "Invalid union input",
          "type" => "invalid_union_input",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "sort_not_supported_top_level" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "reason" => "unsupported",
            "suggestion" =>
              "Remove the sort parameter. It is unavailable because the action is not a list read (get?/non-read) or sorting is disabled via enable_sort?: false"
          },
          "fields" => [],
          "message" => "This action does not support the sort parameter",
          "path" => [],
          "shortMessage" => "Sort not supported",
          "type" => "sort_not_supported",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "empty_fields_array" => %{
      "errors" => [
        %{
          "details" => %{"suggestion" => "Provide at least one field name in the fields array"},
          "fields" => [],
          "message" => "Fields array cannot be empty",
          "path" => [],
          "shortMessage" => "Empty fields array",
          "type" => "empty_fields_array",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "reactor_run_step_error" => %{
      "errors" => [
        %{
          "fields" => [],
          "message" => "record not found",
          "path" => [],
          "shortMessage" => "Not found",
          "type" => "not_found",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "invalid_union_input_multiple_member_keys" => %{
      "errors" => [
        %{
          "details" => %{
            "suggestion" =>
              "Provide exactly one member key, not multiple. Choose one of: %{expectedMembers}"
          },
          "fields" => [],
          "message" => "Union input map contains multiple member keys: %{foundKeys}",
          "path" => [],
          "shortMessage" => "Invalid union input",
          "type" => "invalid_union_input",
          "vars" => %{"expectedMembers" => "text, number", "foundKeys" => "text, number"}
        }
      ],
      "success" => false
    },
    "unknown_field_kind" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Check that the field name is valid for the type's field constraints"
          },
          "fields" => ["postStats.nope"],
          "message" => "Unknown field %{field} for %{kind} type",
          "path" => ["postStats"],
          "shortMessage" => "Unknown field",
          "type" => "unknown_field",
          "vars" => %{"field" => "postStats.nope", "kind" => "field constrained"}
        }
      ],
      "success" => false
    },
    "unknown_map_field" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Check that the field name is valid for the map's field constraints"
          },
          "fields" => ["postStats.wordCount"],
          "message" => "Unknown field %{field} for map return type",
          "path" => ["postStats"],
          "shortMessage" => "Unknown map field",
          "type" => "unknown_map_field",
          "vars" => %{"field" => "postStats.wordCount"}
        }
      ],
      "success" => false
    },
    "invalid_get_by" => %{
      "errors" => [
        %{
          "details" => %{"suggestion" => "Provide a scalar value for each getBy field"},
          "fields" => [],
          "message" => "bad get_by",
          "path" => ["getBy"],
          "shortMessage" => "Invalid getBy value",
          "type" => "invalid_get_by",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "unsupported_field_combination" => %{
      "errors" => [
        %{
          "details" => %{
            "fieldSpec" => "\"spec\"",
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Check the documentation for valid field specification formats"
          },
          "fields" => ["author"],
          "message" => "Unsupported combination of field type and specification for %{field}",
          "path" => [],
          "shortMessage" => "Unsupported field combination",
          "type" => "unsupported_field_combination",
          "vars" => %{"field" => "author", "fieldType" => "relationship"}
        }
      ],
      "success" => false
    },
    "missing_required_parameter" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Ensure %{parameter} parameter is provided and not empty"
          },
          "fields" => [],
          "message" => "Required parameter %{parameter} is missing or empty",
          "path" => [],
          "shortMessage" => "Missing required parameter",
          "type" => "missing_required_parameter",
          "vars" => %{"parameter" => "action"}
        }
      ],
      "success" => false
    },
    "calculation_requires_args" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Provide arguments in the format: {\"fullName\": {\"args\": {...}}}"
          },
          "fields" => ["author.fullName"],
          "message" => "Calculation %{field} requires arguments",
          "path" => ["author"],
          "shortMessage" => "Calculation requires arguments",
          "type" => "invalid_field_format",
          "vars" => %{"field" => "author.fullName"}
        }
      ],
      "success" => false
    },
    "unrecognised_term" => %{
      "errors" => [
        %{
          "errorId" => "<error-id>",
          "fields" => [],
          "message" => "Something went wrong. Unique error id: <error-id>",
          "path" => [],
          "shortMessage" => "Internal error",
          "type" => "internal_error",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "missing_identity_many" => %{
      "errors" => [
        %{
          "details" => %{
            "expectedKeys" => ["id", "slug"],
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" =>
              "Provide identity fields for one of the configured identities: id, slug"
          },
          "fields" => [],
          "message" =>
            "Identity is required but not provided. Expected one of: [%{expectedKeys}]",
          "path" => ["identity"],
          "shortMessage" => "Missing identity",
          "type" => "missing_identity",
          "vars" => %{"expectedKeys" => "id, slug"}
        }
      ],
      "success" => false
    },
    "requires_field_selection_pathless" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Specify which fields to select from this typed value"
          },
          "fields" => [],
          "message" => "%{fieldType} requires field selection",
          "path" => [],
          "shortMessage" => "Field selection required",
          "type" => "requires_field_selection",
          "vars" => %{"fieldType" => "Typed value"}
        }
      ],
      "success" => false
    },
    "missing_get_by_fields" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Provide values for all required getBy fields"
          },
          "fields" => ["title"],
          "message" => "Required getBy fields are missing: %{fields}",
          "path" => ["getBy"],
          "shortMessage" => "Missing required getBy fields",
          "type" => "missing_required_input",
          "vars" => %{"fields" => "title"}
        }
      ],
      "success" => false
    },
    "field_does_not_support_nesting" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Remove the nested specification for this field"
          },
          "fields" => ["post.title"],
          "message" => "Field %{field} does not support nested field selection",
          "path" => ["post"],
          "shortMessage" => "Field does not support nesting",
          "type" => "field_does_not_support_nesting",
          "vars" => %{"field" => "post.title"}
        }
      ],
      "success" => false
    },
    "ash_exception" => %{
      "errors" => [
        %{
          "fields" => [],
          "message" => "record not found",
          "path" => [],
          "shortMessage" => "Not found",
          "type" => "not_found",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "invalid_filter_value" => %{
      "errors" => [
        %{
          "details" => %{"expected" => "A list"},
          "fields" => [],
          "message" => "Invalid filter value",
          "path" => [],
          "shortMessage" => "Invalid filter value",
          "type" => "invalid_filter_value",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "invalid_calculation_argument_required" => %{
      "errors" => [
        %{
          "fields" => ["omissionText"],
          "message" => "is required",
          "path" => [],
          "shortMessage" => "Invalid calculation argument",
          "type" => "invalid_calculation_argument",
          "vars" => %{"field" => "omissionText"}
        }
      ],
      "success" => false
    },
    "invalid_calculation_argument_invalid" => %{
      "errors" => [
        %{
          "fields" => ["length"],
          "message" => "is invalid",
          "path" => [],
          "shortMessage" => "Invalid calculation argument",
          "type" => "invalid_calculation_argument",
          "vars" => %{"field" => "length"}
        }
      ],
      "success" => false
    },
    "invalid_identity_composite_primary_key" => %{
      "errors" => [
        %{
          "details" => %{
            "expectedKeys" => ["postId", "tagId"],
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Provide the identity as a map of postId, tagId"
          },
          "fields" => [],
          "message" =>
            "Identity must be a map of the primary key fields for a composite primary key: [%{expectedKeys}]",
          "path" => ["identity"],
          "shortMessage" => "Invalid identity",
          "type" => "invalid_identity",
          "vars" => %{"expectedKeys" => "postId, tagId"}
        }
      ],
      "success" => false
    },
    "get_by_not_supported" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "reason" => "unsupported",
            "suggestion" =>
              "Remove the getBy parameter. It is only available on entrypoints that declare get_by fields"
          },
          "fields" => [],
          "message" => "This action does not support the getBy parameter",
          "path" => ["getBy"],
          "shortMessage" => "getBy not supported",
          "type" => "get_by_not_supported",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "invalid_identity_keys" => %{
      "errors" => [
        %{
          "details" => %{
            "expectedKeys" => ["id"],
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "providedKeys" => ["slug"],
            "suggestion" => "Provide all required fields for one of the configured identities: id"
          },
          "fields" => [],
          "message" =>
            "Identity fields do not match any configured identity. Provided: [%{providedKeys}], expected: [%{expectedKeys}]",
          "path" => ["identity"],
          "shortMessage" => "Invalid identity",
          "type" => "invalid_identity",
          "vars" => %{"expectedKeys" => "id", "providedKeys" => "slug"}
        }
      ],
      "success" => false
    },
    "load_not_allowed" => %{
      "errors" => [
        %{
          "details" => %{
            "disallowedPaths" => ["author.posts"],
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" =>
              "Remove these fields from your request or check the entrypoint's load_restrictions"
          },
          "fields" => ["author.posts"],
          "message" => "Loading the following fields is not allowed: %{fields}",
          "path" => [],
          "shortMessage" => "Load not allowed",
          "type" => "load_not_allowed",
          "vars" => %{"fields" => "author.posts"}
        }
      ],
      "success" => false
    },
    "unknown_union_field" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" =>
              "Check that the union member name is valid for the union attribute definition"
          },
          "fields" => ["content.textMember"],
          "message" => "Unknown union member %{field}",
          "path" => ["content"],
          "shortMessage" => "Unknown union member",
          "type" => "unknown_union_field",
          "vars" => %{"field" => "content.textMember"}
        }
      ],
      "success" => false
    },
    "unknown_page_keys" => %{
      "errors" => [
        %{
          "details" => %{
            "expected" =>
              "Offset pagination (limit, offset, count) or keyset pagination (limit, after, before)"
          },
          "fields" => ["pageSize"],
          "message" => "Unknown pagination keys: %{keys}",
          "path" => ["page"],
          "shortMessage" => "Invalid pagination",
          "type" => "invalid_pagination",
          "vars" => %{"keys" => "pageSize"}
        }
      ],
      "success" => false
    },
    "invalid_field_selection" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Remove the field selection for this attribute field"
          },
          "fields" => ["post.viewCount"],
          "message" => "Cannot select fields from %{fieldType} %{field}",
          "path" => ["post"],
          "shortMessage" => "Invalid field selection",
          "type" => "invalid_field_selection",
          "vars" => %{"field" => "post.viewCount", "fieldType" => "attribute"}
        }
      ],
      "success" => false
    },
    "invalid_field_selection_aggregate_value" => %{
      "errors" => [
        %{
          "details" => %{"suggestion" => "Select only attributes of its value"},
          "fields" => ["firstNoteMeta"],
          "message" =>
            "Cannot load calculations or relationships of the value of %{fieldType} %{field}",
          "path" => [],
          "shortMessage" => "Invalid field selection",
          "type" => "invalid_field_selection",
          "vars" => %{"field" => "firstNoteMeta", "fieldType" => "aggregate"}
        }
      ],
      "success" => false
    },
    "invalid_identity_message" => %{
      "errors" => [
        %{
          "details" => %{"suggestion" => "Check the configured identities for this action"},
          "fields" => [],
          "message" => "bad identity",
          "path" => ["identity"],
          "shortMessage" => "Invalid identity",
          "type" => "invalid_identity",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "invalid_field_selection_primitive" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "requestedFields" => ["x"],
            "suggestion" => "Remove the field selection for this primitive type"
          },
          "fields" => [],
          "message" => "Cannot select fields from primitive type %{returnType}",
          "path" => [],
          "shortMessage" => "Invalid field selection",
          "type" => "invalid_field_selection",
          "vars" => %{"returnType" => "Integer"}
        }
      ],
      "success" => false
    },
    "page_and_limit_offset_combined" => %{
      "errors" => [
        %{
          "details" => %{
            "suggestion" =>
              "Use page for paginated results or bare limit/offset for a plain slice"
          },
          "fields" => ["posts"],
          "message" =>
            "Field %{field} combines page with bare limit/offset; use one or the other",
          "path" => [],
          "shortMessage" => "Invalid query options",
          "type" => "invalid_query_opts",
          "vars" => %{"field" => "posts"}
        }
      ],
      "success" => false
    },
    "ash_error_class" => %{
      "errors" => [
        %{
          "fields" => [],
          "message" => "record not found",
          "path" => [],
          "shortMessage" => "Not found",
          "type" => "not_found",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "invalid_field_selection_primitive_nil" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "requestedFields" => ["x"],
            "suggestion" => "Remove the field selection for this primitive type"
          },
          "fields" => [],
          "message" => "Cannot select fields from primitive type %{returnType}",
          "path" => ["post"],
          "shortMessage" => "Invalid field selection",
          "type" => "invalid_field_selection",
          "vars" => %{"returnType" => "nil"}
        }
      ],
      "success" => false
    },
    "invalid_calculation_args" => %{
      "errors" => [
        %{
          "details" => %{
            "expected" => "Map containing argument values or valid field selection format",
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes."
          },
          "fields" => ["fullName"],
          "message" => "Invalid arguments for calculation %{field}",
          "path" => [],
          "shortMessage" => "Invalid calculation arguments",
          "type" => "invalid_calculation_args",
          "vars" => %{"field" => "fullName"}
        }
      ],
      "success" => false
    },
    "duplicate_field" => %{
      "errors" => [
        %{
          "details" => %{"suggestion" => "Remove duplicate field specifications"},
          "fields" => ["post.viewCount"],
          "message" => "Field %{field} was requested multiple times",
          "path" => ["post"],
          "shortMessage" => "Duplicate field",
          "type" => "duplicate_field",
          "vars" => %{"field" => "post.viewCount"}
        }
      ],
      "success" => false
    },
    "list" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Check that the action name matches a configured entrypoint"
          },
          "fields" => [],
          "message" => "RPC action %{actionName} not found",
          "path" => [],
          "shortMessage" => "Action not found",
          "type" => "action_not_found",
          "vars" => %{"actionName" => "a"}
        },
        %{
          "fields" => [],
          "message" => "record not found",
          "path" => [],
          "shortMessage" => "Not found",
          "type" => "not_found",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "action_not_found" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Check that the action name matches a configured entrypoint"
          },
          "fields" => [],
          "message" => "RPC action %{actionName} not found",
          "path" => [],
          "shortMessage" => "Action not found",
          "type" => "action_not_found",
          "vars" => %{"actionName" => "list_postz"}
        }
      ],
      "success" => false
    },
    "invalid_request_format" => %{
      "errors" => [
        %{
          "details" => %{"expected" => "A map of request parameters"},
          "fields" => [],
          "message" => "Request parameters must be a map",
          "path" => [],
          "shortMessage" => "Invalid request format",
          "type" => "invalid_request_format",
          "vars" => %{"received" => "[\"x\"]"}
        }
      ],
      "success" => false
    },
    "invalid_input_format" => %{
      "errors" => [
        %{
          "details" => %{"expected" => "Map containing input parameters"},
          "fields" => [],
          "message" => "Input parameter must be a map",
          "path" => [],
          "shortMessage" => "Invalid input format",
          "type" => "invalid_input_format",
          "vars" => %{"received" => "\"x\""}
        }
      ],
      "success" => false
    },
    "unknown_input" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes."
          },
          "fields" => ["bogusKey"],
          "message" => "Unknown input %{field}",
          "path" => [],
          "shortMessage" => "Unknown input",
          "type" => "unknown_input",
          "vars" => %{"field" => "bogusKey"}
        }
      ],
      "success" => false
    },
    "unknown_input_nested" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes."
          },
          "fields" => ["bogusKey"],
          "message" => "Unknown input %{field}",
          "path" => ["settings", 0],
          "shortMessage" => "Unknown input",
          "type" => "unknown_input",
          "vars" => %{"field" => "bogusKey"}
        }
      ],
      "success" => false
    },
    "unknown_field_resource" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" =>
              "Check the field name spelling and ensure it's a public attribute, calculation, or relationship"
          },
          "fields" => ["author.userName"],
          "message" => "Unknown field %{field}",
          "path" => ["author"],
          "shortMessage" => "Unknown field",
          "type" => "unknown_field",
          "vars" => %{"field" => "author.userName"}
        }
      ],
      "success" => false
    },
    "missing_identity_primary_key" => %{
      "errors" => [
        %{
          "details" => %{
            "expectedKeys" => ["id"],
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" =>
              "Pass the id value directly as the identity field (e.g., identity: \"your-id-here\")"
          },
          "fields" => [],
          "message" => "Identity is required. Provide the id value directly.",
          "path" => ["identity"],
          "shortMessage" => "Missing identity",
          "type" => "missing_identity",
          "vars" => %{"expectedKeys" => "id"}
        }
      ],
      "success" => false
    },
    "invalid_field_type" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Check that the field exists and is accessible"
          },
          "fields" => ["author.userName"],
          "message" => "Unknown field %{field}",
          "path" => ["author"],
          "shortMessage" => "Unknown field",
          "type" => "unknown_field",
          "vars" => %{"field" => "author.userName"}
        }
      ],
      "success" => false
    },
    "invalid_union_input_no_member_key" => %{
      "errors" => [
        %{
          "details" => %{
            "expectedMembers" => ["text", "number"],
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Provide exactly one of the following keys: %{expectedMembers}"
          },
          "fields" => [],
          "message" => "Union input map does not contain any valid member key",
          "path" => ["blocks", 0],
          "shortMessage" => "Invalid union input",
          "type" => "invalid_union_input",
          "vars" => %{"expectedMembers" => "text, number"}
        }
      ],
      "success" => false
    },
    "filter_not_supported_top_level" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "reason" => "disabled",
            "suggestion" =>
              "Remove the filter parameter. It is unavailable because the action is not a list read (get?/non-read) or filtering is disabled via enable_filter?: false"
          },
          "fields" => [],
          "message" => "This action does not support the filter parameter",
          "path" => [],
          "shortMessage" => "Filter not supported",
          "type" => "filter_not_supported",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "sort_not_supported_nested" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "reason" => "disabled",
            "suggestion" =>
              "Remove the sort key. Sorting is unavailable because the entrypoint disables it (enable_sort?: false) or the relationship is not sortable?"
          },
          "fields" => ["author.posts"],
          "message" => "Relationship %{field} does not support sorting",
          "path" => ["author"],
          "shortMessage" => "Sort not supported",
          "type" => "sort_not_supported",
          "vars" => %{"field" => "author.posts"}
        }
      ],
      "success" => false
    },
    "args_and_query_opts_combined" => %{
      "errors" => [
        %{
          "details" => %{
            "suggestion" => "Remove the args key — relationships do not take arguments"
          },
          "fields" => ["posts"],
          "message" =>
            "Field %{field} combines args with query options; they are mutually exclusive",
          "path" => [],
          "shortMessage" => "Invalid query options",
          "type" => "invalid_query_opts",
          "vars" => %{"field" => "posts"}
        }
      ],
      "success" => false
    },
    "requires_field_selection" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Specify which fields to select from this relationship"
          },
          "fields" => ["post.author"],
          "message" => "%{fieldType} %{field} requires field selection",
          "path" => ["post"],
          "shortMessage" => "Field selection required",
          "type" => "requires_field_selection",
          "vars" => %{"field" => "post.author", "fieldType" => "Relationship"}
        }
      ],
      "success" => false
    },
    "query_opts_on_to_one" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Use a plain nested field list for to-one relationships"
          },
          "fields" => ["author"],
          "message" => "Relationship %{field} is to-one and does not accept query options",
          "path" => [],
          "shortMessage" => "Invalid query options",
          "type" => "invalid_query_opts",
          "vars" => %{"field" => "author"}
        }
      ],
      "success" => false
    },
    "invalid_field_format" => %{
      "errors" => [
        %{
          "details" => %{
            "fieldSpec" => "%{\"self\" => %{\"args\" => %{}}}",
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Check the documentation for valid field specification formats"
          },
          "fields" => [],
          "message" => "Invalid field specification format",
          "path" => ["author"],
          "shortMessage" => "Invalid field format",
          "type" => "invalid_field_format",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "invalid_pagination" => %{
      "errors" => [
        %{
          "details" => %{
            "expected" =>
              "Map with pagination parameters (limit, offset, before, after, etc.), or false for no pagination"
          },
          "fields" => [],
          "message" => "Invalid pagination parameter format",
          "path" => [],
          "shortMessage" => "Invalid pagination",
          "type" => "invalid_pagination",
          "vars" => %{"received" => "\"x\""}
        }
      ],
      "success" => false
    },
    "load_denied" => %{
      "errors" => [
        %{
          "details" => %{
            "deniedPaths" => ["secret"],
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Remove these fields from your request"
          },
          "fields" => ["secret"],
          "message" => "Loading the following fields is denied: %{fields}",
          "path" => [],
          "shortMessage" => "Load denied",
          "type" => "load_denied",
          "vars" => %{"fields" => "secret"}
        }
      ],
      "success" => false
    },
    "pagination_required" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" =>
              "Send a page map such as {\"limit\": 10}, or leave page out for the action's default page"
          },
          "fields" => [],
          "message" => "This action requires pagination, so page can't be false",
          "path" => ["page"],
          "shortMessage" => "Pagination required",
          "type" => "pagination_required",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "pagination_not_supported_top_level" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "reason" => "unsupported",
            "suggestion" =>
              "Remove the page parameter. It is unavailable because the action is not a list read (get?/non-read) or has no pagination configured"
          },
          "fields" => [],
          "message" => "This action does not support the page parameter",
          "path" => [],
          "shortMessage" => "Pagination not supported",
          "type" => "pagination_not_supported",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "unrecognised_tagged_tuple" => %{
      "errors" => [
        %{
          "errorId" => "<error-id>",
          "fields" => [],
          "message" => "Something went wrong. Unique error id: <error-id>",
          "path" => [],
          "shortMessage" => "Internal error",
          "type" => "internal_error",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "unexpected_get_by_fields" => %{
      "errors" => [
        %{
          "details" => %{
            "allowedFields" => ["title"],
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Only provide the allowed getBy fields: %{allowedFields}"
          },
          "fields" => ["viewCount"],
          "message" =>
            "Unexpected getBy fields: %{extraFields}. Allowed fields: %{allowedFields}",
          "path" => ["getBy"],
          "shortMessage" => "Unexpected getBy fields",
          "type" => "unexpected_get_by_fields",
          "vars" => %{"allowedFields" => "title", "extraFields" => "viewCount"}
        }
      ],
      "success" => false
    },
    "unknown_metadata_fields" => %{
      "errors" => [
        %{
          "details" => %{
            "allowedFields" => ["totalScore", "isCached"],
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Only request the allowed metadata fields: %{allowedFields}"
          },
          "fields" => ["isCachd"],
          "message" => "Unknown metadata fields: %{fields}. Allowed fields: %{allowedFields}",
          "path" => ["metadataFields"],
          "shortMessage" => "Unknown metadata fields",
          "type" => "unknown_metadata_fields",
          "vars" => %{"allowedFields" => "totalScore, isCached", "fields" => "isCachd"}
        }
      ],
      "success" => false
    },
    "query_opts_on_non_relationship" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" =>
              "Query options are only supported on has_many and many_to_many relationships"
          },
          "fields" => ["posts.title"],
          "message" =>
            "Field %{field} is a %{kind} and does not accept query options (page/filter/sort/limit/offset)",
          "path" => ["posts"],
          "shortMessage" => "Invalid query options",
          "type" => "invalid_query_opts",
          "vars" => %{"field" => "posts.title", "kind" => "attribute"}
        }
      ],
      "success" => false
    },
    "invalid_fields_type" => %{
      "errors" => [
        %{
          "details" => %{
            "expectedCode" => "array",
            "suggestion" => "Wrap field names in an array, e.g., [\"field1\", \"field2\"]"
          },
          "fields" => [],
          "message" => "Fields parameter must be an array",
          "path" => [],
          "shortMessage" => "Invalid fields type",
          "type" => "invalid_fields_type",
          "vars" => %{"received" => "\"title\""}
        }
      ],
      "success" => false
    },
    "nested_pagination_not_supported" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "reason" => "unsupported",
            "suggestion" =>
              "The relationship's read action has no pagination configured. Use bare limit/offset, or add pagination to the destination read action"
          },
          "fields" => ["posts"],
          "message" => "Relationship %{field} does not support pagination",
          "path" => [],
          "shortMessage" => "Pagination not supported",
          "type" => "pagination_not_supported",
          "vars" => %{"field" => "posts"}
        }
      ],
      "success" => false
    },
    "invalid_union_return" => %{
      "errors" => [
        %{
          "details" => %{},
          "fields" => [],
          "message" => "Action %{action} must return an Ash.Union value, not a bare member value",
          "path" => [],
          "shortMessage" => "Invalid union return",
          "type" => "invalid_union_return",
          "vars" => %{"action" => "payload"}
        }
      ],
      "success" => false
    },
    "invalid_union_input_not_a_map" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "suggestion" => "Provide union input in the format: {\"member_name\": value}"
          },
          "fields" => [],
          "message" => "Union input must be a map with exactly one member key",
          "path" => ["content"],
          "shortMessage" => "Invalid union input",
          "type" => "invalid_union_input",
          "vars" => %{}
        }
      ],
      "success" => false
    },
    "filter_not_supported_nested" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "reason" => "disabled",
            "suggestion" =>
              "Remove the filter key. Filtering is unavailable because the entrypoint disables it (enable_filter?: false) or the relationship is not filterable?"
          },
          "fields" => ["author.posts"],
          "message" => "Relationship %{field} does not support filtering",
          "path" => ["author"],
          "shortMessage" => "Filter not supported",
          "type" => "filter_not_supported",
          "vars" => %{"field" => "author.posts"}
        }
      ],
      "success" => false
    },
    "invalid_nested_page" => %{
      "errors" => [
        %{
          "details" => %{
            "hint" =>
              "This error is most likely happening because the generated client used is not up to date with the running backend. Check that you are using the latest generated client, and/or that it has been regenerated after the last backend changes.",
            "reason" => "unknown_keys",
            "suggestion" =>
              "Provide page keys valid for the relationship's pagination type (offset: limit/offset/count, keyset: limit/after/before/count)"
          },
          "fields" => ["posts"],
          "message" => "Invalid page configuration for relationship %{field}",
          "path" => [],
          "shortMessage" => "Invalid pagination",
          "type" => "invalid_pagination",
          "vars" => %{"field" => "posts", "keys" => "x"}
        }
      ],
      "success" => false
    }
  }

  test "the snapshot covers every case" do
    assert ErrorCases.cases() |> Enum.map(&elem(&1, 0)) |> Enum.sort() ==
             @golden |> Map.keys() |> Enum.sort()
  end

  test "unknown_input is the wire error Ash's NoSuchInput maps to" do
    ash_error =
      Ash.Error.Invalid.NoSuchInput.exception(
        resource: AshRpc.Test.Post,
        action: :create,
        input: "bogusKey",
        inputs: []
      )

    assert AshRpc.error_response(AshRpc.Test.Profile, {:unknown_input, "bogusKey"}) ==
             AshRpc.error_response(AshRpc.Test.Profile, ash_error)
  end

  test "the moduledoc's Error types section lists exactly the pipeline reason types" do
    runtime = AshRpc.Runtime.new(AshRpc.Test.Profile)

    emitted =
      for {_label, reason} <- ErrorCases.cases(),
          not is_exception(reason) and not is_list(reason),
          into: MapSet.new(),
          do: quietly(fn -> AshRpc.ErrorBuilder.build_error_response(runtime, reason).type end)

    {:docs_v1, _, _, _, %{"en" => moduledoc}, _, _} = Code.fetch_docs(AshRpc.ErrorBuilder)
    [_, section] = String.split(moduledoc, "## Error types")

    documented =
      ~r/^- `([a-z_]+)`(?: \/ `([a-z_]+)`)?/m
      |> Regex.scan(section)
      |> Enum.flat_map(&tl/1)
      |> MapSet.new()

    assert documented == emitted
  end

  for {label, _reason} <- ErrorCases.cases() do
    test "wire output for #{label} is unchanged" do
      {_, reason} = List.keyfind(ErrorCases.cases(), unquote(label), 0)

      response = quietly(fn -> AshRpc.error_response(AshRpc.Test.Profile, reason) end)

      assert normalize_error_ids(response) == Map.fetch!(@golden, unquote(label))
    end
  end

  # Unrecognised reasons log a warning with the term; keep it out of the test output.
  defp quietly(fun) do
    {result, _log} = ExUnit.CaptureLog.with_log(fun)
    result
  end

  # internal_error carries a fresh id per call; the snapshot pins its shape.
  defp normalize_error_ids(%{"errors" => errors} = response),
    do: %{response | "errors" => Enum.map(errors, &normalize_error_id/1)}

  defp normalize_error_id(%{"errorId" => id} = error) do
    %{
      error
      | "errorId" => "<error-id>",
        "message" => String.replace(error["message"], id, "<error-id>")
    }
  end

  defp normalize_error_id(error), do: error
end
