# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              LOCAL VALUES                                    ║
# ║                                                                              ║
# ║  Resolved network, tags and model ids of the deployments.                    ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

locals {
  catalog_models = toset([for d in var.deployments : d.model if d.model != null])

  # Private Network of each deployment: its own, else the module-wide one, else null.
  private_networks = {
    for k, d in var.deployments : k => d.private_network != null ? d.private_network : var.private_network
  }

  deployment_tags = {
    for k, d in var.deployments : k => distinct(concat(var.tags, d.tags))
  }

  model_ids = {
    for k, d in var.deployments : k => (
      d.model != null ? data.scaleway_inference_model.catalog[d.model].id : scaleway_inference_model.this[d.custom_model].id
    )
  }

  # Singletons: a one-entry map when the optional object is set.
  iam         = var.iam_access == null ? {} : { this = var.iam_access }
  iam_api_key = var.iam_access != null && var.iam_access.api_key != null ? { this = var.iam_access.api_key } : {}
}
