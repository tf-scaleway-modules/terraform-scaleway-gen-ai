# Design

## Context

Greenfield module `scaleway-gen-ai` (reference architecture: `scaleway-rdb`). Facts below were read in the provider
docs and Go source at tag `v2.93.0` (`docs/resources/inference_deployment.md`, `inference_model.md`,
`docs/data-sources/inference_model.md`, `iam_*.md`, `internal/services/inference/{deployment,model}.go`) and in the
Scaleway CLI (permission sets, node types, catalog) with the project credentials; nothing was guessed. Product name:
Managed Inference was renamed "Generative APIs - Dedicated Deployment"; the Terraform names are unchanged.

## Goals / Non-Goals

**Goals:** private-first, authenticated deployments of catalog or custom models; secrets out of state; optional least
privilege consumer identity; no perpetual diff; every guard tested.

**Non-Goals / Deferred:**

| Item | Decision | Reason |
|------|----------|--------|
| `quantization` argument of the deployment | Not exposed | In the 2.93.0 schema and create call but absent from the docs, not read back (perpetual diff risk, cannot be updated). Quantization is part of the catalog model name (`...:fp8`, `...:bf16`), which the module already takes |
| Several private endpoints / several public endpoints | Not possible | `private_endpoint` and `public_endpoint` are `MaxItems: 1` lists; one private + one public at most |
| Serverless Generative APIs | Out of scope | No Terraform resource; only IAM is relevant and `iam_access` covers it |
| Private Network, Secret Manager secret creation | Caller owns them | Reusable infrastructure, different lifecycle; module takes IDs |
| `GenerativeApisFullAccess`, legacy `InferenceReadOnly/FullAccess` | Full access opt-in; legacy rejected | Legacy names are being retired (docs: available "at least until 1 June 2026") |
| IAM policy `condition` (IP / user agent) | Deferred | No consumer asked; additive later (minor) |
| Autoscaling policies, `scaleway_inference_*` other resources | None exist in 2.93.0 | `min_size`/`max_size` is the pool |

## Decisions

### D1. Resources, arguments, provider version

| Resource / data source | Arguments used | Introduced |
|---|---|---|
| `terraform_data.endpoint` (`for_each` over `deployments`, core resource) | `input` | core |
| `scaleway_inference_deployment.this` (`for_each` over `deployments`) | `name`, `node_type`, `model_id`, `accept_eula`, `tags`, `min_size`, `max_size`, `private_endpoint { private_network_id, disable_auth }`, `lifecycle.replace_triggered_by`, `public_endpoint { is_enabled, disable_auth }`, `region`, `project_id`, `timeouts` | resource 2.47.0 (`private_ip` read 2.56.0) |
| `data.scaleway_inference_model.catalog` (`for_each` over the distinct catalog model names) | `name` only: `region` and `project_id` are computed-only in the data source schema at v2.93.0 (the provider region is used), so a deployment precondition compares `var.region` with it | resource family 2.54.0; data source relocated in 2.56.0 |
| `scaleway_inference_model.this` (`for_each` over `custom_models`) | `name`, `url`, `secret_wo`, `secret_wo_version`, `region`, `project_id` | resource 2.54.0, `secret_wo` **2.70.0** |
| `scaleway_iam_application.this` (count via `one(...)`/`for_each` on `iam_access != null`) | `name`, `description`, `tags` (organization from the provider) | long-standing |
| `scaleway_iam_policy.this` | `name`, `description`, `tags`, `application_id`, `rule { project_ids, permission_set_names }` | long-standing |
| `scaleway_iam_api_key.this` (only when `iam_access.api_key != null`) | `application_id`, `description`, `expires_at`, `secret_id` | `secret_id` **2.88.0** |

Floor: `~> 2.93`. The argument that sets the hard minimum is `scaleway_iam_api_key.secret_id` (**2.88.0**; the next
highest are `secret_wo` 2.70.0 and the deployment `private_ip` read 2.56.0). The module uses 2.93 rather than 2.88 because
2.93.0 is the version whose docs and Go source this design was verified against and the only one the real tests run on
(`terraform-providers`: the floor is raised only for a needed argument, never lowered to an untested version; a `~> 2.88`
floor would promise 2.88-2.92 behaviour nobody ran). Consumers on 2.88-2.92 run `init -upgrade`.

