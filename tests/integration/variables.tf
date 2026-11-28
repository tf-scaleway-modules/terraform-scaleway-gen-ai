variable "project_id" {
  description = "Sandbox project."
  type        = string
}

variable "name" {
  description = "Run name `tfmod-gen-ai-it-<suffix>`; every resource name starts with it."
  type        = string
}

variable "expires_at" {
  description = "Expiry of the IAM API key (UTC)."
  type        = string
}

variable "iam" {
  description = "Creates the IAM application, policy and API key (needs organization-scoped IAM rights: owner mode only)."
  type        = bool
  default     = true
}

variable "deployment" {
  description = "Adds a catalog deployment. run.sh only PLANS it (reads the live catalog, no GPU is created)."
  type        = bool
  default     = false
}

variable "custom_model_url" {
  description = "Adds a custom model. run.sh only PLANS it, to prove the token stays out of the plan."
  type        = string
  default     = null
}

variable "custom_model_token" {
  description = "Random sentinel token of the plan-only custom model."
  type        = string
  default     = null
  sensitive   = true
  ephemeral   = true
}
