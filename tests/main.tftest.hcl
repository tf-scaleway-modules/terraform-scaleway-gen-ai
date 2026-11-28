# Unit tests: mock provider, command = plan (apply only for the one check that
# reads a computed value). No Scaleway account, no network beyond `tofu init`.

mock_provider "scaleway" {
  mock_data "scaleway_inference_model" {
    defaults = {
      id       = "fr-par/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
      region   = "fr-par"
      has_eula = false
      nodes_support = [
        {
          node_type_name = "L4"
          quantization   = [{ quantization_bits = 8, allowed = true, max_context_size = 85000 }]
        },
        {
          node_type_name = "H100"
          quantization   = [{ quantization_bits = 8, allowed = false, max_context_size = 0 }]
        },
      ]
    }
  }

  mock_resource "scaleway_iam_application" {
    defaults = {
      id = "55555555-5555-5555-5555-555555555555"
    }
  }

  mock_resource "scaleway_inference_deployment" {
    defaults = {
      status = "ready"
    }
  }
}

variables {
  private_network = { pn_id = "fr-par/11111111-1111-1111-1111-111111111111" }
  deployments = {
    api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4" }
  }
}

run "no_input_creates_nothing" {
  command = plan

  variables {
    deployments     = {}
    private_network = null
  }

  assert {
    condition     = length(scaleway_inference_deployment.this) == 0 && length(scaleway_inference_model.this) == 0 && length(scaleway_iam_application.this) == 0 && length(terraform_data.endpoint) == 0
    error_message = "nothing is planned without deployments, models or iam_access"
  }
}

run "private_by_default" {
  command = plan

  assert {
    condition     = length(scaleway_inference_deployment.this["api"].private_endpoint) == 1 && length(scaleway_inference_deployment.this["api"].public_endpoint) == 0
    error_message = "one private endpoint, no public endpoint"
  }
  assert {
    condition     = scaleway_inference_deployment.this["api"].private_endpoint[0].disable_auth == false
    error_message = "authentication stays on"
  }
  assert {
    condition     = scaleway_inference_deployment.this["api"].name == "api" && scaleway_inference_deployment.this["api"].min_size == 1 && scaleway_inference_deployment.this["api"].max_size == 1 && scaleway_inference_deployment.this["api"].accept_eula == false
    error_message = "defaults: name from the key, size 1/1, EULA not accepted"
  }
  assert {
    condition     = length(scaleway_iam_application.this) == 0 && length(scaleway_inference_model.this) == 0
    error_message = "no IAM and no custom model by default"
  }
}

run "hybrid_endpoints" {
  command = plan

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", public_endpoint = true } }
  }

  expect_failures = [check.public_endpoints]

  assert {
    condition     = length(scaleway_inference_deployment.this["api"].private_endpoint) == 1 && length(scaleway_inference_deployment.this["api"].public_endpoint) == 1
    error_message = "private and public endpoints"
  }
  assert {
    condition     = scaleway_inference_deployment.this["api"].public_endpoint[0].is_enabled && !scaleway_inference_deployment.this["api"].public_endpoint[0].disable_auth
    error_message = "public endpoint enabled with authentication"
  }
}

run "public_only" {
  command = plan

  variables {
    private_network = null
    deployments     = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", public_endpoint = true } }
  }

  expect_failures = [check.public_endpoints]

  assert {
    condition     = length(scaleway_inference_deployment.this["api"].private_endpoint) == 0 && length(scaleway_inference_deployment.this["api"].public_endpoint) == 1
    error_message = "public endpoint only"
  }
}

run "entry_network_overrides_module_network" {
  command = plan

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", private_network = { pn_id = "fr-par/22222222-2222-2222-2222-222222222222" } } }
  }

  assert {
    condition     = scaleway_inference_deployment.this["api"].private_endpoint[0].private_network_id == "fr-par/22222222-2222-2222-2222-222222222222"
    error_message = "the entry network wins"
  }
}

run "entry_network_without_module_network" {
  command = plan

  variables {
    private_network = null
    deployments     = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", private_network = { pn_id = "fr-par/22222222-2222-2222-2222-222222222222" } } }
  }

  assert {
    condition     = length(scaleway_inference_deployment.this["api"].private_endpoint) == 1
    error_message = "entry network alone gives a private endpoint"
  }
}

