output "deployments" {
  description = "Deployments with their endpoints and status."
  value       = module.gen_ai.deployments
}

output "custom_models" {
  description = "Custom models, if any."
  value       = module.gen_ai.custom_models
}

output "api_key_secret_id" {
  description = "Secret Manager secret holding the secret key of the API key."
  value       = scaleway_secret.api_key.id
}

output "iam_api_key_access_key" {
  description = "Access key of the API key (its secret key is in the Secret Manager secret)."
  value       = module.gen_ai.iam_api_key_access_key
}
