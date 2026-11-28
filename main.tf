# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              MAIN RESOURCES                                  ║
# ║                                                                              ║
# ║  Custom models, deployments and the optional IAM access.                     ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ==============================================================================
# Custom models
# ==============================================================================

resource "scaleway_inference_model" "this" {
  for_each = var.custom_models

  name       = coalesce(each.value.name, each.key)
  url        = each.value.url
  region     = var.region
  project_id = var.project_id

  # Write-only token: never stored in state or plan.
  secret_wo         = try(var.custom_model_secrets[each.key], null)
  secret_wo_version = each.value.secret_version

  timeouts {
    create = "60m"
    delete = "30m"
  }

  lifecycle {
    precondition {
      condition     = (each.value.secret_version == null) == !contains(keys(var.custom_model_secrets), each.key)
      error_message = "A custom model token and its secret_version must be set together."
    }
  }
}

# ==============================================================================
# Deployments
# ==============================================================================

# The provider updates only name, tags, min_size and max_size in place: it never
# sends an endpoint or accept_eula change to the API. This holder makes every
# such change replace the deployment, so closing an endpoint or re-enabling
# authentication takes effect instead of being silently ignored (fail closed).
resource "terraform_data" "endpoint" {
  for_each = var.deployments

  input = {
    public_endpoint = each.value.public_endpoint
    pn_id           = try(local.private_networks[each.key].pn_id, null)
    disable_auth    = each.value.disable_auth
    accept_eula     = each.value.accept_eula
  }
}

resource "scaleway_inference_deployment" "this" {
  for_each = var.deployments

  name        = coalesce(each.value.name, each.key)
  node_type   = each.value.node_type
  model_id    = local.model_ids[each.key]
  accept_eula = each.value.accept_eula
  min_size    = each.value.min_size
  max_size    = each.value.max_size
  tags        = local.deployment_tags[each.key]
  region      = var.region
  project_id  = var.project_id

  dynamic "private_endpoint" {
    for_each = local.private_networks[each.key] == null ? [] : [local.private_networks[each.key]]

    content {
      private_network_id = private_endpoint.value.pn_id
      disable_auth       = each.value.disable_auth
    }
  }

  # Public exposure is an explicit opt-in; the block is omitted otherwise.
  dynamic "public_endpoint" {
    for_each = each.value.public_endpoint ? [1] : []

    content {
      is_enabled   = true
      disable_auth = each.value.disable_auth
    }
  }

  timeouts {
    create = "60m"
    update = "30m"
    delete = "30m"
  }

  lifecycle {
    replace_triggered_by = [terraform_data.endpoint[each.key]]

    # The provider reads tags back as an empty list (deployment.go, Read: the []string
    # of the API goes through expandStringSlice, which only accepts []any), so any tag
    # would show a diff on every plan. Tags are sent at creation and ignored afterwards.
    ignore_changes = [tags]

    # An unauthenticated endpoint must never be reachable from the internet.
    precondition {
      condition     = !(each.value.disable_auth && each.value.public_endpoint)
      error_message = "Authentication can only be disabled on a private-only deployment: remove public_endpoint or disable_auth."
    }

    precondition {
      condition     = local.private_networks[each.key] != null || each.value.public_endpoint
      error_message = "Deployment needs an endpoint: attach a private network (private_network) or set public_endpoint = true."
    }

    precondition {
      condition = each.value.model == null || anytrue([
        for n in data.scaleway_inference_model.catalog[each.value.model].nodes_support :
        n.node_type_name == each.value.node_type && anytrue([for q in n.quantization : q.allowed])
      ])
      error_message = "node_type does not support this model with an allowed quantization."
    }

    # The catalog data source reads the provider region (it has no region argument).
    precondition {
      condition     = each.value.model == null || var.region == null || data.scaleway_inference_model.catalog[each.value.model].region == var.region
      error_message = "region differs from the region of the provider configuration, which the catalog model lookup uses: align them."
    }

    precondition {
      condition     = each.value.model == null || !data.scaleway_inference_model.catalog[each.value.model].has_eula || each.value.accept_eula
      error_message = "This model requires an end-user licence agreement: set accept_eula = true after reading it."
    }
  }
}

# ==============================================================================
# IAM access (optional)
# ==============================================================================

resource "scaleway_iam_application" "this" {
  for_each = local.iam

  name        = each.value.name
  description = each.value.description
  tags        = var.tags
}

resource "scaleway_iam_policy" "this" {
  for_each = local.iam

  name           = each.value.name
  description    = each.value.description
  tags           = var.tags
  application_id = scaleway_iam_application.this[each.key].id

  # One project, never the organization.
  rule {
    project_ids          = [var.project_id]
    permission_set_names = each.value.permission_sets
  }
}

resource "scaleway_iam_api_key" "this" {
  for_each = local.iam_api_key

  application_id = scaleway_iam_application.this["this"].id
  description    = each.value.description
  expires_at     = each.value.expires_at

  # Default project of the key (Object Storage); the policy is scoped to the same project.
  default_project_id = var.project_id

  # With secret_id the provider writes the secret key to Secret Manager and does
  # not store it in state (provider source v2.93.0, iam/api_key.go).
  # DEVIATION(terraform-security): without secret_id, secret_key lands in state
  # (sensitive); iam_api_key has no write-only argument. Opt-in through
  # iam_access.api_key.allow_secret_in_state.
  secret_id = each.value.secret_id
}
