# Unit-test helper: values known only after apply (resource IDs) reach the module,
# as they do in the examples. A plan must not fail on for_each or dynamic blocks.
# Not a usable root: it has no provider block (the test uses a mock provider).

terraform {
  required_version = ">= 1.11.0"

  required_providers {
    scaleway = {
      source  = "scaleway/scaleway"
      version = "~> 2.93"
    }
  }
}

resource "terraform_data" "network" {
  input = "fr-par/11111111-1111-1111-1111-111111111111"
}

resource "terraform_data" "other_network" {
  input = "fr-par/22222222-2222-2222-2222-222222222222"
}

resource "terraform_data" "secret" {
  input = "fr-par/44444444-4444-4444-4444-444444444444"
}

module "gen_ai" {
  source = "../.."

  project_id      = "33333333-3333-3333-3333-333333333333"
  private_network = { pn_id = terraform_data.network.output }

  deployments = {
    a = { model = "meta/llama-3.1-8b-instruct:fp8", node_type = "L4" }
    b = {
      model           = "meta/llama-3.1-8b-instruct:fp8"
      node_type       = "L4"
      private_network = { pn_id = terraform_data.other_network.output }
    }
  }

  iam_access = {
    api_key = { secret_id = terraform_data.secret.output, expires_at = "2027-01-31T00:00:00Z" }
  }
}

output "deployment_keys" {
  value = keys(module.gen_ai.deployments)
}
