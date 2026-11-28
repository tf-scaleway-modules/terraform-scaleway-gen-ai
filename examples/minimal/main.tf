# One catalog model on a private endpoint. The deployment bills per hour while
# it exists (L4 is the smallest GPU node type).

resource "scaleway_vpc" "this" {
  name = "gen-ai-minimal"
}

resource "scaleway_vpc_private_network" "this" {
  name   = "gen-ai-minimal"
  vpc_id = scaleway_vpc.this.id
}

module "gen_ai" {
  source = "../.."

  private_network = { pn_id = scaleway_vpc_private_network.this.id }

  deployments = {
    embeddings = {
      model     = "qwen/qwen3-embedding-8b:bf16"
      node_type = "L4"
    }
  }
}
