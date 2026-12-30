# Everything a Vault cluster needs for Nojam's short-lived job logins: the JWT
# auth mount that trusts Nojam's signing key, a read-only plan role and an
# apply role (default branch only) per repository, their policies, and Nojam's
# own small role for revoking tokens. See Vault credentials for jobs in the docs.

locals {
  # Nojam's default role name: the namespace's last part, or the repository.
  base = { for k, r in var.repos : k => r.namespace != null ? element(split("/", r.namespace), length(split("/", r.namespace)) - 1) : k }

  read_policy = { for k, r in var.repos : k => coalesce(r.read_policy, r.namespace == null ? null : join("\n", [
    "path \"${r.namespace}/*\" { capabilities = [\"read\", \"list\"] }",
    "path \"${r.namespace}/sys/auth/*\" { capabilities = [\"read\", \"list\", \"sudo\"] }",
    "path \"${r.namespace}/sys/mounts/auth/*\" { capabilities = [\"read\", \"list\", \"sudo\"] }",
  ])) }
  write_policy = { for k, r in var.repos : k => coalesce(r.write_policy, r.namespace == null ? null :
    "path \"${r.namespace}/*\" { capabilities = [\"create\", \"read\", \"update\", \"patch\", \"delete\", \"list\", \"sudo\"] }"
  ) }

  claim_mappings = { repo = "repo", pr = "pr", commit = "commit", job_id = "job_id", target = "target", jti = "jti" }

  # Configuration only: where each type of engine keeps its values. Vault uses the most specific
  # matching rule, so these rules name each mount exactly: they are then more specific than the
  # roles' own rules (team-a/*, *) and win over them.
  value_paths = {
    kv-v2   = ["data/*", "delete/*", "undelete/*", "destroy/*", "metadata/*"]
    kv      = ["*"]
    transit = ["encrypt/*", "decrypt/*", "rewrap/*", "datakey/*", "export/*", "hmac/*", "sign/*", "backup/*", "restore", "restore/*", "random", "random/*"]
    pki     = ["issue/*", "sign/*", "sign-verbatim", "sign-verbatim/*", "issuer/+/issue/*", "issuer/+/sign/*", "issuer/+/sign-verbatim", "issuer/+/sign-verbatim/*"]
    creds   = ["creds/*", "static-creds/*", "sts/*", "sign/*", "issue/*", "key/*", "token/*"]
  }
  no_values_policy = join("\n", concat(
    ["# Nojam may change Vault's configuration, never a secret's value (secret_mounts in the Nojam module)."],
    flatten([for m, t in var.secret_mounts : [for p in local.value_paths[t] : "path \"${m}/${p}\" { capabilities = [\"deny\"] }"]])
  ))
}

resource "vault_jwt_auth_backend" "nojam" {
  namespace              = var.login_namespace
  path                   = var.mount_path
  type                   = "jwt"
  description            = "Nojam job logins: JWTs Nojam signs for one job each"
  bound_issuer           = var.issuer
  jwt_validation_pubkeys = length(var.public_keys) > 0 ? [for k in var.public_keys : trimspace(k)] : null
  jwks_url               = length(var.public_keys) > 0 ? null : "${trimsuffix(var.issuer, "/")}/.well-known/jwks.json"
}

resource "vault_policy" "read" {
  for_each  = var.repos
  namespace = var.login_namespace
  name      = "${local.base[each.key]}-read"
  policy    = local.read_policy[each.key]
}

resource "vault_policy" "no_values" {
  count     = length(var.secret_mounts) > 0 ? 1 : 0
  namespace = var.login_namespace
  name      = "nojam-no-secret-values"
  policy    = local.no_values_policy
}

resource "vault_policy" "write" {
  for_each  = var.repos
  namespace = var.login_namespace
  name      = "${local.base[each.key]}-write"
  policy    = local.write_policy[each.key]
}

# user_claim = "phase": every plan job on this mount is one Vault identity, and every apply job
# another. Vault Enterprise and HCP Vault bill each identity as a client, so Nojam adds clients per
# phase, not per job. Each job's ID stays in the token's metadata (claim_mappings) and the audit log.
resource "vault_jwt_auth_backend_role" "plan" {
  for_each          = var.repos
  namespace         = var.login_namespace
  backend           = vault_jwt_auth_backend.nojam.path
  role_name         = "${local.base[each.key]}-plan"
  role_type         = "jwt"
  user_claim        = "phase"
  bound_audiences   = [var.cluster_address]
  bound_claims      = { repo = "${var.github_owner}/${each.key}", target = var.target, phase = "plan" }
  claim_mappings    = local.claim_mappings
  token_policies    = concat([vault_policy.read[each.key].name], vault_policy.no_values[*].name)
  token_ttl         = var.token_ttl
  token_max_ttl     = var.token_ttl
  token_bound_cidrs = var.job_token_cidrs
}

resource "vault_jwt_auth_backend_role" "apply" {
  for_each          = var.repos
  namespace         = var.login_namespace
  backend           = vault_jwt_auth_backend.nojam.path
  role_name         = "${local.base[each.key]}-apply"
  role_type         = "jwt"
  user_claim        = "phase"
  bound_audiences   = [var.cluster_address]
  bound_claims      = { repo = "${var.github_owner}/${each.key}", target = var.target, phase = "apply", ref = "refs/heads/${var.default_branch}" }
  claim_mappings    = local.claim_mappings
  token_policies    = concat([vault_policy.write[each.key].name], vault_policy.no_values[*].name)
  token_ttl         = var.token_ttl
  token_max_ttl     = var.token_ttl
  token_bound_cidrs = var.job_token_cidrs
}

resource "vault_policy" "server" {
  count     = var.server_role ? 1 : 0
  namespace = var.login_namespace
  name      = "nojam-server"
  policy    = <<-EOT
    path "auth/token/revoke-accessor"    { capabilities = ["update"] }
    %{for r in var.approle_roles~}
    path "auth/approle/role/${r}/secret-id" { capabilities = ["update"] }
    %{endfor~}
    # Vault recovery readiness (Enterprise, root namespace): the names of the automatic snapshots
    # (listing needs sudo) and each one's status. Not their configuration, which can hold the
    # snapshot storage's credentials.
    path "sys/storage/raft/snapshot-auto/config"   { capabilities = ["list", "sudo"] }
    path "sys/storage/raft/snapshot-auto/status/*" { capabilities = ["read"] }
    # Warnings before Vault's limits: the mount table sizes and memory in Vault's metrics.
    path "sys/metrics" { capabilities = ["read"] }
  EOT
}

resource "vault_jwt_auth_backend_role" "server" {
  count             = var.server_role ? 1 : 0
  namespace         = var.login_namespace
  backend           = vault_jwt_auth_backend.nojam.path
  role_name         = "nojam-server"
  role_type         = "jwt"
  user_claim        = "sub"
  bound_subject     = var.spiffe_trust_domain == "" ? "nojam-server" : "spiffe://${var.spiffe_trust_domain}/nojam/server"
  bound_audiences   = [var.cluster_address]
  bound_claims      = { phase = "server" }
  token_policies    = [vault_policy.server[0].name]
  token_ttl         = 60
  token_bound_cidrs = var.server_token_cidrs
}
