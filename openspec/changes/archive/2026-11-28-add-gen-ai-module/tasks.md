# Tasks

Standards: `terraform-versioning`, `terraform-providers`, `terraform-variables`, `terraform-outputs`, `terraform-security`, `terraform-testing`, `terraform-code-style`, `terraform-module-structure`, `quality-*`. Fetch `terraform-code-style`, `terraform-variables` and `terraform-outputs` before editing HCL. Commands run through `mise exec --`. Phase B stops before any real apply; group 7 (real account, billed) needs the user's go-ahead, at most two GPU deployment lifecycles in total (design D8).

## 1. Scaffold and provider floor

- [x] 1.1 `versions.tf` (`required_version >= 1.11.0`, `scaleway/scaleway ~> 2.93`), empty-input `variables.tf` skeleton, `.terraform.lock.hcl` kept out of the repo tree before docs generation; verify `tofu init -backend=false && tofu validate` and `terraform init -backend=false && terraform validate` pass.

## 2. Custom models

- [x] 2.1 `variables.tf`: `project_id`, `region`, `tags`, `custom_models`, `custom_model_secrets` (`sensitive`, `ephemeral`) with the validations and messages of the `module-contract` and `custom-models` specs; `main.tf`: `scaleway_inference_model.this` (`for_each`, `secret_wo`, `secret_wo_version`, timeout `60m`, precondition token/version together); `outputs.tf`: `custom_models`. Verify `tofu validate`.
- [x] 2.2 `tests/main.tftest.hcl` (`mock_provider "scaleway"`): plan for a public and a gated model; one `expect_failures` run per validation (https URL, name, `secret_version = 0`, token for unknown key, empty token) and for the precondition (token without version, version without token). Verify `tofu test` passes.

## 3. Deployments

- [x] 3.1 `variables.tf`: `private_network` (`object({ pn_id = string })`, regional-ID validation), `allow_unauthenticated_endpoints`, `deployments` with every validation of the `inference-deployments` spec; `data.tf`: `data.scaleway_inference_model.catalog` (`for_each` over `toset` of non-null `model`); `locals.tf`: resolved private network, merged tags, model id; `main.tf`: `scaleway_inference_deployment.this` with dynamic `private_endpoint`/`public_endpoint` blocks, preconditions (node type allowed for the catalog model, EULA), timeouts; `outputs.tf`: `deployments`. Verify `tofu validate` and `tflint --recursive`.
- [x] 3.2 `checks.tf`: `public_endpoints`, `unauthenticated_endpoints`, `deployments_ready`. Verify `tofu validate`.
- [x] 3.3 Tests: plans for catalog model (use `override_data` for `nodes_support`/`has_eula`), custom model, private, hybrid, public-only, entry network overriding the module network, `disable_auth` with the opt-out; `expect_failures` runs for each validation (name, `node_type`, model name, both/neither model sources, unknown custom model, sizes, regional network ID, no endpoint, `disable_auth` without opt-out) and both preconditions; a run per check (`public_endpoints`, `unauthenticated_endpoints`, `deployments_ready` with an overridden `status`). Verify `tofu test` passes.

## 4. IAM access

- [x] 4.1 `variables.tf`: `iam_access` with all validations of the `iam-access` spec (name, allow-listed permission sets, `project_id` required, `expires_at`, `secret_id`, `allow_secret_in_state`); `main.tf`: `scaleway_iam_application.this`, `scaleway_iam_policy.this`, `scaleway_iam_api_key.this` (with the `# DEVIATION(terraform-security)` comment on the in-state path); `outputs.tf`: the four IAM outputs (`iam_api_key_secret_key` sensitive, `null` with `secret_id`). Verify `tofu validate`.
- [x] 4.2 Tests: IAM off; default identity; key with `secret_id` (secret output `null`); key with `allow_secret_in_state`; `expect_failures` runs for project required, permission sets (disallowed, empty), name, `secret_id`, `expires_at`, key without opt-in. Verify `tofu test` passes.

## 5. Examples, integration fixture, CI

