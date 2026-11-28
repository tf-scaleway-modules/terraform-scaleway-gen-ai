<p align="center">
  <img src="https://raw.githubusercontent.com/tf-scaleway-modules/.github/main/profile/assets/modules/tf-scaleway-gen-ai-logo.png" alt="TF Scaleway Gen AI" width="600">
</p>

# Scaleway Generative APIs (Dedicated Deployment) Terraform Module

[![License: Apache 2.0][apache-shield]][apache]
[![OpenTofu | Terraform >= 1.11][terraform-badge]][terraform-url]
[![Scaleway provider ~> 2.93][scaleway-badge]][scaleway-url]
[![Latest release][release-badge]][release-url]

OpenTofu/Terraform module for **Scaleway Generative APIs - Dedicated Deployment** (formerly Managed Inference): run a
Scaleway catalog model or your own model on a dedicated GPU node, reachable on a **private endpoint with API key
authentication** by default, with an optional least-privilege IAM identity to call it.

## Features

- **Deployments**: a map of `scaleway_inference_deployment` from a catalog model (exact name, resolved from the live catalog) or a custom model created by the module.
- **Private first**: one private endpoint on a Private Network; a public endpoint is an explicit opt-in per deployment; authentication cannot be disabled without a second, module-wide opt-out, and never on a public endpoint.
- **Fail closed**: removing a public endpoint or re-enabling authentication replaces the deployment, because the provider never applies endpoint changes in place.
- **Custom models**: from an HTTPS URL (for example Hugging Face), with a write-only, ephemeral access token that never reaches the state or the plan.
- **Optional IAM access**: an application and a project-scoped policy (`GenerativeApisModelAccess` by default) and an API key whose secret goes to Secret Manager, not to the state.
- **Plan-time guards**: node type and EULA are checked against the live catalog before any GPU is provisioned.

## Requirements

| Name | Version |
|------|---------|
| OpenTofu / Terraform | `>= 1.11.0` (write-only arguments) |
| Provider `scaleway/scaleway` | `~> 2.93` (`iam_api_key.secret_id` needs 2.88.0) |

### Compatibility

| Suite | Applied | Provider | OpenTofu | Terraform | Date |
|-------|---------|----------|----------|-----------|------|
| Unit tests (mock provider) | yes | 2.93.0 | 1.13.2 | not run | 2026-11-28 |
| `tests/integration` `owner` | yes (GPU-free) | 2.93.0 | 1.13.2 | validate only | 2026-11-28 |
| `tests/integration` `least` | skipped (no least-privilege key) | - | - | validate only | - |
| `examples/complete` (`MODE=complete`) | yes (one L4, custom model registered) | 2.93.0 | 1.13.2 | validate only | 2026-11-28 |
| `examples/minimal` | validate only | 2.93.0 | 1.13.2 | 1.17.2 | 2026-11-28 |

Terraform validates the module and the examples (`init -backend=false`, `validate`); it does not apply them.

## Usage

### Basic Example

```hcl
module "gen_ai" {
  source = "git::https://github.com/tf-scaleway-modules/terraform-scaleway-gen-ai.git?ref=v1.0.0"

  private_network = { pn_id = scaleway_vpc_private_network.this.id }

  deployments = {
    embeddings = {
      model     = "qwen/qwen3-embedding-8b:bf16" # exact catalog name
      node_type = "L4"                           # smallest GPU node type
    }
  }
}
```

### Complete Example

