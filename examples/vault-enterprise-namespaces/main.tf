# Vault Enterprise or OpenBao: one JWT mount in "admin" serves every team namespace.
module "nojam" {
  source = "../.."

  issuer          = "https://nojam.example.com"
  cluster_address = "https://vault.example.com:8200"
  target          = "prod"
  github_owner    = "acme"
  login_namespace = "admin"
  repos = {
    team-a = { namespace = "team-a" }
    team-b = { namespace = "team-b" }
  }
}

output "roles" {
  value = module.nojam.roles
}