run "tags_merged_and_sized" {
  command = plan

  variables {
    tags        = ["purpose=test"]
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", max_size = 3, tags = ["purpose=test", "team=ai"] } }
  }

  assert {
    condition     = join(",", scaleway_inference_deployment.this["api"].tags) == "purpose=test,team=ai"
    error_message = "module and entry tags are merged without duplicates"
  }
  assert {
    condition     = scaleway_inference_deployment.this["api"].min_size == 1 && scaleway_inference_deployment.this["api"].max_size == 3
    error_message = "pool sizes"
  }
}

run "unauthenticated_with_opt_out" {
  command = plan

  variables {
    allow_unauthenticated_endpoints = true
    deployments                     = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", disable_auth = true } }
  }

  expect_failures = [check.unauthenticated_endpoints]

  assert {
    condition     = scaleway_inference_deployment.this["api"].private_endpoint[0].disable_auth
    error_message = "authentication disabled only with the opt-out"
  }
}

run "rejects_unauthenticated_public_endpoint" {
  command = plan

  variables {
    allow_unauthenticated_endpoints = true
    deployments                     = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", disable_auth = true, public_endpoint = true } }
  }

  expect_failures = [scaleway_inference_deployment.this, check.public_endpoints, check.unauthenticated_endpoints]
}

run "endpoint_holder_tracks_settings" {
  command = plan

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", public_endpoint = true, accept_eula = true } }
  }

  expect_failures = [check.public_endpoints]

  assert {
    condition     = terraform_data.endpoint["api"].input.public_endpoint == true && terraform_data.endpoint["api"].input.disable_auth == false && terraform_data.endpoint["api"].input.pn_id == "fr-par/11111111-1111-1111-1111-111111111111" && terraform_data.endpoint["api"].input.accept_eula == true
    error_message = "the settings holder carries every setting the provider cannot update in place"
  }
}

run "catalog_lookup_deduplicated" {
  command = plan

  variables {
    deployments = {
      a = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4" }
      b = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4" }
    }
  }

  assert {
    condition     = length(data.scaleway_inference_model.catalog) == 1 && length(scaleway_inference_deployment.this) == 2
    error_message = "one catalog read for two deployments of the same model"
  }
}

run "custom_model_deployment" {
  command = plan

  variables {
    custom_models = { mine = { url = "https://huggingface.co/org/model" } }
    deployments   = { api = { custom_model = "mine", node_type = "L4" } }
  }

  assert {
    condition     = scaleway_inference_model.this["mine"].name == "mine" && scaleway_inference_model.this["mine"].url == "https://huggingface.co/org/model"
    error_message = "custom model planned from its URL"
  }
  assert {
    condition     = length(data.scaleway_inference_model.catalog) == 0
    error_message = "no catalog read for a custom model"
  }
}

run "gated_custom_model" {
  command = plan

  variables {
    custom_models        = { mine = { url = "https://huggingface.co/org/model", secret_version = 1 } }
    custom_model_secrets = { mine = "hf_test_token" }
    deployments          = {}
    private_network      = null
  }

  assert {
    condition     = scaleway_inference_model.this["mine"].secret_wo_version == 1
    error_message = "secret version sent"
  }
  assert {
    condition     = scaleway_inference_model.this["mine"].secret == null
    error_message = "the plain secret argument is not used"
  }
}

run "no_catalog_or_models_when_empty" {
  command = plan

  variables {
    deployments     = {}
    private_network = null
  }

  assert {
    condition     = length(data.scaleway_inference_model.catalog) == 0
    error_message = "no catalog read"
  }
}

run "iam_default_identity" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = {}
  }

  assert {
    condition     = length(scaleway_iam_application.this) == 1 && length(scaleway_iam_policy.this) == 1 && length(scaleway_iam_api_key.this) == 0
    error_message = "application and policy, no API key"
  }
  assert {
    condition     = toset(scaleway_iam_policy.this["this"].rule[0].permission_set_names) == toset(["GenerativeApisModelAccess"]) && toset(scaleway_iam_policy.this["this"].rule[0].project_ids) == toset(["33333333-3333-3333-3333-333333333333"])
    error_message = "least privilege on the project"
  }
}

run "iam_key_in_secret_manager" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = { api_key = { secret_id = "fr-par/44444444-4444-4444-4444-444444444444", expires_at = "2027-01-31T00:00:00Z" } }
  }

  assert {
    condition     = length(scaleway_iam_api_key.this) == 1 && scaleway_iam_api_key.this["this"].secret_id == "fr-par/44444444-4444-4444-4444-444444444444" && scaleway_iam_api_key.this["this"].default_project_id == "33333333-3333-3333-3333-333333333333"
    error_message = "key written to the secret"
  }
  assert {
    condition     = output.iam_api_key_secret_key == null
    error_message = "no secret key output with secret_id"
  }
}

