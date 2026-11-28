# Proposal

## Why

Teams that run models on Scaleway Generative APIs - Dedicated Deployment (Managed Inference) repeat the same
hand-written `scaleway_inference_deployment` blocks and, in practice, leave the endpoint public, switch
authentication off to "make it work", or hand out project-wide API keys. This repository holds only the GitLab
"Initial commit"; there is no module yet. The module gives one reviewed, secure-by-default way to run catalog or
custom models, with private-network access, authentication on, secrets kept out of state and an optional, least
privilege IAM identity for the consumers of the endpoints. Provider 2.93.0 (2026-11-20) is current.

## What Changes

Initial release, **semver major v1.0.0** (`terraform-versioning`: first tag of the module, no previous contract).
Everything below is new; nothing is removed or renamed.

- **Deployments**: input `deployments` (map) creates one `scaleway_inference_deployment` per entry from a Scaleway
  catalog model (looked up by exact name with the `scaleway_inference_model` data source) or from a custom model
  created by this module. Arguments: `node_type`, `min_size`, `max_size`, `accept_eula`, tags, one private endpoint on
  a Private Network (default path) and an opt-in public endpoint. Authentication is always on unless the caller sets
  `allow_unauthenticated_endpoints = true` **and** `disable_auth = true` on the deployment.
- **Custom models**: input `custom_models` (map) creates `scaleway_inference_model` from an HTTPS URL (for example
  Hugging Face). The access token is the ephemeral, sensitive input `custom_model_secrets` sent through
  `secret_wo` + `secret_wo_version`; it never reaches state or plan.
- **Optional IAM access** (off by default, input `iam_access = null`): `scaleway_iam_application` and a
  `scaleway_iam_policy` granting a least-privilege permission set (`GenerativeApisModelAccess` by default) on the
  project only; optionally a `scaleway_iam_api_key`. By default the secret key is written to a caller-owned Secret
  Manager secret (`secret_id`, provider 2.88.0) and is **not** in state; storing it in state needs an explicit
  `allow_secret_in_state = true` and is a documented `DEVIATION(terraform-security)`.
- Plan-time guards (validations, preconditions on the deployment) and warnings (check blocks), unit tests with a mock
  provider (also run in CI), an integration fixture `tests/integration` with `run.sh` (GPU-free, run in CI on tags and schedules),
  `examples/minimal`, `examples/complete` (the one GPU run, manual), README with the compatibility table, `TESTING.md`.
- Inputs (9): `project_id`, `region`, `tags`, `private_network` (`object({ pn_id = string })`), `allow_unauthenticated_endpoints`,
  `custom_models`, `custom_model_secrets`, `deployments`, `iam_access`. Outputs (6): `deployments`, `custom_models`,
  `iam_application_id`, `iam_policy_id`, `iam_api_key_access_key`, `iam_api_key_secret_key`.
- Provider floor `scaleway/scaleway ~> 2.93` (latest; the module needs >= 2.88.0 for `iam_api_key.secret_id`; no reason
  to look backwards). OpenTofu/Terraform `>= 1.11.0` (write-only arguments, ephemeral variables).

State (`terraform-security`): no secret by default. Hugging Face token: write-only, absent from state and plan.
IAM API key: with `secret_id` the secret key is stored in Secret Manager, not in state; without it
(`allow_secret_in_state = true`) the `secret_key` is in state (sensitive output, **DEVIATION**). Deployment, model and
IAM objects hold identifiers and URLs only.

Not in scope (deferred, see design): Generative APIs serverless (no resource exists), `quantization` argument (not
documented in 2.93.0), IAM groups/users, Private Network or Secret creation (the caller owns them), custom
policy conditions.

## Capabilities

### New Capabilities
- `module-contract`: tool/provider versions, inputs and outputs, defaults, no provider/backend, secrets and state.
- `inference-deployments`: catalog or custom model deployments, endpoints, authentication, sizing, guards, checks.
- `custom-models`: models created from a URL, write-only access token.
- `iam-access`: optional application, policy and API key with least-privilege permission sets.

### Modified Capabilities
None (no specs exist yet).

## Impact

New files: `versions.tf`, `variables.tf`, `main.tf`, `data.tf`, `locals.tf`, `checks.tf`, `outputs.tf`,
`tests/main.tftest.hcl`, `tests/integration/`, `.gitlab/integration.yml`, `.gitlab/release.yml` (test, examples and scan jobs), GitHub workflows, `mise.toml` tasks, `examples/minimal`, `examples/complete` (each with `providers.tf`), `README.md`, `TESTING.md`, `SECURITY.md` (state and least-privilege permission sets).
Consumers need provider >= 2.93.0. Cost warning for users: a deployment bills per hour while it exists, whether or not
it receives traffic; the smallest node type is `L4` (about 0.93 EUR/h).
Standards applied: `terraform-versioning`, `terraform-providers`, `terraform-variables`, `terraform-outputs`,
`terraform-security`, `terraform-testing`, `terraform-state`, `terraform-module-structure`, `quality-simplicity`,
`quality-efficiency`, `quality-security`, `quality-production-readiness`.
