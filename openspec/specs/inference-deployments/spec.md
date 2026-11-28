# inference-deployments Specification

## Purpose
Deployments of catalog or custom models: sizing, private-first endpoints, enforced authentication, fail-closed endpoint changes, plan-time guards and warnings.

## Requirements

### Requirement: One deployment per entry
The module SHALL create one `scaleway_inference_deployment` per entry of `deployments` (map, keyed by a stable reference), with `name` (default: the key), `node_type`, `model_id`, `accept_eula`, `min_size` (default 1), `max_size` (default 1), tags (`distinct(concat(var.tags, entry.tags))`), `region` and `project_id` from the inputs, and timeouts create `60m`, update `30m`, delete `30m`.

#### Scenario: Minimal deployment
- **WHEN** one entry sets `model`, `node_type = "L4"` and a private network
- **THEN** one deployment named after the key is planned with size 1/1, `accept_eula = false` and tags equal to `var.tags`

#### Scenario: No deployments
- **WHEN** `deployments = {}`
- **THEN** no deployment and no catalog data source is planned

#### Scenario: Invalid name
- **WHEN** an entry has `name = "Bad Name"`
- **THEN** the plan is rejected with "Deployment names must be 1-63 lowercase letters, numbers and hyphens, starting with a letter."

#### Scenario: Invalid node type
- **WHEN** an entry has `node_type = "l4 gpu"`
- **THEN** the plan is rejected with "node_type must contain only letters, numbers and hyphens (for example L4)."

### Requirement: Deployment tags at creation
Deployment tags SHALL be sent at creation and ignored afterwards (`ignore_changes = [tags]`), because the provider reads them back as an empty list and any tag would otherwise produce a diff on every plan.

#### Scenario: Tags with an empty second plan
- **WHEN** a deployment with tags is applied and planned again
- **THEN** the second plan is empty

#### Scenario: Documentation
- **WHEN** a reader looks up deployment tags
- **THEN** the README and the `deployments` description state they are applied at creation only

### Requirement: Model source
Each entry SHALL set exactly one of `model` (exact name of a Scaleway catalog model, format `<org>/<name>:<quantization>`, resolved by one `scaleway_inference_model` data source per distinct name) or `custom_model` (a key of `custom_models`).

#### Scenario: Catalog model
- **WHEN** an entry sets `model = "meta/llama-3.1-8b-instruct:fp8"`
- **THEN** the deployment uses the id of the catalog model found by that exact name

#### Scenario: Custom model
- **WHEN** an entry sets `custom_model = "mine"` and `custom_models` has the key `mine`
- **THEN** the deployment uses the id of `scaleway_inference_model.this["mine"]`

#### Scenario: Both or neither
- **WHEN** an entry sets both `model` and `custom_model`, or neither
- **THEN** the plan is rejected with "Set exactly one of model or custom_model."

#### Scenario: Unknown custom model
- **WHEN** an entry sets `custom_model = "other"` and `custom_models` has no such key
- **THEN** the plan is rejected with "custom_model must be a key of custom_models."

#### Scenario: Invalid catalog model name
- **WHEN** an entry sets `model = "llama"`
- **THEN** the plan is rejected with "model must be the exact catalog name <org>/<name>:<quantization>."

#### Scenario: Node type not supported by the catalog model
- **WHEN** a catalog model lists `L4` with `allowed = false` for every quantization and an entry deploys it on `L4`
- **THEN** the plan is rejected by a precondition: "node_type does not support this model with an allowed quantization."

#### Scenario: EULA required
- **WHEN** a catalog model has `has_eula = true` and the entry keeps `accept_eula = false`
- **THEN** the plan is rejected by a precondition: "This model requires an end-user licence agreement: set accept_eula = true after reading it."

### Requirement: Catalog region
The catalog data source has no `region` argument (provider schema 2.93.0), so it reads the region of the provider configuration. A precondition SHALL reject a deployment of a catalog model when `region` is set and differs from it.

#### Scenario: Region differs from the provider region
- **WHEN** `region = "nl-ams"` while the provider region is `fr-par` and a catalog model is deployed
- **THEN** the plan is rejected by a precondition: "region differs from the region of the provider configuration, which the catalog model lookup uses: align them."

### Requirement: Pool size
`min_size` and `max_size` SHALL be integers of at least 1 and `max_size` SHALL NOT be lower than `min_size`.

#### Scenario: Invalid sizes
- **WHEN** an entry sets `min_size = 2` and `max_size = 1`, or `min_size = 0`
- **THEN** the plan is rejected with "min_size and max_size must be >= 1 and max_size >= min_size."

### Requirement: Private endpoint first
An entry SHALL expose a private endpoint on its `private_network` (`object({ pn_id = string })`) or, when null, on the module input `private_network`, with authentication enabled. The endpoint block SHALL be omitted when no private network resolves. The public endpoint SHALL exist only when the entry sets `public_endpoint = true` (default false). A precondition on the deployment SHALL reject an entry with neither.

