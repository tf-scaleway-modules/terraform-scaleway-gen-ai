# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              OUTPUTS                                         ║
# ║                                                                              ║
# ║  Deployments, custom models and IAM identifiers.                             ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

output "deployments" {
  description = "Deployments keyed like the `deployments` input: `id`, `name`, `status`, `region`, `model_id`, `model_name`, `node_type`, `size`, `private_endpoint` and `public_endpoint` (objects with `id` and `url`, or `null`), and `private_ip` (list of addresses)."
  value = {
    for k, d in scaleway_inference_deployment.this : k => {
      id         = d.id
      name       = d.name
      status     = d.status
      region     = d.region
      model_id   = d.model_id
      model_name = d.model_name
      node_type  = d.node_type
      size       = d.size
      private_endpoint = length(d.private_endpoint) == 0 ? null : {
        id  = d.private_endpoint[0].id
        url = d.private_endpoint[0].url
      }
      public_endpoint = length(d.public_endpoint) == 0 ? null : {
        id  = d.public_endpoint[0].id
        url = d.public_endpoint[0].url
      }
      private_ip = [for ip in d.private_ip : ip.address]
    }
  }
}

output "custom_models" {
  description = "Custom models keyed like the `custom_models` input: `id` (regional ID, it carries the region), `name`, `status` and `has_eula`."
  value = {
    for k, m in scaleway_inference_model.this : k => {
      id       = m.id
      name     = m.name
      status   = m.status
      has_eula = m.has_eula
    }
  }
}

output "iam_application_id" {
  description = "ID of the IAM application, or `null` when `iam_access` is not set."
  value       = try(scaleway_iam_application.this["this"].id, null)
}

output "iam_policy_id" {
  description = "ID of the IAM policy, or `null` when `iam_access` is not set."
  value       = try(scaleway_iam_policy.this["this"].id, null)
}

output "iam_api_key_access_key" {
  description = "Access key of the IAM API key, or `null` when there is no key. The secret key is in the Secret Manager secret `iam_access.api_key.secret_id`."
  value       = try(scaleway_iam_api_key.this["this"].access_key, null)
}

output "iam_api_key_secret_key" {
  description = "Secret key of the IAM API key, only when it was created without `secret_id` (`allow_secret_in_state`); `null` otherwise."
  value       = try(var.iam_access.api_key.secret_id, null) != null ? null : try(scaleway_iam_api_key.this["this"].secret_key, null)
  sensitive   = true
}