Verified permission sets (`scw iam permission-set list`, scope `projects`): `GenerativeApisModelAccess` (query models and
deployments), `GenerativeApisFullAccess`, plus legacy `InferenceReadOnly`/`InferenceFullAccess`. Docs: a deployment
endpoint accepts a key whose principal holds the Inference/GenerativeApis permission sets; the former `Inference*` names
map to `GenerativeApisFullAccess`/`GenerativeApisModelAccess`. The real test proves the smoke call with the default set.

### D2. Deployment endpoints and authentication (secure defaults)

- Private first: each deployment resolves `private_network` (`object({ pn_id = string })`, family shape of `scaleway-rdb`, attributes can be added later without a major bump) = entry value or the module input; the
  `private_endpoint` block is emitted (dynamic) when it is set, with `disable_auth = false`.
- Public is opt-in per deployment (`public_endpoint = true` → `public_endpoint { is_enabled = true }`). When false the block
  is **omitted** (the provider's read sets `public_endpoint` only when the API returns one, so omission is stable; an explicit
  `is_enabled = false` is never sent).
- At least one endpoint is required (provider `AtLeastOneOf`, API: "must have at least one endpoint"); a precondition on the
  deployment rejects it earlier ("attach a private network (private_network) or set public_endpoint = true", cross-module C2).
- Authentication: `disable_auth` is one boolean per deployment applied to every endpoint of it (smaller surface than two
  flags). It requires the module-wide opt-out `allow_unauthenticated_endpoints = true` (two deliberate steps, same pattern as
  `allow_public_access` in `scaleway-rdb`); a precondition rejects it together with `public_endpoint`, so an unauthenticated endpoint is never public, and a `check` warns on any use.
- Perpetual diff: the provider reads `private_network_id` back as the regional ID `fr-par/<uuid>` and has no diff
  suppression on that nested field, so the module **requires the regional form** (what `scaleway_vpc_private_network.id`
  returns). `model_id` is locality-suppressed. `accept_eula` is not read back. `tags` is a list; order is preserved by
  `distinct(concat(var.tags, entry.tags))`. **Provider bug found by the first real run** (second plan showed `+ tags`): on read the
  provider passes the API's `[]string` through `expandStringSlice`, which only accepts `[]any` and returns an empty list
  (`deployment.go` Read, `internal/types/string.go`), so tags never read back. The deployment therefore uses
  `ignore_changes = [tags]`: tags are sent at creation, later tag changes are not applied (documented).
- Provider limitation (Update handles only `name`, `tags`, `min_size`, `max_size`; verified in `deployment.go` at v2.93.0):
  `node_type` and `model_id` are `ForceNew`, but **endpoint and `accept_eula` changes on an existing deployment are never
  sent to the API**. Without a workaround, setting `public_endpoint = false` or `disable_auth = false` on a running
  deployment would be silently ignored while the plan converges on the state, leaving the endpoint open: not acceptable
  for a security control. **Fail-closed**: `terraform_data.endpoint[key]` (`for_each` over `deployments`) holds
  `{ public_endpoint, private_network pn_id, disable_auth, accept_eula }`, and the deployment declares
  `lifecycle { replace_triggered_by = [terraform_data.endpoint[each.key]] }`, so any change of those settings replaces the
  deployment (cost: GPU re-provisioning time and a new endpoint URL, documented). `terraform_data` is a core resource (no
  extra provider); on first creation nothing is replaced. The trigger input is config-derived, so it adds no diff.
  Verification: unit test on the holder's input; real proof by plan JSON (`resource_changes[].change.actions` is
  `["delete","create"]`) on a plan-only flip of `public_endpoint` in the `examples/complete` run (no second GPU).

### D3. Models

- Catalog: `model = "meta/llama-3.1-8b-instruct:fp8"` (exact name, regex `^org/name:quant$`). One data source read per
  distinct name (`quality-efficiency`). Preconditions on the deployment use its `nodes_support` and `has_eula`: the node
  type must appear with at least one `allowed = true` quantization, and `has_eula` requires `accept_eula = true`. Both
  fail at plan time instead of after a failed GPU provisioning.
- Custom: `custom_model = "<key of custom_models>"`; the model resource has no `tags` input (computed) and every argument
  is `ForceNew`. The deployment depends on the model id, so the model (download, status `ready`) exists first.
