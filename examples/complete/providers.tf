# Credentials and organization come from the environment (SCW_ACCESS_KEY,
# SCW_SECRET_KEY, SCW_DEFAULT_ORGANIZATION_ID); the project is the variable below.
provider "scaleway" {
  region     = "fr-par"
  project_id = var.project_id
}