run "iam_key_secret_in_state_opt_in" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = { api_key = { allow_secret_in_state = true, expires_at = "2027-01-31T00:00:00Z" } }
  }

  assert {
    condition     = length(scaleway_iam_api_key.this) == 1
    error_message = "key planned with the explicit opt-in"
  }
}

run "check_api_key_without_expiry" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = { api_key = { secret_id = "44444444-4444-4444-4444-444444444444" } }
  }

  expect_failures = [check.api_key_expiry]
}

run "check_full_access" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = { permission_sets = ["GenerativeApisFullAccess"] }
  }

  expect_failures = [check.full_access_permissions]
}

run "check_deployment_not_ready" {
  command = apply

  override_resource {
    target = scaleway_inference_deployment.this["api"]
    values = {
      status = "error"
    }
  }

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4" } }
  }

  expect_failures = [check.deployments_ready]
}

run "rejects_project_id_not_uuid" {
  command = plan

  variables {
    project_id = "default"
  }

  expect_failures = [var.project_id]
}

run "rejects_region_not_a_region" {
  command = plan

  variables {
    region = "Paris"
  }

  expect_failures = [var.region]
}

run "rejects_tag_without_equal_sign" {
  command = plan

  variables {
    tags = ["no-equal-sign"]
  }

  expect_failures = [var.tags]
}

run "rejects_private_network_bare_uuid" {
  command = plan

  variables {
    private_network = { pn_id = "11111111-1111-1111-1111-111111111111" }
  }

  expect_failures = [var.private_network]
}

run "rejects_custom_model_http_url" {
  command = plan

  variables {
    custom_models = { m = { url = "http://example.com/model" } }
  }

  expect_failures = [var.custom_models]
}

run "rejects_custom_model_bad_name" {
  command = plan

  variables {
    custom_models = { m = { name = "Bad Name", url = "https://example.com/model" } }
  }

  expect_failures = [var.custom_models]
}

run "rejects_custom_model_secret_version_zero" {
  command = plan

  variables {
    custom_models = { m = { url = "https://example.com/model", secret_version = 0 } }
  }

  expect_failures = [var.custom_models]
}

run "rejects_custom_model_secret_for_unknown_key" {
  command = plan

  variables {
    custom_model_secrets = { ghost = "token" }
  }

  expect_failures = [var.custom_model_secrets]
}

run "rejects_custom_model_empty_secret" {
  command = plan

  variables {
    custom_models        = { m = { url = "https://example.com/model", secret_version = 1 } }
    custom_model_secrets = { m = "" }
  }

  expect_failures = [var.custom_model_secrets]
}

run "rejects_deployment_bad_name" {
  command = plan

  variables {
    deployments = { api = { name = "Bad Name", model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4" } }
  }

  expect_failures = [var.deployments]
}

run "rejects_deployment_bad_node_type" {
  command = plan

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "l4 gpu" } }
  }

  expect_failures = [var.deployments]
}

run "rejects_deployment_model_and_custom_model" {
  command = plan

  variables {
    custom_models = { m = { url = "https://example.com/model" } }
    deployments   = { api = { model = "meta/llama-3.1-8b-instruct:fp8", custom_model = "m", node_type = "L4" } }
  }

  expect_failures = [var.deployments]
}

run "rejects_deployment_without_model" {
  command = plan

  variables {
    deployments = { api = { node_type = "L4" } }
  }

  expect_failures = [var.deployments]
}

run "rejects_deployment_unknown_custom_model" {
  command = plan

  variables {
    deployments = { api = { custom_model = "other", node_type = "L4" } }
  }

  expect_failures = [var.deployments]
}

run "rejects_deployment_bad_model_name" {
  command = plan

  variables {
    deployments = { api = { model = "llama", node_type = "L4" } }
  }

  expect_failures = [var.deployments]
}

run "rejects_deployment_max_below_min" {
  command = plan

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", min_size = 2, max_size = 1 } }
  }

  expect_failures = [var.deployments]
}

run "rejects_deployment_zero_min_size" {
  command = plan

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", min_size = 0 } }
  }

  expect_failures = [var.deployments]
}

