output "private_endpoint" {
  description = "Private endpoint of the deployment (reachable from the Private Network only)."
  value       = module.gen_ai.deployments["embeddings"].private_endpoint
}
