# module-contract Specification

## Purpose
Supported tool and provider versions, input and output contract, state and secret handling, tests, CI and documentation of the module.

## Requirements

### Requirement: Supported tool and provider versions
The module SHALL declare `required_version = ">= 1.11.0"` and the provider `scaleway/scaleway` with `version = "~> 2.93"` in `versions.tf`. Both OpenTofu and Terraform SHALL accept the module at that floor; no OpenTofu-only construct is used.

#### Scenario: Older OpenTofu or Terraform
- **WHEN** the module is initialised with OpenTofu or Terraform older than 1.11.0
- **THEN** initialisation fails on the `required_version` constraint

#### Scenario: Provider constraint
- **WHEN** the module is initialised
- **THEN** the `scaleway/scaleway` provider is selected within `~> 2.93`

#### Scenario: Terraform consumer
- **WHEN** the module and each example under `examples/` are initialised with `terraform init -backend=false` and checked with `terraform validate` on Terraform 1.11.0 or later
- **THEN** validation succeeds, exactly as with OpenTofu

### Requirement: No provider or backend configuration
The module SHALL NOT contain a `provider` block, a `backend` block, a `local-exec` provisioner or any CLI call; the caller configures the Scaleway provider (credentials, default region, default project, organization).

#### Scenario: Caller owns the provider
- **WHEN** a caller uses the module
- **THEN** the provider configuration comes from the caller and the module only declares `required_providers`

### Requirement: Inputs and defaults
The module SHALL expose exactly 9 input variables, all optional with a default: `project_id` (`null`), `region` (`null`), `tags` (`[]`), `private_network` (`null`, `object({ pn_id = string })`), `allow_unauthenticated_endpoints` (`false`), `custom_models` (`{}`), `custom_model_secrets` (`{}`, sensitive and ephemeral), `deployments` (`{}`), `iam_access` (`null`). Every variable SHALL have a `description` and a `type` (no `any`).

#### Scenario: No input
- **WHEN** the caller sets no input
- **THEN** the plan contains no resource and the data sources are not read

#### Scenario: Secure defaults
- **WHEN** the caller sets only a deployment with a private network
- **THEN** authentication is on, no public endpoint exists, no IAM object is created and no custom model is created

#### Scenario: Unknown input
- **WHEN** the caller sets an input that is not declared (for example `quantization`)
- **THEN** the configuration is rejected because the variable is not declared

### Requirement: Common input validation
`project_id` SHALL be null or a UUID, `region` SHALL be null or match `^[a-z]{2}-[a-z]{3}$`, `tags` SHALL be a list of `key=value` strings, and `private_network.pn_id` SHALL be a regional ID `<region>/<uuid>` (the one form the provider reads back unchanged, no normalisation needed).

#### Scenario: Invalid project
- **WHEN** `project_id = "default"`
- **THEN** the plan is rejected with "Project ID must be a valid UUID."

#### Scenario: Invalid region
- **WHEN** `region = "Paris"`
- **THEN** the plan is rejected with "Region must look like fr-par."

#### Scenario: Invalid tag
- **WHEN** `tags = ["no-equal-sign"]`
- **THEN** the plan is rejected with "Tags must be key=value strings."

#### Scenario: Private network without region
- **WHEN** `private_network = { pn_id = "11111111-1111-1111-1111-111111111111" }`
- **THEN** the plan is rejected with "private_network.pn_id must be a regional ID <region>/<uuid>, as returned by scaleway_vpc_private_network.id."

### Requirement: Outputs
The module SHALL expose exactly 6 outputs, each with a `description`: `deployments`, `custom_models`, `iam_application_id`, `iam_policy_id`, `iam_api_key_access_key` and `iam_api_key_secret_key` (`sensitive`). The IAM outputs SHALL be `null` when the object does not exist.

#### Scenario: Deployment output shape
- **WHEN** a deployment is planned under the key `api`
- **THEN** `deployments["api"]` has `id`, `name`, `status`, `region`, `model_id`, `model_name`, `node_type`, `size`, `private_endpoint`, `public_endpoint` and `private_ip`

#### Scenario: Endpoint URLs
- **WHEN** a deployment has a private endpoint and no public endpoint
- **THEN** `deployments[key].private_endpoint` is an object with `id` and `url`, and `deployments[key].public_endpoint` is `null`

#### Scenario: No IAM
- **WHEN** `iam_access = null`
- **THEN** the four IAM outputs are `null`

