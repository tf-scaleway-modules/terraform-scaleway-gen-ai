# Security

## Reporting a vulnerability

Do not open a public issue. Report it privately through
[GitHub private vulnerability reporting](https://github.com/tf-scaleway-modules/terraform-scaleway-gen-ai/security/advisories/new).
See the [organization security policy](https://github.com/tf-scaleway-modules/.github/blob/main/SECURITY.md)
for scope and response times.

## What lands in state

| Item | In state | In plan file | Mitigation |
|------|----------|--------------|------------|
| `custom_model_secrets` (Hugging Face or other model access token) | No (write-only `secret_wo`) | No (ephemeral input) | Bump `custom_models[*].secret_version` to rotate; the model is replaced |
| IAM API key secret key, with `iam_access.api_key.secret_id` (default path) | No: the provider writes it to your Secret Manager secret and does not set `secret_key` | No | Restrict read access to that secret; rotate by replacing the key |
| IAM API key secret key, without `secret_id` (`allow_secret_in_state = true`) | **Yes** (`scaleway_iam_api_key.secret_key`, sensitive) | Yes | `DEVIATION(terraform-security)`: `scaleway_iam_api_key` has no write-only argument; prefer `secret_id`; encrypted remote state with restricted access; short `expires_at` |
| Deployment, model, IAM identifiers, endpoint URLs, private IPs, access key (not the secret key) | Yes | Yes | Not secret |

A saved plan file must be treated as a secret: the Scaleway provider (SDKv2 shim) is reported to keep write-only values in its private planned data inside plan files, while state and `show -json` stay clean. `run.sh` unpacks a plan of a custom model with a random token and searches it (not found on OpenTofu 1.13.10 and Terraform 1.17.2), but never persist or upload plan files.

State must be stored encrypted with restricted access. `*.tfstate*`, `*.tfvars` and plan files must never be committed.
`tests/integration/run.sh` proves the Secret Manager path: the real secret key is searched in the state file, the plan file output and the plan JSON.

## Endpoint and authentication exposure

- Every deployment has a private endpoint on a Private Network when `private_network` is set. A **public endpoint is an explicit opt-in** per deployment (`public_endpoint = true`) and raises the `public_endpoints` plan-time warning. A deployment with neither is rejected.
- **Authentication is on** for every endpoint (an IAM API key of the project is required). Disabling it needs `disable_auth = true` on the deployment **and** `allow_unauthenticated_endpoints = true` on the module, and is rejected on any deployment with a public endpoint (an unauthenticated endpoint is never public); it raises the `unauthenticated_endpoints` warning.
- The provider never sends endpoint or `accept_eula` changes to the API for an existing deployment. The module therefore **replaces the deployment** when a public endpoint is removed, the network changes or authentication is re-enabled (`terraform_data` + `replace_triggered_by`), so a security tightening cannot be silently ignored. Replacement costs GPU re-provisioning time and gives a new endpoint URL.
- A deployment bills per hour while it exists, whether or not it receives traffic.

## IAM access (`iam_access`, off by default)

- Creates one IAM application and one policy scoped to **one project** (never the organization). Default permission set `GenerativeApisModelAccess` (query models and deployments); `GenerativeApisFullAccess` is accepted but raises the `full_access_permissions` warning. The legacy `InferenceReadOnly`/`InferenceFullAccess` sets are rejected (being retired by Scaleway).
- An API key should always set `expires_at` (the `api_key_expiry` check warns otherwise) and `secret_id` (the key goes to Secret Manager, not to state).
- **Creating IAM objects needs organization-scoped IAM rights** (`IAMApplicationManager` and `IAMPolicyManager`), which is close to an administrator. Keep `iam_access` out of the stack that deploys GPUs with project-scoped keys: apply it from a separate, gated stack and pass the resulting `secret_id` consumers need.

## Least-privilege permission sets of the Terraform principal

Verified with `scw iam permission-set list` (names current in November 2026; the integration run confirms them):

| Use | Permission sets | Scope |
|-----|-----------------|-------|
| Deployments and custom models | `GenerativeApisFullAccess` | project |
| Private endpoint on a Private Network | `PrivateNetworksReadOnly` (or `PrivateNetworksFullAccess` if the same principal creates the network) | project |
| `iam_access` | `IAMApplicationManager`, `IAMPolicyManager` | organization |
| API key written to Secret Manager | `SecretManagerSecretWrite` (the secret exists; `SecretManagerSecretCreate` is only for the test fixtures) | project |
| `tests/integration` `MODE=least` (no IAM) | the first two rows, plus `VPCFullAccess` and `SecretManagerFullAccess` (the fixture creates the network and the secret) | project |

The calling key of the endpoints (the module's API key) needs only `GenerativeApisModelAccess` on the project.

## Tests

`tests/integration/run.sh` keeps credentials out of argument lists and logs (`curl --config -` on stdin), destroys on every exit path (also on SIGINT and SIGTERM), names every resource `tfmod-gen-ai-it-<suffix>`, and only lists leftovers by prefix. See [`TESTING.md`](TESTING.md).

## CI credentials

The `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` and `SCW_DEFAULT_PROJECT_ID` environment secrets of the `scaleway-sandbox` GitHub environment (`.github/workflows/integration.yml`) must be restricted to the `main` branch and `v*` tags and never exposed to pull requests; the optional `SCW_ACCESS_KEY_LEAST`/`SCW_SECRET_KEY_LEAST` follow the same rule. Use a dedicated sandbox project, never a production one.

## Reporting

Report a vulnerability privately to the maintainers of the repository; do not open a public issue.
