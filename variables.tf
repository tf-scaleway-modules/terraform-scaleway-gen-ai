# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              INPUT VARIABLES                                 ║
# ║                                                                              ║
# ║  Scaleway Generative APIs - Dedicated Deployment (Managed Inference).        ║
# ║  Variables are organized by category with comprehensive validation.          ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ==============================================================================
# Project Configuration
# ==============================================================================

variable "project_id" {
  description = "Scaleway Project ID (UUID) in which the deployments and custom models are created. `null` uses the default project of the provider configuration. Required when `iam_access` is set: its policy is scoped to this project."
  type        = string
  default     = null

  validation {
    condition     = var.project_id == null || can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.project_id))
    error_message = "Project ID must be a valid UUID."
  }
}

variable "region" {
  description = "Scaleway region of the deployments and custom models, for example `fr-par`. `null` uses the region of the provider configuration. Check that Generative APIs - Dedicated Deployment is available there."
  type        = string
  default     = null

  validation {
    condition     = var.region == null || can(regex("^[a-z]{2}-[a-z]{3}$", var.region))
    error_message = "Region must look like fr-par."
  }
}

variable "tags" {
  description = "Tags added to every deployment and to the IAM application and policy, as `key=value` strings."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for t in var.tags : can(regex("^[^=\\s]+=\\S*$", t))])
    error_message = "Tags must be key=value strings."
  }
}

# ==============================================================================
# Network and Authentication
# ==============================================================================

