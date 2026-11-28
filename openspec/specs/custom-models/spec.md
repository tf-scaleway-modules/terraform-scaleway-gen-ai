# custom-models Specification

## Purpose
Custom models created from an HTTPS URL, with a write-only, ephemeral access token for gated models, and the outputs describing them.

## Requirements

### Requirement: Custom models
The module SHALL create one `scaleway_inference_model` per entry of `custom_models` (map; `name` default: the key; `url`; optional `secret_version`), in `region` and `project_id`, with create timeout `60m`.

#### Scenario: Public model
- **WHEN** `custom_models = { m = { url = "https://huggingface.co/org/model" } }`
- **THEN** one model named `m` is planned, without secret

#### Scenario: No custom model
- **WHEN** `custom_models = {}`
- **THEN** no model resource is planned

#### Scenario: Non-HTTPS URL
- **WHEN** an entry sets `url = "http://example.com/model"`
- **THEN** the plan is rejected with "Custom model url must be an https URL."

#### Scenario: Invalid name
- **WHEN** an entry sets `name = "Bad Name"`
- **THEN** the plan is rejected with "Custom model names must be 1-63 lowercase letters, numbers and hyphens, starting with a letter."

#### Scenario: Invalid secret version
- **WHEN** an entry sets `secret_version = 0`
- **THEN** the plan is rejected with "secret_version must be an integer >= 1."

### Requirement: Write-only access token
The access token of a gated model SHALL be given in the sensitive, ephemeral input `custom_model_secrets` (keyed like `custom_models`) and sent through `secret_wo`, with `secret_wo_version = custom_models[key].secret_version`. A model with a token SHALL set `secret_version` and a model with `secret_version` SHALL have a token. Changing `secret_version` rotates the token and replaces the model.

#### Scenario: Gated model
- **WHEN** `custom_models.m.secret_version = 1` and `custom_model_secrets = { m = var.hf_token }`
- **THEN** the model is planned with `secret_wo_version = 1` and the token is absent from plan and state

#### Scenario: Token for an unknown model
- **WHEN** `custom_model_secrets` has a key that is not in `custom_models`
- **THEN** the plan is rejected with "custom_model_secrets keys must be keys of custom_models."

#### Scenario: Empty token
- **WHEN** `custom_model_secrets = { m = "" }`
- **THEN** the plan is rejected with "Custom model secrets must not be empty."

#### Scenario: Token without version, or version without token
- **WHEN** an entry has a token but `secret_version = null`, or `secret_version = 1` without a token
- **THEN** the plan is rejected by a precondition: "A custom model token and its secret_version must be set together."

### Requirement: Custom model outputs
`custom_models` SHALL map each key to `id`, `name`, `status` and `has_eula`.

#### Scenario: Output
- **WHEN** the model `m` is created
- **THEN** `custom_models["m"].id` is its regional ID
