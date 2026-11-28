# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              VERSION CONSTRAINTS                             ║
# ║                                                                              ║
# ║  Terraform/OpenTofu and provider version requirements.                       ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

terraform {
  required_version = ">= 1.11.0" # OpenTofu/Terraform 1.11+ (write-only arguments)

  required_providers {
    scaleway = {
      source = "scaleway/scaleway"
      # 2.88.0 is the lowest version with every argument used (iam_api_key.secret_id);
      # 2.93 is the version the module is verified and tested on.
      version = "~> 2.93"
    }
  }
}
