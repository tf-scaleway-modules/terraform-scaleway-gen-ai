# iam-access Specification

## Purpose
Optional least-privilege IAM identity (application, project-scoped policy and API key) to call the deployment endpoints, with the API key secret kept in Secret Manager and not in state.

## Requirements

### Requirement: Optional least-privilege identity
When `iam_access` is not null the module SHALL create one `scaleway_iam_application` and one `scaleway_iam_policy` attached to it, with a single rule scoped to `project_ids = [project_id]` (never an organization) and `permission_set_names` from `iam_access.permission_sets` (default `["GenerativeApisModelAccess"]`; allowed values `GenerativeApisModelAccess` and `GenerativeApisFullAccess`). When it is null the module SHALL create no IAM object.

#### Scenario: Off by default
- **WHEN** `iam_access = null`
- **THEN** no application, policy or API key is planned and the IAM outputs are `null`

#### Scenario: Default identity
- **WHEN** `iam_access = {}` and `project_id` is set
- **THEN** one application and one policy with `GenerativeApisModelAccess` on that project are planned, and no API key

#### Scenario: Project required
- **WHEN** `iam_access` is set and `project_id` is null
- **THEN** the plan is rejected with "iam_access requires project_id: the policy is scoped to one project."

#### Scenario: Disallowed permission set
- **WHEN** `iam_access.permission_sets = ["AllProductsFullAccess"]` or a legacy `InferenceFullAccess`
- **THEN** the plan is rejected with "permission_sets must be a non-empty list of GenerativeApisModelAccess or GenerativeApisFullAccess."

#### Scenario: Empty permission sets
- **WHEN** `iam_access.permission_sets = []`
- **THEN** the plan is rejected with the same message

#### Scenario: Invalid name
- **WHEN** `iam_access.name = ""`
- **THEN** the plan is rejected with "iam_access.name must be 1-64 characters."

### Requirement: API key without secret in state
When `iam_access.api_key` is set the module SHALL create one `scaleway_iam_api_key` for the application with `description`, `expires_at` (UTC `YYYY-MM-DDTHH:MM:SSZ`, or null) and `secret_id`. When `secret_id` (UUID or `<region>/<uuid>` of a Secret Manager secret owned by the caller) is set, the provider stores the secret key as a version of that secret and the module SHALL NOT store it in state; `iam_api_key_secret_key` is then `null`.

#### Scenario: Key stored in Secret Manager
- **WHEN** `iam_access.api_key = { secret_id = "fr-par/<uuid>" }`
- **THEN** an API key with that `secret_id` is planned and `iam_api_key_secret_key` is `null`

#### Scenario: Invalid secret ID
- **WHEN** `api_key.secret_id = "my-secret"`
- **THEN** the plan is rejected with "secret_id must be a UUID or <region>/<uuid>."

#### Scenario: Invalid expiry
- **WHEN** `api_key.expires_at = "next year"`
- **THEN** the plan is rejected with "expires_at must be a UTC timestamp YYYY-MM-DDTHH:MM:SSZ."

### Requirement: Default project of the key
The API key SHALL set `default_project_id` to `project_id`, the project of the policy.

#### Scenario: Key project
- **WHEN** an API key is planned
- **THEN** its `default_project_id` equals `project_id`

### Requirement: Secret key in state is an explicit opt-in
Without `secret_id` the API key secret lands in state; the module SHALL accept it only when `api_key.allow_secret_in_state = true` (`DEVIATION(terraform-security)`), and then expose the key in the sensitive output `iam_api_key_secret_key`.

#### Scenario: Refused by default
- **WHEN** `iam_access.api_key = {}` (no `secret_id`, no opt-in)
- **THEN** the plan is rejected with "An API key without secret_id stores its secret in state: set allow_secret_in_state = true to accept it, or give a Secret Manager secret_id."

#### Scenario: Accepted opt-in
- **WHEN** `iam_access.api_key = { allow_secret_in_state = true }`
- **THEN** the API key is planned and `iam_api_key_secret_key` is a sensitive output

### Requirement: IAM warnings
The module SHALL declare `check` blocks that warn without blocking: `api_key_expiry` (an API key without `expires_at`) and `full_access_permissions` (`GenerativeApisFullAccess` granted).

#### Scenario: Key without expiry
- **WHEN** `iam_access.api_key` is set with `expires_at = null`
- **THEN** the `api_key_expiry` check reports "The API key never expires: set expires_at and rotate it."

#### Scenario: Full access
- **WHEN** `iam_access.permission_sets` contains `GenerativeApisFullAccess`
- **THEN** the `full_access_permissions` check reports "GenerativeApisFullAccess lets the key manage deployments, not only query them: prefer GenerativeApisModelAccess."

### Requirement: Organization-scoped rights documented
`iam_access` creates IAM objects, which requires organization-scoped IAM permissions (`IAMApplicationManager`, `IAMPolicyManager`) close to administrator. The README and `SECURITY.md` SHALL state it and recommend applying `iam_access` from a separate, gated stack.

#### Scenario: Documentation
- **WHEN** a reader looks up `iam_access`
- **THEN** the rights needed and the separate-stack recommendation are stated
