# One Vault cluster, one repository, your own policies.
module "nojam" {
  source = "../.."

  issuer          = "https://nojam.example.com"
  cluster_address = "https://vault-dev.example.com:8200"
  target          = "dev"
  github_owner    = "acme"
  repos = {
    payments = {
      read_policy  = <<-EOT
        path "kv-payments/*" { capabilities = ["read", "list"] }
      EOT
      write_policy = <<-EOT
        path "kv-payments/*" { capabilities = ["create", "read", "update", "delete", "list"] }
      EOT
    }
  }
}

output "roles" {
  value = module.nojam.roles
}
