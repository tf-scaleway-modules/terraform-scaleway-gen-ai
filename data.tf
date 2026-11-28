# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              DATA SOURCES                                    ║
# ║                                                                              ║
# ║  Scaleway catalog models, one read per distinct name.                        ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# The catalog belongs to Scaleway, so no project_id is passed. The data source
# has no configurable region (schema v2.93.0): it reads the region of the provider
# configuration, which a precondition of the deployment compares with var.region.
data "scaleway_inference_model" "catalog" {
  for_each = local.catalog_models

  name = each.value
}
