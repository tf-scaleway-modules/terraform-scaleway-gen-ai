# Credentials, organization and project come from the environment set by run.sh.
provider "scaleway" {
  region     = "fr-par"
  project_id = var.project_id
}
