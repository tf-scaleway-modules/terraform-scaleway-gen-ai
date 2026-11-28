output "secret_id" {
  description = "Secret Manager secret holding the API key, or null without IAM."
  value       = one(scaleway_secret.api_key[*].id)
}

output "iam_application_id" {
  description = "IAM application of the fixture."
  value       = module.gen_ai.iam_application_id
}

output "iam_policy_id" {
  description = "IAM policy of the fixture."
  value       = module.gen_ai.iam_policy_id
}

output "iam_api_key_access_key" {
  description = "Access key of the API key."
  value       = module.gen_ai.iam_api_key_access_key
}