### Requirement: Secret key output
`iam_api_key_secret_key` SHALL be `null` whenever the API key is stored in Secret Manager.

#### Scenario: Secret key never in a plain output
- **WHEN** the module is applied with an API key stored in Secret Manager
- **THEN** `iam_api_key_secret_key` is `null`

### Requirement: What lands in state
The module SHALL keep secrets out of state: the custom model access token is sent through `secret_wo` and is absent from plan and state. The only secret that can reach state is `scaleway_iam_api_key.secret_key`, and only when `iam_access.api_key.allow_secret_in_state = true` without `secret_id` (`DEVIATION(terraform-security)`, documented in `SECURITY.md` and the README).

#### Scenario: Token not in state
- **WHEN** a custom model is created with a token in `custom_model_secrets`
- **THEN** neither the plan nor the state contains the token

### Requirement: Idempotence
A second plan after a successful apply SHALL be empty: the module sends the private network ID in the regional form the provider reads back, omits blocks it does not enable, and sends tags as a list with stable order.

#### Scenario: Second plan
- **WHEN** the complete example is applied and planned again with `-detailed-exitcode`
- **THEN** the exit code is 0

### Requirement: Unit suite in CI
`tests/main.tftest.hcl` SHALL use `mock_provider "scaleway"` and `command = plan` only, and the CI SHALL run `tofu test` on every pull request in the OpenTofu validate job of `ci.yml` and `release.yml` (GitHub Actions); the release job `needs:` SHALL list the validation, test, scan and changelog jobs.

#### Scenario: Unit suite without account
- **WHEN** `tofu test` runs without Scaleway credentials
- **THEN** every run passes using the mock provider

#### Scenario: Tests missing from CI
- **WHEN** the workflow runs the OpenTofu validate job without `tofu test`
- **THEN** the workflow definition is considered non-compliant and the step is added

### Requirement: Integration fixture
`tests/integration/` SHALL hold a root configuration (`main.tf`, `providers.tf`, `source = "../.."`) and `run.sh` that applies it, makes server-side assertions with the `scw` CLI, requires `plan -detailed-exitcode` to exit 0, destroys on every exit path and verifies that no resource with the prefix `tfmod-gen-ai-it` is left. The fixture SHALL NOT create a GPU deployment; it plans one against the live catalog without applying it.

#### Scenario: Failure still destroys
- **WHEN** an assertion of `run.sh` fails after the apply
- **THEN** the trap destroys everything and the run exits non-zero

#### Scenario: Not empty second plan
- **WHEN** the second plan of the fixture shows a change
- **THEN** the run fails and prints the changed attributes without secret values

#### Scenario: Catalog preconditions against the live API
- **WHEN** the fixture plans a catalog deployment without applying it
- **THEN** the plan succeeds with one deployment to add, proving the node type and EULA preconditions against the real catalog

### Requirement: Integration modes and CI job
`run.sh` SHALL run `MODE=owner` with `SCW_ACCESS_KEY`/`SCW_SECRET_KEY` and `MODE=least` with `SCW_ACCESS_KEY_LEAST`/`SCW_SECRET_KEY_LEAST` (printing `SKIPPED` when unset). `mise run test-integration` SHALL run them, and the GitHub workflow `integration.yml` SHALL run them on release tags, pushes to `main`, the weekly schedule and manual dispatch (never on pull requests), skipping with a `SKIPPED` message unless `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` and `SCW_DEFAULT_PROJECT_ID` are set.

#### Scenario: Run without credentials
- **WHEN** the environment secrets are not set
- **THEN** `integration.yml` prints a `SKIPPED` warning and shows the test job as skipped

#### Scenario: Least-privilege credentials absent
- **WHEN** `mise run test-integration` runs without `SCW_ACCESS_KEY_LEAST`
- **THEN** the owner run executes and the output contains `integration[least]: SKIPPED`

### Requirement: Example files and placement
`examples/minimal` and `examples/complete` SHALL each have `versions.tf`, `providers.tf` (the only place, with `tests/integration/providers.tf`, holding a `provider` block), `main.tf` and `outputs.tf`, and SHALL be validated with OpenTofu and Terraform.

#### Scenario: Provider block placement
- **WHEN** the repository is searched for `provider "scaleway"`
- **THEN** it appears only in `examples/*/providers.tf` and `tests/integration/providers.tf`