#### Scenario: Private by default
- **WHEN** the module input `private_network` is set and an entry sets neither `private_network` nor `public_endpoint`
- **THEN** the deployment has one private endpoint, no public endpoint block, and authentication enabled

#### Scenario: Entry network overrides module network
- **WHEN** an entry sets its own `private_network`
- **THEN** that network is used instead of the module input

#### Scenario: Hybrid
- **WHEN** an entry has a private network and `public_endpoint = true`
- **THEN** the deployment has a private and a public endpoint

#### Scenario: Public only
- **WHEN** an entry has no private network and `public_endpoint = true`
- **THEN** the deployment has one public endpoint and no private endpoint block

#### Scenario: No endpoint
- **WHEN** an entry has no private network (own or module-wide) and `public_endpoint = false`
- **THEN** the plan is rejected by a precondition: "attach a private network (private_network) or set public_endpoint = true."

#### Scenario: Invalid network ID
- **WHEN** an entry sets `private_network = { pn_id = "<bare uuid>" }`
- **THEN** the plan is rejected with "private_network.pn_id must be a regional ID <region>/<uuid>."

### Requirement: Closing an endpoint takes effect
The provider does not update endpoints or `accept_eula` in place. For each deployment the module SHALL hold a `terraform_data` with the endpoint settings (`public_endpoint`, resolved private network ID, `disable_auth`, `accept_eula`) and the deployment SHALL declare `lifecycle { replace_triggered_by = [terraform_data.endpoint[each.key]] }`, so removing a public endpoint, changing the network or re-enabling authentication replaces the deployment instead of being silently ignored.

#### Scenario: Close the public endpoint
- **WHEN** an applied deployment with `public_endpoint = true` is changed to `false`
- **THEN** the plan replaces the deployment (delete and create) and the new deployment has no public endpoint

#### Scenario: Re-enable authentication
- **WHEN** an applied deployment with `disable_auth = true` is changed to `false`
- **THEN** the plan replaces the deployment

#### Scenario: First creation
- **WHEN** a deployment is created
- **THEN** no replacement is planned for it and the settings holder is created beside it

#### Scenario: Name, tags and sizes
- **WHEN** only `name`, tags, `min_size` or `max_size` change
- **THEN** the deployment is updated in place

### Requirement: Authentication enforced
Authentication SHALL be enabled on every endpoint. An entry MAY set `disable_auth = true` (applied to all its endpoints) only when `allow_unauthenticated_endpoints = true` and only on a private-only deployment: a precondition rejects `disable_auth = true` together with `public_endpoint = true`.

#### Scenario: No unauthenticated public endpoint
- **WHEN** an entry sets `disable_auth = true` and `public_endpoint = true` with the module opt-out
- **THEN** the plan is rejected by a precondition: "Authentication can only be disabled on a private-only deployment: remove public_endpoint or disable_auth."

#### Scenario: Auth cannot be disabled by accident
- **WHEN** an entry sets `disable_auth = true` and `allow_unauthenticated_endpoints = false`
- **THEN** the plan is rejected with "disable_auth = true requires allow_unauthenticated_endpoints = true."

#### Scenario: Explicit opt-out
- **WHEN** an entry sets `disable_auth = true` and `allow_unauthenticated_endpoints = true`
- **THEN** the endpoints of that deployment are planned with `disable_auth = true` and the `unauthenticated_endpoints` check warns

### Requirement: Plan-time warnings
The module SHALL declare `check` blocks that warn without blocking: `public_endpoints` (an entry enables a public endpoint), `unauthenticated_endpoints` (an entry disables authentication), `deployments_ready` (a deployment status is not `ready` after apply).

#### Scenario: Public endpoint warning
- **WHEN** an entry sets `public_endpoint = true`
- **THEN** the `public_endpoints` check reports "Public endpoint enabled on: <keys>. It is reachable from the internet (authentication stays on unless disabled)."

#### Scenario: Unauthenticated warning
- **WHEN** an entry sets `disable_auth = true` with the opt-out
- **THEN** the `unauthenticated_endpoints` check reports "Unauthenticated requests are accepted by: <keys>."

#### Scenario: Not ready warning
- **WHEN** an applied deployment reports a status other than `ready`
- **THEN** the `deployments_ready` check reports "Not ready: <keys>."

### Requirement: Replacement documented
The documentation SHALL state that only `name`, tags, `min_size` and `max_size` change in place and that endpoint, `accept_eula`, `node_type` and model changes replace the deployment (GPU time and a new endpoint URL).

#### Scenario: Documentation
- **WHEN** a reader opens the `deployments` input description and the README
- **THEN** both state which attributes are changed in place and which replace the deployment