- Exactly one of `model` / `custom_model` per deployment.
- Secret: `custom_model_secrets` (`map(string)`, `sensitive`, `ephemeral`) keyed like `custom_models`;
  `secret_wo = var.custom_model_secrets[key]`, `secret_wo_version = custom_models[key].secret_version`. The provider
  `RequiredWith` ties both, so a model with `secret_version` needs a secret and the reverse (precondition on the model;
  validation on the ephemeral variable for "key exists"). Rotation: bump `secret_version`; the provider forces replacement
  (`secret_wo_version` is `ForceNew`), documented.

### D4. IAM (optional, off by default)

`iam_access = null` creates nothing. When set:
- one application and one policy (`application_id`), one rule scoped to `project_ids = [project_id]` with
  `permission_set_names` default `["GenerativeApisModelAccess"]`, allowed values `GenerativeApisModelAccess` and
  `GenerativeApisFullAccess`. `project_id` must be set (never the whole organization; validation, since the provider default
  project is not known to the module before apply).
- API key (`iam_access.api_key`, default `null` = none): `expires_at` (UTC `...Z`, recreate on change: provider note) and
  `secret_id`. **With `secret_id`** the key is written as a version of the caller's Secret Manager secret and the provider
  does not store `secret_key` (docs, 2.88.0): this is the default path and keeps state clean. **Without `secret_id`** the key
  is in state; allowed only with `api_key.allow_secret_in_state = true`:
  `# DEVIATION(terraform-security): iam_api_key.secret_key lands in state (sensitive) when no secret_id is given; opt-in`.
  The `iam_api_key_secret_key` output is `sensitive` and `null` whenever `secret_id` is used.
- Evidence (provider source v2.93.0, `internal/services/iam/api_key.go`, create): with `secret_id` set the provider calls
  `CreateSecretVersion` with the key and does **not** call `d.Set("secret_key", ...)`, so `secret_key` stays empty in state;
  `secret_id` is `ForceNew` and diff-suppressed by locality (UUID or `region/uuid` both stable). The real run proves it
  (the key read from Secret Manager is searched in `tofu state pull`, S1). Schema evidence for write-only: `grep WriteOnly`
  in `internal/services/inference` finds only `scaleway_inference_model.secret_wo`; `scaleway_iam_api_key` has no write-only
  argument, so the deviation wording is: secret_key has no `*_wo` form and `secret_id` is the provider's own alternative.
- Executing principal needs Secret Manager write on the secret for the `secret_id` path (documented).

### D5. State and sensitivity

Lands in state: deployment/model/IAM identifiers, endpoint URLs and private IPs (not secret), names, tags, model
metadata, `scaleway_iam_api_key.secret_key` **only** in the deviation path. Never: the Hugging Face token (write-only,
absent from plan and state), any other credential. Documented in `SECURITY.md` and README.

### D6. Guards inventory

Validations (variable, each with a rejected-input test): `project_id` UUID; `region` format; `tags` `key=value`;
`private_network.pn_id` regional ID; `custom_models` name, https URL, `secret_version` ≥ 1;
`custom_model_secrets` keys exist in `custom_models`, non-empty values; `deployments` name, model name format, exactly one of
`model`/`custom_model`, `custom_model` key exists, `node_type` format, sizes ≥ 1 and `max_size ≥ min_size`, regional private
network ID, `disable_auth` needs `allow_unauthenticated_endpoints`; `iam_access` name, permission sets
allow-list and non-empty, `project_id` set, `expires_at` format, `secret_id` format, secret in state needs
`allow_secret_in_state`.
Preconditions (on `scaleway_inference_deployment.this`): at least one endpoint; node type supported for the catalog model; EULA accepted when
required. On `scaleway_inference_model.this`: secret and `secret_version` set together.
Checks (warn, never block): `public_endpoints`, `unauthenticated_endpoints`, `deployments_ready` (status `ready` after
apply), `api_key_expiry` (key without `expires_at`), `full_access_permissions` (`GenerativeApisFullAccess`). Billing is hourly while a deployment exists: documented in README, not a check.

### D7. Migration, timeouts, perpetual diff summary

Greenfield: no existing state, no `moved` blocks. Deployment timeouts: create `60m`, update `30m`, delete `30m`
(provider defaults are shorter than a large model pull; deletions wait for the API). Model `create` `60m`. The real tests confirm
the second plan is empty with `-detailed-exitcode`; any diff found there is a bug to fix in Phase B, not a documented caveat.