variable "private_network" {
  description = "Private Network of the private endpoint of every deployment, as `{ pn_id = \"<region>/<uuid>\" }` (the `id` of `scaleway_vpc_private_network`; the regional form is the one the provider reads back unchanged). A deployment can override it with its own `private_network`. `null` means private endpoints only where a deployment sets its own."
  type = object({
    pn_id = string
  })
  default = null

  validation {
    condition     = var.private_network == null || can(regex("^[a-z]{2}-[a-z]{3}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.private_network.pn_id))
    error_message = "private_network.pn_id must be a regional ID <region>/<uuid>, as returned by scaleway_vpc_private_network.id."
  }
}

variable "allow_unauthenticated_endpoints" {
  description = "Allows a private-only deployment to set `disable_auth = true`, which removes the API key requirement on its private endpoint (never on a deployment with `public_endpoint = true`). Keep `false` unless the Private Network is trusted."
  type        = bool
  default     = false
}

# ==============================================================================
# Custom Models
# ==============================================================================

variable "custom_models" {
  description = "Map of custom models to create from an HTTPS URL (for example a Hugging Face repository), keyed by a stable reference used by `deployments[*].custom_model`. `name` defaults to the key. `secret_version` is set for a gated model and rotates its token (replaces the model)."
  type = map(object({
    name           = optional(string)
    url            = string
    secret_version = optional(number)
  }))
  default = {}

  validation {
    condition     = alltrue([for k, m in var.custom_models : can(regex("^[a-z][a-z0-9-]{0,62}$", coalesce(m.name, k)))])
    error_message = "Custom model names must be 1-63 lowercase letters, numbers and hyphens, starting with a letter."
  }

  validation {
    condition     = alltrue([for m in var.custom_models : can(regex("^https://", m.url))])
    error_message = "Custom model url must be an https URL."
  }

  validation {
    condition     = alltrue([for m in var.custom_models : m.secret_version == null || (m.secret_version >= 1 && floor(m.secret_version) == m.secret_version)])
    error_message = "secret_version must be an integer >= 1."
  }
}

variable "custom_model_secrets" {
  description = "Access tokens of gated custom models (for example a Hugging Face token), keyed like `custom_models`, sent through the write-only `secret_wo` argument so they never land in the state or the plan (OpenTofu/Terraform 1.11 or later). A model with a token needs `secret_version` and the reverse; provide the tokens from an ephemeral source or `TF_VAR_custom_model_secrets`."
  type        = map(string)
  default     = {}
  sensitive   = true
  ephemeral   = true

  validation {
    condition     = alltrue([for k in keys(var.custom_model_secrets) : contains(keys(var.custom_models), k)])
    error_message = "custom_model_secrets keys must be keys of custom_models."
  }

  validation {
    condition     = alltrue([for s in values(var.custom_model_secrets) : length(s) > 0])
    error_message = "Custom model secrets must not be empty."
  }
}

# ==============================================================================
# Deployments
# ==============================================================================

variable "deployments" {
  description = "Map of deployments, keyed by a stable reference (also the default `name`). Each entry sets exactly one of `model` (exact Scaleway catalog name such as `meta/llama-3.1-8b-instruct:fp8`) or `custom_model` (a key of `custom_models`), a GPU `node_type` (for example `L4`), and optionally `min_size`/`max_size` (pool, default 1), `accept_eula`, `private_network` (overrides the module input), `public_endpoint` (default false), `disable_auth` (needs `allow_unauthenticated_endpoints` and a private-only deployment: it is rejected together with `public_endpoint`) and `tags` (sent at creation only: the provider cannot read deployment tags back, so later tag changes are ignored). Only `name`, `tags`, `min_size` and `max_size` change in place: a change of endpoints, `accept_eula`, `node_type` or model replaces the deployment (GPU re-provisioning time, new endpoint URL). A deployment bills per hour while it exists."
  type = map(object({
    name            = optional(string)
    model           = optional(string)
    custom_model    = optional(string)
    node_type       = string
    min_size        = optional(number, 1)
    max_size        = optional(number, 1)
    accept_eula     = optional(bool, false)
    private_network = optional(object({ pn_id = string }))
    public_endpoint = optional(bool, false)
    disable_auth    = optional(bool, false)
    tags            = optional(list(string), [])
  }))
  default = {}

  validation {
    condition     = alltrue([for k, d in var.deployments : can(regex("^[a-z][a-z0-9-]{0,62}$", coalesce(d.name, k)))])
    error_message = "Deployment names must be 1-63 lowercase letters, numbers and hyphens, starting with a letter."
  }

  validation {
    condition     = alltrue([for d in var.deployments : can(regex("^[A-Za-z0-9-]+$", d.node_type))])
    error_message = "node_type must contain only letters, numbers and hyphens (for example L4)."
  }

  validation {
    condition     = alltrue([for d in var.deployments : (d.model == null) != (d.custom_model == null)])
    error_message = "Set exactly one of model or custom_model."
  }

  validation {
    condition     = alltrue([for d in var.deployments : d.model == null || can(regex("^[a-z0-9][a-z0-9._-]*/[a-z0-9][a-z0-9._-]*:[a-z0-9]+$", d.model))])
    error_message = "model must be the exact catalog name <org>/<name>:<quantization>."
  }

  validation {
    condition     = alltrue([for d in var.deployments : d.custom_model == null || contains(keys(var.custom_models), d.custom_model)])
    error_message = "custom_model must be a key of custom_models."
  }

  validation {
    condition = alltrue([
      for d in var.deployments :
      d.min_size >= 1 && d.max_size >= d.min_size && floor(d.min_size) == d.min_size && floor(d.max_size) == d.max_size
    ])
    error_message = "min_size and max_size must be integers >= 1 and max_size >= min_size."
  }

  validation {
    condition = alltrue([
      for d in var.deployments :
      d.private_network == null || can(regex("^[a-z]{2}-[a-z]{3}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", d.private_network.pn_id))
    ])
    error_message = "private_network.pn_id must be a regional ID <region>/<uuid>."
  }

  validation {
    condition     = var.allow_unauthenticated_endpoints || alltrue([for d in var.deployments : !d.disable_auth])
    error_message = "disable_auth = true requires allow_unauthenticated_endpoints = true."
  }

  validation {
    condition     = alltrue([for d in var.deployments : alltrue([for t in d.tags : can(regex("^[^=\\s]+=\\S*$", t))])])
    error_message = "Tags must be key=value strings."
  }
}

# ==============================================================================
# IAM Access (optional)
# ==============================================================================

variable "iam_access" {
  description = "Optional identity to call the endpoints: an IAM application and a policy scoped to `project_id` (required) with `permission_sets` (`GenerativeApisModelAccess` by default, `GenerativeApisFullAccess` also allowed), and optionally an API key (`api_key`). The key secret is written to the Secret Manager secret `api_key.secret_id`, so it stays out of the state; without `secret_id` it lands in the state and needs `api_key.allow_secret_in_state = true`. Creating IAM objects needs organization-scoped IAM rights: apply it from a separate, gated stack. `null` creates nothing."
  type = object({
    name            = optional(string, "inference-access")
    description     = optional(string, "Calls the Generative APIs dedicated deployments of the project")
    permission_sets = optional(list(string), ["GenerativeApisModelAccess"])
    api_key = optional(object({
      description           = optional(string, "Generative APIs endpoint access")
      expires_at            = optional(string)
      secret_id             = optional(string)
      allow_secret_in_state = optional(bool, false)
    }))
  })
  default = null

  validation {
    condition     = var.iam_access == null || (length(var.iam_access.name) >= 1 && length(var.iam_access.name) <= 64)
    error_message = "iam_access.name must be 1-64 characters."
  }

  validation {
    condition = var.iam_access == null || (
      length(var.iam_access.permission_sets) > 0 &&
      alltrue([for p in var.iam_access.permission_sets : contains(["GenerativeApisModelAccess", "GenerativeApisFullAccess"], p)])
    )
    error_message = "permission_sets must be a non-empty list of GenerativeApisModelAccess or GenerativeApisFullAccess."
  }

  validation {
    condition     = var.iam_access == null || var.project_id != null
    error_message = "iam_access requires project_id: the policy is scoped to one project."
  }

  validation {
    condition     = try(var.iam_access.api_key.expires_at, null) == null || can(regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$", var.iam_access.api_key.expires_at))
    error_message = "expires_at must be a UTC timestamp YYYY-MM-DDTHH:MM:SSZ."
  }

  validation {
    condition     = try(var.iam_access.api_key.secret_id, null) == null || can(regex("^([a-z]{2}-[a-z]{3}/)?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.iam_access.api_key.secret_id))
    error_message = "secret_id must be a UUID or <region>/<uuid>."
  }

  validation {
    condition     = var.iam_access == null || var.iam_access.api_key == null || var.iam_access.api_key.secret_id != null || var.iam_access.api_key.allow_secret_in_state
    error_message = "An API key without secret_id stores its secret in state: set allow_secret_in_state = true to accept it, or give a Secret Manager secret_id."
  }
}
