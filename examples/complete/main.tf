# Full surface: Private Network, hybrid deployment of a catalog model, optional
# custom model, and an IAM identity whose API key is written to Secret Manager.
# One GPU deployment; it bills per hour while it exists.

variable "project_id" {
  description = "Project of every resource (the IAM policy is scoped to it)."
  type        = string
}

variable "name_prefix" {
  description = "Prefix of every resource name."
  type        = string
  default     = "gen-ai-complete"
}

variable "accept_eula" {
  description = "Accepts the end-user licence agreement of the model, when it has one. The default model has none."
  type        = bool
  default     = false
}

variable "public_endpoint" {
  description = "Adds a public endpoint (authenticated) next to the private one."
  type        = bool
  default     = true
}

variable "api_key_expires_at" {
  description = "Expiry of the IAM API key, UTC `YYYY-MM-DDTHH:MM:SSZ`. `null` never expires (the module warns)."
  type        = string
  default     = null
}

variable "custom_model_url" {
  description = "HTTPS URL of a custom model to register (for example a Hugging Face repository). `null` registers none."
  type        = string
  default     = null
}

variable "custom_model_gated" {
  description = "The custom model needs an access token (`custom_model_token`)."
  type        = bool
  default     = false
}

variable "custom_model_token" {
  description = "Access token of a gated custom model; write-only, never stored in the state. Only used when `custom_model_gated` is true."
  type        = string
  default     = null
  sensitive   = true
  ephemeral   = true
}

locals {
  tags = ["purpose=module-test"]
}

resource "scaleway_vpc" "this" {
  name       = var.name_prefix
  tags       = local.tags
  project_id = var.project_id
}

resource "scaleway_vpc_private_network" "this" {
  name       = var.name_prefix
  vpc_id     = scaleway_vpc.this.id
  tags       = local.tags
  project_id = var.project_id
}

# Receives the secret key of the API key, so it never reaches the state.
resource "scaleway_secret" "api_key" {
  name       = "${var.name_prefix}-api-key"
  tags       = local.tags
  project_id = var.project_id
}

module "gen_ai" {
  source = "../.."

  project_id = var.project_id
  tags       = local.tags

  private_network = { pn_id = scaleway_vpc_private_network.this.id }

  custom_models = var.custom_model_url == null ? {} : {
    custom = {
      name           = "${var.name_prefix}-model"
      url            = var.custom_model_url
      secret_version = var.custom_model_gated ? 1 : null
    }
  }
  custom_model_secrets = var.custom_model_gated ? { custom = var.custom_model_token } : {}

  deployments = {
    embeddings = {
      name            = "${var.name_prefix}-embeddings"
      model           = "qwen/qwen3-embedding-8b:bf16"
      node_type       = "L4"
      accept_eula     = var.accept_eula
      public_endpoint = var.public_endpoint
    }
  }

  iam_access = {
    name = "${var.name_prefix}-access"
    api_key = {
      description = "${var.name_prefix} access key"
      secret_id   = scaleway_secret.api_key.id
      expires_at  = var.api_key_expires_at
    }
  }
}