### D8. Testing: unit suite, integration fixture, examples (`terraform-testing`, `terraform-repo-gitlab-ci`, `terraform-providers`)

No `DEVIATION(terraform-testing)`: the module has the full test set the standard asks for.

- **Unit suite** `tests/main.tftest.hcl`: mock provider, `command = plan`, no account (rejected-input run per validation,
  run per precondition and check). CI job: `tofu test` inside `validate:opentofu` on the OpenTofu version pinned in `mise.toml` (1.13.10), as in the family kit (`scaleway-redis`); GitHub `ci.yml` and `release.yml` get the same step; the release
  `needs:` lists `validate:opentofu` (already), `validate:terraform`, `validate:tflint`, `validate:examples`, `security:trivy`
  and `test:integration:scaleway`. The kit inherited from `scaleway-rdb` lacks `tofu test`, the matrix, `validate:examples`
  and `security:trivy`: aligning `.gitlab/release.yml` with the reference is a task.
- **Integration fixture** `tests/integration/` (`main.tf`, `providers.tf`, `variables.tf`, `outputs.tf`, `run.sh`):
  a root configuration with `source = "../.."` creating a VPC and Private Network, a Secret Manager secret and the module
  with `iam_access` (application, policy, API key written to that secret) and **no GPU deployment**. `run.sh`
  (`set -euo pipefail`, `trap` that always destroys, no credential in argv or logs):
  `MODE=owner` (`SCW_ACCESS_KEY`/`SCW_SECRET_KEY`, can create IAM) and `MODE=least` (`SCW_ACCESS_KEY_LEAST`/
  `SCW_SECRET_KEY_LEAST`: project-scoped permission sets, so IAM is switched off by `TF_VAR_iam=false`; skipped with
  `integration[least]: SKIPPED` when the variables are unset). Steps: init, plan (the sentinel secret must not appear in
  plan or `show`), apply, server-side assertions with the `scw` CLI (`-o json`: Secret Manager version exists and its
  value is not in the output, application/policy rule project and permission sets, API key bound to the application and
  not in state: `tofu show` must not contain it), a **plan-only** run with a catalog deployment (`TF_VAR_deployment=true`,
  not applied: reads the real catalog data source and proves the node type and EULA preconditions against the live API,
  expected exit 2 with one deployment to add), `plan -detailed-exitcode` == 0 on the applied configuration, destroy, then
  zero leftovers by name prefix `tfmod-gen-ai-it` through `scw` listings. Names carry a run suffix (CI pipeline ID or epoch).
- **GPU budget and why**: a deployment bills per hour (`L4` about 0.93 EUR/h) and a model deployment takes minutes to
  become ready, so GPU time is limited to **one lifecycle in total**, in `examples/complete`. The CI job runs on every
  release tag and weekly schedule: if the fixture held the GPU deployment, every schedule would bill GPU hours and add
  deployment-time flakiness, so the fixture stays GPU-free and still asserts every other server-side behaviour plus the
  live catalog preconditions. `examples/complete` is the full surface (hybrid deployment of the catalog model
  `qwen/qwen3-embedding-8b:bf16` on `L4`, which has no EULA; a custom model registration with the ephemeral token variable
  optional; `iam_access` writing the key into a Secret Manager secret) and is applied by `run.sh` as `MODE=complete`:
  apply, wait `status = ready`, smoke call `POST /v1/embeddings` on the public endpoint with the application key read
  from the secret with `scw` (200 and a vector), the same call without a key must fail with 401/403 (authentication on),
  empty second plan, destroy, leftovers check. It is manual (`mise run test-examples`, "Examples as tests", before a
  release) and never part of the CI job, so no paid GPU ever runs unattended. Fallback if a first GPU run fails for
  stock or timeout: one retry, never more than two lifecycles in total. Rejected alternatives: GPU in both the fixture and
  the example (two billed lifecycles per release, rejected); GPU only in the fixture (billed on every schedule); calling
  the example from the fixture as a child module (the example holds a provider block, a module with its own provider
  cannot be created with `for_each` and is deprecated).
- **Examples** `examples/minimal` and `examples/complete`: `versions.tf`, `providers.tf` (the only provider blocks in the
  repository, `terraform-providers`), `main.tf`, `outputs.tf` (+ README for complete). Validated by `validate:examples`
  (`init -backend=false`, `validate`, both tools); only `complete` is applied.
