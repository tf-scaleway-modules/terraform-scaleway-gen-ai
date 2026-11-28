# Complete example

Private Network, hybrid (private and authenticated public) deployment of the
`qwen/qwen3-embedding-8b:bf16` catalog model on one `L4` GPU, an optional custom model and an
IAM application with a least-privilege policy whose API key goes to Secret Manager.

It bills one GPU while it exists (about 0.93 EUR per hour). `tests/integration/run.sh` with
`MODE=complete` applies it, calls the endpoint, checks the second plan and destroys it
(see `TESTING.md`).

```sh
export SCW_ACCESS_KEY=... SCW_SECRET_KEY=... SCW_DEFAULT_ORGANIZATION_ID=...
tofu init
tofu apply -var project_id=<project uuid>
```
