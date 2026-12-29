# Testing

Two suites: unit tests that never contact Scaleway, and an integration run against a real project. Run the cheap checks first.

## Format, lint, validate

```sh
tofu fmt -check -recursive
tflint --init && tflint --recursive
tofu init -backend=false && tofu validate
for d in examples/*/ tests/integration/; do (cd "$d" && tofu init -backend=false && tofu validate); done
```

`pre-commit run -a` runs these hooks plus terraform-docs (README tables); `mise run scan` runs trivy as CI does; lint the scripts with `shellcheck tests/integration/run.sh scripts/*.sh`.

## Unit tests

```sh
mise run test     # tofu test
```

`tests/main.tftest.hcl` uses `mock_provider "scaleway"` and `command = plan` (one `apply` run for the readiness check), so it needs no account, no key and no network beyond `tofu init`. It covers the fan-out of `deployments`, `custom_models` and `iam_access`, the endpoint settings holder that makes closing an endpoint replace the deployment, one rejected-input run per validation, one run per precondition (no endpoint, unsupported node type, EULA, region, token and `secret_version`) and one run per check. CI runs it in `validate:opentofu` on the OpenTofu version pinned in `mise.toml`.

## Integration tests

`tests/integration/run.sh` has three modes; keys are read from the environment and never printed.

| Mode | Key | What it proves | Cost |
|------|-----|----------------|------|
| `owner` | `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` | GPU-free fixture (`tests/integration`): VPC, Private Network, Secret Manager secret and `iam_access` with an API key written to the secret. Server-side assertions with `scw`: secret, application, project-scoped policy with `GenerativeApisModelAccess`, expiring key. The key read from Secret Manager is absent from the state, the plan output and the plan JSON; a random custom model token is absent from a plan-only run; a catalog deployment is planned (never applied) against the live catalog; empty second plan; destroy; leftovers listing | a few cents |
| `least` | `SCW_ACCESS_KEY_LEAST`, `SCW_SECRET_KEY_LEAST`; prints `SKIPPED` when unset | The same fixture without IAM (project-scoped permission sets of `SECURITY.md`) | a few cents |
| `complete` | owner key | `examples/complete`: one **L4 GPU deployment** of `qwen/qwen3-embedding-8b:bf16` (no EULA), private and public endpoints, API key in Secret Manager. Deployment `ready`; `GET /v1/models` and `POST /v1/embeddings` with the key return an embedding; the same call without a key is refused (401/403); empty second plan; a plan-only closing of the public endpoint must replace the deployment; destroy; leftovers listing | about 1 EUR (L4 about 0.93 EUR/h, 40-90 min) |

`mise run test-integration` runs `owner` (and `least` when its keys are set); the workflow `.github/workflows/integration.yml` does the same on release tags, pushes to `main` that change `*.tf` or `tests/`, the weekly schedule and manual dispatch, **never on pull requests**, and shows the test job as skipped, with a `SKIPPED` warning unless the owner keys exist. It uses the GitHub environment `scaleway-sandbox` (Settings > Environments), with the environment secrets `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` and `SCW_DEFAULT_PROJECT_ID` (and optionally `SCW_ACCESS_KEY_LEAST` and `SCW_SECRET_KEY_LEAST`), deployment branches and tags restricted to `main` and `v*` tags, pointing at a dedicated sandbox project; the job never runs a GPU. One run at a time (`concurrency: scaleway-sandbox`). `mise run test-examples` runs `complete`: **it bills a GPU, run it before a release and ask first**.

```sh
SCW_ACCESS_KEY=... SCW_SECRET_KEY=... SCW_DEFAULT_PROJECT_ID=... SCW_DEFAULT_ORGANIZATION_ID=... \
  mise run test-integration
```

Pass the credentials for the command only, from your secret store, never through a file. Optional for `complete`: `IT_CUSTOM_MODEL_URL=https://huggingface.co/<org>/<model>` also registers a custom model.

A saved plan file may contain write-only values (Scaleway provider private data): `run.sh` reports whether its unpacked members contain the random custom model token, and keeps state, plan JSON and logs strictly clean. Treat plan files as secrets, never persist or upload them.

Every mode destroys on exit, also on failure and on SIGINT/SIGTERM, then lists what is left by the prefix `tfmod-gen-ai-it`. Listing never deletes: if a destroy fails the run prints the leftovers and keeps its work directory; delete them with `scw` by hand. Resource names carry `-<RUN_SUFFIX or epoch>` (`RUN_SUFFIX` is the GitHub run id in CI).