- **README compatibility table** records which of fixture (`owner`, `least`) and examples (`complete`) were applied, on which
  provider, OpenTofu and Terraform versions and on what date; filled when the real tests run. `terraform` runs `init`
  and `validate` only (no apply), stated in the table. `TESTING.md` documents the unit suite, the fixture, the example
  run, credentials handling, costs and leftovers cleanup. `SECURITY.md` lists the least-privilege permission sets (below).
- **CI** `.gitlab/integration.yml` (included from `.gitlab-ci.yml`): job `test:integration:scaleway`, `when: never`
  unless `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` and `SCW_DEFAULT_PROJECT_ID` are set (protected, masked variables created by
  the maintainers, not by this change), runs on release tags and schedules, `resource_group: scaleway-sandbox`, `tofu`
  and `scw` installed with checksum verification, runs `MODE=owner` and `MODE=least` (or prints SKIPPED).
  `mise.toml`: tasks `test` (`tofu test`), `test-integration` (owner, least when set) and `test-examples`
  (`MODE=complete`, needs credentials and the user's go-ahead because it bills).
- **Least-privilege permission sets** (documented in `SECURITY.md`, verified with `scw iam permission-set list`; refined
  by the real run): module without `iam_access`: `GenerativeApisFullAccess` (deployments and models),
  `PrivateNetworksReadOnly` or `PrivateNetworksFullAccess` (private endpoint attach), project-scoped; with
  `iam_access`: also organization-scoped `IAMApplicationManager` and `IAMPolicyManager`, and `SecretManagerSecretWrite` on
  the target project when `secret_id` is used. The fixture itself additionally needs `VPCFullAccess` and
  `SecretManagerFullAccess` (it creates the network and the secret), so the least run uses project-scoped sets only.

### D9. Review adoptions (cross-module and security review)

- C1: `private_network = object({ pn_id = string })` module-wide, per-deployment override with the same shape; `pn_id` must be
  the regional ID (the form that reads back unchanged; a bare UUID is rejected rather than normalised). C2: opt-in
  `public_endpoint` bool per deployment, precondition when no endpoint. C4: outputs `deployments[key].private_endpoint` /
  `public_endpoint` objects (`id`, `url`) or `null`, `region` per entry. C5: `project_id`, `region`, `tags` validated.
  C3 does not apply (no database credentials).
- S1: the sentinels are random values searched in `tofu show -json <planfile>`, `tofu state pull` and the plan file with
  `grep -qF -f <(printf '%s' "$S")`; trace off; nothing printed. Sentinels: (a) a random custom-model token in a plan-only
  fixture run with a custom model (proves `secret_wo` stays out of the plan, no API call); (b) the real API secret key read
  from Secret Manager with `scw` (proves `secret_id` keeps it out of state and plan).
- S2/S3/S5/S6: `trap cleanup EXIT INT TERM`, unique suffix `tfmod-gen-ai-it-<pipeline|epoch>`, listing-only leftover check, CI
  `timeout: 90m` for the integration job (create + destroy of IAM/network/secret is minutes; headroom), credentials only through
  environment and `curl --config -`; no `*_LEAST` keys exist, so `least` prints SKIPPED; IAM keys are created only by the
  fixture and the complete example.
- A7/K: CI and tooling kit identical to the family kit (`scaleway-redis`): validate:opentofu with `tofu test`, validate:terraform,
  validate:examples, validate:tflint, security:trivy, pre-commit, specs; `create:release` lists `test:integration:scaleway` as `optional: true` so tag pipelines work before the SCW_* CI variables exist, mirrored in GitHub workflows;
  tool pins equal in `mise.toml` and `.gitlab/global.yml`.
- SECURITY.md is rewritten (blocker): see the `module-contract` "Security documentation" requirement.

## Risks / Trade-offs

- GPU stock: `L4` is `available`, others `low_stock`/`out_of_stock` today; apply can fail on stock (documented).
- Catalog data source lookup scope (region/project) is verified in Phase C; fallback is `model_id` lookups.
- EULA acceptance is a legal act of the user: `accept_eula` defaults to `false`, never set silently by the module or
  examples (the complete example reads it from a variable).
- Provider endpoint-update limitation (D2) may surprise users; covered by documentation and the real test.