```hcl
module "gen_ai" {
  source = "git::https://github.com/tf-scaleway-modules/terraform-scaleway-gen-ai.git?ref=v1.0.0"

  project_id = var.project_id
  tags       = ["purpose=inference"]

  private_network = { pn_id = scaleway_vpc_private_network.this.id }

  # A custom model; its Hugging Face token is write-only and ephemeral.
  custom_models = {
    mine = { url = "https://huggingface.co/org/model", secret_version = 1 }
  }
  custom_model_secrets = { mine = var.hf_token } # ephemeral variable

  deployments = {
    llama = {
      model           = "meta/llama-3.1-8b-instruct:fp8"
      node_type       = "L4"
      accept_eula     = true # read the licence first
      public_endpoint = true # opt-in, still authenticated
    }
    custom = {
      custom_model = "mine"
      node_type    = "L4"
    }
  }

  # Off by default. Needs organization-scoped IAM rights: apply from a gated stack.
  iam_access = {
    api_key = {
      secret_id  = scaleway_secret.api_key.id # the key goes to Secret Manager
      expires_at = "2027-06-30T00:00:00Z"
    }
  }
}
```

See [`examples/complete`](examples/complete) for a runnable version.

### Conditional Creation

Nothing is created without `deployments`, `custom_models` or `iam_access`; `iam_access = null` (the default) creates no IAM object and `custom_models = {}` no model.

```hcl
iam_access = var.create_access ? { api_key = { secret_id = var.secret_id, expires_at = var.expires_at } } : null
```

### Calling the endpoint

```sh
curl -H "Authorization: Bearer $SCW_SECRET_KEY" "$ENDPOINT_URL/v1/models"
```

The key must belong to a principal with `GenerativeApisModelAccess` on the project. A private endpoint is reachable only from its Private Network.

## Security Considerations

- Authentication is on for every endpoint; `disable_auth = true` needs `allow_unauthenticated_endpoints = true` and is rejected on a deployment with a public endpoint.
- Public exposure is an opt-in per deployment and is reported by the `public_endpoints` check.
- The custom model token is write-only. The API key secret is stored in Secret Manager; storing it in the state is the opt-in `DEVIATION(terraform-security)` `api_key.allow_secret_in_state`.
- **`iam_access` needs organization-scoped IAM rights (close to administrator): use a separate, gated stack.**
- Details, state table and least-privilege permission sets: [`SECURITY.md`](SECURITY.md).

## Known Limitations