### Requirement: Example applied before release
`examples/complete` SHALL be applied before a release by `run.sh` with `MODE=complete`: apply, deployment `ready`, an authenticated smoke call that succeeds, the same call without a key refused, empty second plan, destroy and leftovers check, with at most one GPU deployment lifecycle per run.

#### Scenario: Unauthenticated call refused
- **WHEN** the smoke test calls the public endpoint of the example without an API key
- **THEN** the response status is 401 or 403

#### Scenario: Authenticated call
- **WHEN** the smoke test calls `/v1/embeddings` with the application API key read from Secret Manager
- **THEN** the response status is 200 and it contains a vector

### Requirement: Compatibility table
The README SHALL contain a compatibility table that records, for each of the fixture (`owner`, `least`) and `examples/complete`, whether it was applied, on which provider, OpenTofu and Terraform versions and on which date, and states that Terraform validates but does not apply.

#### Scenario: Release
- **WHEN** a release is prepared
- **THEN** the table names the applied suites with provider, OpenTofu and Terraform versions and date

### Requirement: Testing and security documentation
`TESTING.md` SHALL describe the unit suite, the integration fixture, the example run, how to pass credentials (command-scoped, never in a file) and the costs; `SECURITY.md` SHALL list the least-privilege permission sets of the module and of the `least` run.

#### Scenario: Reader runs the tests
- **WHEN** a maintainer follows `TESTING.md`
- **THEN** the commands, required variables, expected cost and leftover cleanup are stated

### Requirement: Secrets in tests
`run.sh` SHALL prove that a secret is absent from state and plan with a random sentinel searched in `tofu show -json <planfile>`, `tofu state pull` and the plan file using `grep -qF -f <(printf '%s' ...)` with tracing off, and SHALL pass credentials to `curl` through `--config -` on stdin, never in an argument list or a log.

#### Scenario: Secret in state
- **WHEN** the API key secret read from Secret Manager is found in the state or plan output
- **THEN** the run fails without printing the value

### Requirement: Safe cleanup
`run.sh` SHALL install `trap cleanup EXIT INT TERM`, name every resource `tfmod-gen-ai-it-<RUN_SUFFIX or epoch>`, fail when the destroy fails while printing the leftovers, and only LIST leftovers by prefix, never delete by prefix.

#### Scenario: Interrupted run
- **WHEN** `run.sh` receives SIGINT or SIGTERM
- **THEN** the trap destroys what was applied and the run exits non-zero

#### Scenario: Failed destroy
- **WHEN** the destroy fails
- **THEN** the run exits non-zero and prints the `scw` listing of the remaining resources with the prefix, without deleting them

### Requirement: CI validation jobs
`.github/workflows/ci.yml` SHALL call the shared workflow `module-ci.yml` of `tf-scaleway-modules/.github`, which defines the jobs `validate-opentofu` (init, validate, fmt check and `tofu test`, on the OpenTofu version pinned in `mise.toml`), `validate-terraform` (root and every example), `validate-examples`, `validate-tflint` and `security-trivy` (`trivy config` with `.trivyignore.yaml` and `trivy fs`, the version pinned exactly in `mise.toml`).

#### Scenario: Trivy finding
- **WHEN** trivy reports a MEDIUM or higher finding
- **THEN** the job fails unless `.trivyignore.yaml` lists it with a reason

### Requirement: Release chain and GitHub mirror
`.github/workflows/release.yml` SHALL call the shared workflow `module-release.yml`, whose `create-release` job needs the same checks as `ci.yml` and `verify-changelog`. GitHub is the source of truth; a workflow pushes `main` and the `v*` tags to the read-only GitLab backup mirror.

#### Scenario: Release without a check
- **WHEN** `create-release` lacks one of those jobs in `needs:`
- **THEN** the workflow definition is considered non-compliant

### Requirement: Security documentation
`SECURITY.md` SHALL describe this module only: the write-only custom model token, the API key held in Secret Manager versus the `allow_secret_in_state` deviation, endpoint and authentication exposure, the least-privilege permission sets, and the fact that `iam_access` needs organization-scoped IAM rights (close to administrator) and belongs in a separately gated stack.

#### Scenario: Reader assesses exposure
- **WHEN** a reviewer reads `SECURITY.md`
- **THEN** it states what lands in state, which endpoints can be public, how authentication is enforced, and which rights each mode needs
