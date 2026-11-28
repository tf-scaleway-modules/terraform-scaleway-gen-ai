# GPU-free fixture: VPC, Private Network, Secret Manager secret and the module with
# an IAM identity. run.sh applies it, asserts server-side, plans (never applies) a
# catalog deployment and a custom model, requires an empty second plan and destroys.

locals {
  tags = ["purpose=module-test"]
}

resource "scaleway_vpc" "this" {
  name       = var.name
  tags       = local.tags
  project_id = var.project_id
}

resource "scaleway_vpc_private_network" "this" {
  name       = var.name
  vpc_id     = scaleway_vpc.this.id
  tags       = local.tags
  project_id = var.project_id
}

resource "scaleway_secret" "api_key" {
  count = var.iam ? 1 : 0

  name       = "${var.name}-api-key"
  tags       = local.tags
  project_id = var.project_id
}

module "gen_ai" {
  source = "../.."

  project_id = var.project_id
  tags       = local.tags

  private_network = { pn_id = scaleway_vpc_private_network.this.id }

  custom_models = var.custom_model_url == null ? {} : {
    sentinel = {
      name           = "${var.name}-model"
      url            = var.custom_model_url
      secret_version = 1
    }
  }
  custom_model_secrets = var.custom_model_token == null ? {} : { sentinel = var.custom_model_token }

  deployments = var.deployment ? {
    it = {
      name      = "${var.name}-it"
      model     = "qwen/qwen3-embedding-8b:bf16"
      node_type = "L4"
    }
  } : {}

  iam_access = var.iam ? {
    name = "${var.name}-access"
    api_key = {
      description = "${var.name} access key"
      secret_id   = scaleway_secret.api_key[0].id
      expires_at  = var.expires_at
    }
  } : null
}