- [x] 5.1 `examples/minimal` (one catalog model on a Private Network from `scaleway_vpc` + `scaleway_vpc_private_network`) and `examples/complete` (hybrid deployment of `qwen/qwen3-embedding-8b:bf16` on `L4`, custom model registration with the optional ephemeral token variable, `iam_access` with an API key written to a Secret Manager secret; names with prefix `tfmod-gen-ai-it`, tags `purpose=module-test`, `accept_eula` from a variable defaulting to `false`); each with `versions.tf`, `providers.tf` (the only provider blocks), `main.tf`, `outputs.tf`. Verify `tofu init -backend=false && tofu validate` and the same with `terraform` in both, and `grep -rn 'provider "scaleway"'` lists only `providers.tf` files.
- [x] 5.2 `tests/integration/` (`main.tf`, `providers.tf`, `variables.tf`, `outputs.tf`, `run.sh` with `MODE=owner|least|complete`, `set -euo pipefail`, destroy trap, plan-only catalog deployment, assertions, empty second plan, leftovers by prefix). Verify `shellcheck`/`shfmt` pass through `pre-commit run -a`, `bash -n tests/integration/run.sh`, and `tofu init -backend=false && tofu validate` in the fixture directory.
- [x] 5.3 CI and tasks: `.gitlab/integration.yml` (job `test:integration:scaleway`, `when: never` without the three variables, release tags and schedules, `resource_group: scaleway-sandbox`, `tofu` and `scw` installed with checksum verification) included from `.gitlab-ci.yml`; `.gitlab/release.yml` aligned with the reference (`tofu test` in `validate:opentofu` on the minimum and pinned OpenTofu versions, `validate:examples`, `security:trivy`, release `needs:` extended with them and `test:integration:scaleway`); the same `tofu test` step in `.github/workflows/ci.yml` and `release.yml` and in the release `needs:`; `mise.toml` tasks `test`, `test-integration`, `test-examples`. Verify with `yamllint`/`pre-commit run -a`, and `mise tasks` lists the three tasks.
- [x] 5.4 `README.md` structured like `scaleway-rdb` (features, usage with basic, complete and conditional examples, security model, what lands in state, billing warning, endpoint/EULA replacement caveat, IAM deviation, known limitations, compatibility table with applied suites/provider/OpenTofu/Terraform/date left to the real run, terraform-docs block, upgrade notes: initial release); `TESTING.md` (unit suite, fixture, example run, credentials, cost, cleanup); `SECURITY.md` rewritten for this module (the kit copy still describes RDB: state table, network exposure, least-privilege permission sets of the module and of the `least` run). Move the lock file aside before regeneration; verify `pre-commit run -a` regenerates the README with `~> 2.93`.

## 5b. Review adoptions

- [x] 5b.1 `main.tf`: `terraform_data.endpoint` + `replace_triggered_by` (design D2); `checks.tf`: `api_key_expiry`, `full_access_permissions`; unit tests for the holder input, both checks and the no-endpoint precondition. Verify `tofu test` passes.
- [x] 5b.2 Kit identical to the family kit `scaleway-redis` (`validate:examples`, `security:trivy`, `.trivyignore.yaml`, `mise.toml` pins incl. trivy/shellcheck/scaleway, `mise run scan`, pre-commit hooks) and GitHub workflow mirror. Verify `trivy config .`, `trivy fs .` and `pre-commit run -a` pass.
- [x] 5b.3 `run.sh` S1-S6 behaviours (sentinel greps, trap EXIT INT TERM, suffix, listing-only leftovers, secrets via stdin) and the plan-only `replace_triggered_by` proof. Verify `bash -n`, `shellcheck`.

## 6. Verify (no real account)

- [x] 6.1 `tofu fmt -recursive`, `tofu init -backend=false && tofu validate`, `terraform init -backend=false && terraform validate`, `tflint --recursive`, `tofu test`, `pre-commit run -a`, `mise run spec-validate`: all pass, output reported as-is.

## 7. Real-account tests (billed, user go-ahead required, region fr-par, credentials from `mise.local.toml`, never printed)

- [x] 7.1 Fixture: `MODE=owner tests/integration/run.sh` (and `MODE=least` when the least-privilege keys exist, otherwise report SKIPPED): apply, assertions, plan-only catalog deployment resolves against the live catalog, empty second plan, destroy, zero leftovers with prefix `tfmod-gen-ai-it`. No GPU; cost a few cents. Record the result in the README compatibility table.
- [x] 7.2 Example: `MODE=complete tests/integration/run.sh` on `examples/complete`: apply, deployment `ready`, `POST /v1/embeddings` with the application API key returns 200 and a vector, the same call without key returns 401/403, `plan -detailed-exitcode` exits 0, destroy always, `scw` listings show nothing named `tfmod-gen-ai-it*`. One GPU lifecycle (L4 about 0.93 EUR/h, 40-90 min, 0.7-1.4 EUR); at most one retry (two lifecycles in total for the whole change). Record provider, OpenTofu, Terraform versions and date in the README table; report skipped steps as skipped.
- [x] 7.3 Commit subject that reads as the CHANGELOG line: `Create Scaleway Managed Inference deployments with authenticated private endpoints, custom models with a write-only token and optional project-scoped IAM access`; body lists inputs, outputs, deviation; first tag `v1.0.0` (release: `mise run changelog`).

## Workflow follow-up

- Archive the change after review and the real test (`/openspec-archive-change`), which creates `openspec/specs/{module-contract,inference-deployments,custom-models,iam-access}`.