run "rejects_deployment_network_bare_uuid" {
  command = plan

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", private_network = { pn_id = "11111111-1111-1111-1111-111111111111" } } }
  }

  expect_failures = [var.deployments]
}

run "rejects_deployment_disable_auth_without_opt_out" {
  command = plan

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", disable_auth = true } }
  }

  expect_failures = [var.deployments]
}

run "rejects_deployment_bad_tag" {
  command = plan

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", tags = ["bad"] } }
  }

  expect_failures = [var.deployments]
}

run "rejects_iam_requires_project_id" {
  command = plan

  variables {
    iam_access = {}
  }

  expect_failures = [var.iam_access]
}

run "rejects_iam_disallowed_permission_set" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = { permission_sets = ["AllProductsFullAccess"] }
  }

  expect_failures = [var.iam_access]
}

run "rejects_iam_legacy_permission_set" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = { permission_sets = ["InferenceFullAccess"] }
  }

  expect_failures = [var.iam_access]
}

run "rejects_iam_empty_permission_sets" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = { permission_sets = [] }
  }

  expect_failures = [var.iam_access]
}

run "rejects_iam_empty_name" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = { name = "" }
  }

  expect_failures = [var.iam_access]
}

run "rejects_iam_bad_secret_id" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = { api_key = { secret_id = "my-secret", expires_at = "2027-01-31T00:00:00Z" } }
  }

  expect_failures = [var.iam_access]
}

run "rejects_iam_bad_expiry" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = { api_key = { secret_id = "44444444-4444-4444-4444-444444444444", expires_at = "next year" } }
  }

  expect_failures = [var.iam_access]
}

run "rejects_iam_key_without_secret_id_or_opt_in" {
  command = plan

  variables {
    project_id = "33333333-3333-3333-3333-333333333333"
    iam_access = { api_key = {} }
  }

  expect_failures = [var.iam_access]
}

run "rejects_deployment_without_endpoint" {
  command = plan

  variables {
    private_network = null
  }

  expect_failures = [scaleway_inference_deployment.this]
}

run "rejects_unsupported_node_type" {
  command = plan

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "H100" } }
  }

  expect_failures = [scaleway_inference_deployment.this]
}

run "rejects_eula_not_accepted" {
  command = plan

  override_data {
    target = data.scaleway_inference_model.catalog["meta/llama-3.1-8b-instruct:fp8"]
    values = {
      id       = "fr-par/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
      region   = "fr-par"
      has_eula = true
      nodes_support = [
        { node_type_name = "L4", quantization = [{ quantization_bits = 8, allowed = true, max_context_size = 85000 }] },
      ]
    }
  }

  expect_failures = [scaleway_inference_deployment.this]
}

run "accepts_eula_when_accepted" {
  command = plan

  override_data {
    target = data.scaleway_inference_model.catalog["meta/llama-3.1-8b-instruct:fp8"]
    values = {
      id       = "fr-par/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
      region   = "fr-par"
      has_eula = true
      nodes_support = [
        { node_type_name = "L4", quantization = [{ quantization_bits = 8, allowed = true, max_context_size = 85000 }] },
      ]
    }
  }

  variables {
    deployments = { api = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4", accept_eula = true } }
  }

  assert {
    condition     = scaleway_inference_deployment.this["api"].accept_eula
    error_message = "EULA accepted explicitly"
  }
}

run "rejects_region_different_from_provider" {
  command = plan

  variables {
    region = "nl-ams"
  }

  expect_failures = [scaleway_inference_deployment.this]
}

run "rejects_token_without_secret_version" {
  command = plan

  variables {
    custom_models        = { m = { url = "https://example.com/model" } }
    custom_model_secrets = { m = "token" }
    deployments          = {}
    private_network      = null
  }

  expect_failures = [scaleway_inference_model.this]
}

run "rejects_secret_version_without_token" {
  command = plan

  variables {
    custom_models   = { m = { url = "https://example.com/model", secret_version = 1 } }
    deployments     = {}
    private_network = null
  }

  expect_failures = [scaleway_inference_model.this]
}

# Regression: IDs known only after apply must not break for_each or dynamic blocks.
run "plans_with_values_known_after_apply" {
  command = plan

  module {
    source = "./tests/unknown"
  }


  assert {
    condition     = length(output.deployment_keys) == 2
    error_message = "the two deployments are planned with unknown network and secret IDs"
  }
}