- **Billing**: a deployment bills per hour while it exists (L4 about 0.93 EUR/h), whether or not it receives traffic.
- **Replacement, not update**: only `name`, `tags`, `min_size` and `max_size` change in place. A change of endpoints, `accept_eula`, `node_type` or model replaces the deployment (GPU re-provisioning time, new endpoint URL).
- One private and at most one public endpoint per deployment (provider limit).
- **Deployment tags are applied at creation only**: the provider reads them back as an empty list (`deployment.go`, v2.93.0), so the module ignores later tag changes to keep the plan empty. Tags of the IAM objects are managed normally.
- The catalog lookup reads the region of the provider configuration (the data source has no `region` argument); `region` must equal it or be `null`.
- `quantization` is not exposed: it is part of the catalog model name (`...:fp8`, `...:bf16`).
- Availability of GPU node types varies (`L4` is the most available; larger nodes can be out of stock); the Dedicated Deployment product is not available in every region.
- `iam_api_key.secret_key` has no write-only form: without `secret_id` it lands in the state.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.11.0 |
| <a name="requirement_scaleway"></a> [scaleway](#requirement\_scaleway) | ~> 2.93 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_scaleway"></a> [scaleway](#provider\_scaleway) | ~> 2.93 |
| <a name="provider_terraform"></a> [terraform](#provider\_terraform) | n/a |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [scaleway_iam_api_key.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/iam_api_key) | resource |
| [scaleway_iam_application.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/iam_application) | resource |
| [scaleway_iam_policy.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/iam_policy) | resource |
| [scaleway_inference_deployment.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/inference_deployment) | resource |
| [scaleway_inference_model.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/inference_model) | resource |
| [terraform_data.endpoint](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [scaleway_inference_model.catalog](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/data-sources/inference_model) | data source |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_allow_unauthenticated_endpoints"></a> [allow\_unauthenticated\_endpoints](#input\_allow\_unauthenticated\_endpoints) | Allows a private-only deployment to set `disable_auth = true`, which removes the API key requirement on its private endpoint (never on a deployment with `public_endpoint = true`). Keep `false` unless the Private Network is trusted. | `bool` | `false` | no |
| <a name="input_custom_model_secrets"></a> [custom\_model\_secrets](#input\_custom\_model\_secrets) | Access tokens of gated custom models (for example a Hugging Face token), keyed like `custom_models`, sent through the write-only `secret_wo` argument so they never land in the state or the plan (OpenTofu/Terraform 1.11 or later). A model with a token needs `secret_version` and the reverse; provide the tokens from an ephemeral source or `TF_VAR_custom_model_secrets`. | `map(string)` | `{}` | no |
| <a name="input_custom_models"></a> [custom\_models](#input\_custom\_models) | Map of custom models to create from an HTTPS URL (for example a Hugging Face repository), keyed by a stable reference used by `deployments[*].custom_model`. `name` defaults to the key. `secret_version` is set for a gated model and rotates its token (replaces the model). | <pre>map(object({<br/>    name           = optional(string)<br/>    url            = string<br/>    secret_version = optional(number)<br/>  }))</pre> | `{}` | no |
| <a name="input_deployments"></a> [deployments](#input\_deployments) | Map of deployments, keyed by a stable reference (also the default `name`). Each entry sets exactly one of `model` (exact Scaleway catalog name such as `meta/llama-3.1-8b-instruct:fp8`) or `custom_model` (a key of `custom_models`), a GPU `node_type` (for example `L4`), and optionally `min_size`/`max_size` (pool, default 1), `accept_eula`, `private_network` (overrides the module input), `public_endpoint` (default false), `disable_auth` (needs `allow_unauthenticated_endpoints` and a private-only deployment: it is rejected together with `public_endpoint`) and `tags` (sent at creation only: the provider cannot read deployment tags back, so later tag changes are ignored). Only `name`, `tags`, `min_size` and `max_size` change in place: a change of endpoints, `accept_eula`, `node_type` or model replaces the deployment (GPU re-provisioning time, new endpoint URL). A deployment bills per hour while it exists. | <pre>map(object({<br/>    name            = optional(string)<br/>    model           = optional(string)<br/>    custom_model    = optional(string)<br/>    node_type       = string<br/>    min_size        = optional(number, 1)<br/>    max_size        = optional(number, 1)<br/>    accept_eula     = optional(bool, false)<br/>    private_network = optional(object({ pn_id = string }))<br/>    public_endpoint = optional(bool, false)<br/>    disable_auth    = optional(bool, false)<br/>    tags            = optional(list(string), [])<br/>  }))</pre> | `{}` | no |
| <a name="input_iam_access"></a> [iam\_access](#input\_iam\_access) | Optional identity to call the endpoints: an IAM application and a policy scoped to `project_id` (required) with `permission_sets` (`GenerativeApisModelAccess` by default, `GenerativeApisFullAccess` also allowed), and optionally an API key (`api_key`). The key secret is written to the Secret Manager secret `api_key.secret_id`, so it stays out of the state; without `secret_id` it lands in the state and needs `api_key.allow_secret_in_state = true`. Creating IAM objects needs organization-scoped IAM rights: apply it from a separate, gated stack. `null` creates nothing. | <pre>object({<br/>    name            = optional(string, "inference-access")<br/>    description     = optional(string, "Calls the Generative APIs dedicated deployments of the project")<br/>    permission_sets = optional(list(string), ["GenerativeApisModelAccess"])<br/>    api_key = optional(object({<br/>      description           = optional(string, "Generative APIs endpoint access")<br/>      expires_at            = optional(string)<br/>      secret_id             = optional(string)<br/>      allow_secret_in_state = optional(bool, false)<br/>    }))<br/>  })</pre> | `null` | no |
| <a name="input_private_network"></a> [private\_network](#input\_private\_network) | Private Network of the private endpoint of every deployment, as `{ pn_id = "<region>/<uuid>" }` (the `id` of `scaleway_vpc_private_network`; the regional form is the one the provider reads back unchanged). A deployment can override it with its own `private_network`. `null` means private endpoints only where a deployment sets its own. | <pre>object({<br/>    pn_id = string<br/>  })</pre> | `null` | no |
| <a name="input_project_id"></a> [project\_id](#input\_project\_id) | Scaleway Project ID (UUID) in which the deployments and custom models are created. `null` uses the default project of the provider configuration. Required when `iam_access` is set: its policy is scoped to this project. | `string` | `null` | no |
| <a name="input_region"></a> [region](#input\_region) | Scaleway region of the deployments and custom models, for example `fr-par`. `null` uses the region of the provider configuration. Check that Generative APIs - Dedicated Deployment is available there. | `string` | `null` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags added to every deployment and to the IAM application and policy, as `key=value` strings. | `list(string)` | `[]` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_custom_models"></a> [custom\_models](#output\_custom\_models) | Custom models keyed like the `custom_models` input: `id` (regional ID, it carries the region), `name`, `status` and `has_eula`. |
| <a name="output_deployments"></a> [deployments](#output\_deployments) | Deployments keyed like the `deployments` input: `id`, `name`, `status`, `region`, `model_id`, `model_name`, `node_type`, `size`, `private_endpoint` and `public_endpoint` (objects with `id` and `url`, or `null`), and `private_ip` (list of addresses). |
| <a name="output_iam_api_key_access_key"></a> [iam\_api\_key\_access\_key](#output\_iam\_api\_key\_access\_key) | Access key of the IAM API key, or `null` when there is no key. The secret key is in the Secret Manager secret `iam_access.api_key.secret_id`. |
| <a name="output_iam_api_key_secret_key"></a> [iam\_api\_key\_secret\_key](#output\_iam\_api\_key\_secret\_key) | Secret key of the IAM API key, only when it was created without `secret_id` (`allow_secret_in_state`); `null` otherwise. |
| <a name="output_iam_application_id"></a> [iam\_application\_id](#output\_iam\_application\_id) | ID of the IAM application, or `null` when `iam_access` is not set. |
| <a name="output_iam_policy_id"></a> [iam\_policy\_id](#output\_iam\_policy\_id) | ID of the IAM policy, or `null` when `iam_access` is not set. |
<!-- END_TF_DOCS -->

## Documentation

| Document | Content |
|----------|---------|
| [`examples/`](examples) | `minimal` and `complete` usage examples |
| [`openspec/`](openspec) | Contract and design (OpenSpec) |
| [`SECURITY.md`](SECURITY.md) | State, exposure, permission sets |
| [`TESTING.md`](TESTING.md) | Unit suite, integration run, costs |
| [`CHANGELOG.md`](CHANGELOG.md) | Release notes (generated by git-cliff) |

## Contributing

```sh
mise install            # pinned tools
pre-commit install      # hooks (fmt, validate, tflint, docs, scanners)
mise run spec-setup     # register the OpenSpec standards stores (once per machine)
mise run test           # unit tests
```

Behaviour changes follow the OpenSpec workflow (`openspec/`); commit subjects read as their `CHANGELOG.md` line.

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE) for details.

Copyright 2026 - This module is independently maintained and not affiliated with Scaleway.

## Disclaimer

This module is provided "as is" without warranty of any kind. Always test in non-production environments first.

[apache-shield]: https://img.shields.io/badge/License-Apache%202.0-blue
[apache]: https://opensource.org/licenses/Apache-2.0
[terraform-badge]: https://img.shields.io/badge/OpenTofu%20%7C%20Terraform-%E2%89%A5%201.11-7B42BC
[terraform-url]: https://opentofu.org
[scaleway-badge]: https://img.shields.io/badge/Scaleway%20provider-~%3E%202.93-4F0599
[scaleway-url]: https://registry.terraform.io/providers/scaleway/scaleway/latest
[release-badge]: https://img.shields.io/github/v/release/tf-scaleway-modules/terraform-scaleway-gen-ai?sort=semver&logo=github
[release-url]: https://github.com/tf-scaleway-modules/terraform-scaleway-gen-ai/releases
