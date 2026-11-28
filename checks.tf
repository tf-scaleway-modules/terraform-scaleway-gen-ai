# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              PLAN-TIME CHECKS                                ║
# ║                                                                              ║
# ║  Warnings for legal but risky configurations. They never block the plan.     ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

check "public_endpoints" {
  assert {
    condition     = length([for d in var.deployments : d if d.public_endpoint]) == 0
    error_message = "Public endpoint enabled on: ${join(", ", [for k, d in var.deployments : k if d.public_endpoint])}. It is reachable from the internet (authentication stays on unless disabled)."
  }
}

check "unauthenticated_endpoints" {
  assert {
    condition     = length([for d in var.deployments : d if d.disable_auth]) == 0
    error_message = "Unauthenticated requests are accepted by: ${join(", ", [for k, d in var.deployments : k if d.disable_auth])}."
  }
}

check "deployments_ready" {
  assert {
    condition     = alltrue([for d in scaleway_inference_deployment.this : d.status == "ready"])
    error_message = "Not ready: ${join(", ", [for k, d in scaleway_inference_deployment.this : k if d.status != "ready"])}."
  }
}

check "api_key_expiry" {
  assert {
    condition     = try(var.iam_access.api_key.expires_at, "none") != null
    error_message = "The API key never expires: set expires_at and rotate it."
  }
}

check "full_access_permissions" {
  assert {
    condition     = !contains(try(var.iam_access.permission_sets, []), "GenerativeApisFullAccess")
    error_message = "GenerativeApisFullAccess lets the key manage deployments, not only query them: prefer GenerativeApisModelAccess."
  }
}
