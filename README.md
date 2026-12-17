# terraform-vault-nojam

Sets up one HashiCorp Vault or OpenBao cluster for [Nojam](https://nojam.io)'s short-lived job
logins:

- a JWT auth mount (`jwt-nojam` by default) that trusts Nojam's public signing key, or fetches it
  from the issuer's `/.well-known/jwks.json`;
- per repository, a read-only **plan** role and an **apply** role that only the default branch may
  use, each bound to this cluster's address, the target, the repository and the phase;
- their read and write policies: yours, or on Vault Enterprise and OpenBao, generated to reach one
  namespace by path;
- Nojam's own `nojam-server` role and policy, which it uses only to revoke job tokens.

Each job logs in with a JWT that Nojam signs for that job alone, and gets a token that lasts at most
`token_ttl` seconds. Nojam revokes it when the job ends. No long-lived token is stored anywhere.

## Usage

```hcl
module "nojam" {
  source  = "no-jam/nojam/vault"
  version = "~> 1.0"

  issuer          = "https://nojam.example.com"
  public_keys     = [file("nojam-issuer.pub")] # from `nojam keys public`
  cluster_address = "https://vault-dev.example.com:8200"
  target          = "dev"
  github_owner    = "acme"
  repos = {
    payments = {
      read_policy  = file("payments-read.hcl")
      write_policy = file("payments-write.hcl")
    }
  }
}
```

With namespaces (Vault Enterprise or OpenBao), one mount in a parent namespace serves every team:

```hcl
module "nojam" {
  source  = "no-jam/nojam/vault"
  version = "~> 1.0"

  issuer          = "https://nojam.example.com"
  cluster_address = "https://vault.example.com:8200"
  target          = "prod"
  github_owner    = "acme"
  login_namespace = "admin" # null for the root namespace
  repos = {
    team-a = { namespace = "team-a" } # roles team-a-plan and team-a-apply; policies reach admin/team-a only
  }
}
```

The `examples/` folder has both, ready to run. After adding the module, run `tofu providers lock`
(or `terraform providers lock`) and commit the lock file.

## Inputs

| Name | Required | Description |
|---|---|---|
| `issuer` | yes | Nojam's issuer URL (`NOJAM_ISSUER_URL`). Vault checks it against each token's `iss` claim. |
| `cluster_address` | yes | This cluster's address, as Nojam's targets name it. It is the token audience: a token for one cluster is refused by every other. |
| `target` | yes | The Nojam target this cluster serves (`dev`, `prod-eu`, ...). |
| `github_owner` | yes | The organisation or user that owns the repositories. |
| `repos` | yes | The repositories, by name: a `namespace`, or both `read_policy` and `write_policy`. |
| `public_keys` | no | Nojam's public keys (PEM). Given, Vault never contacts Nojam. Empty: Vault fetches the JWKS from the issuer. |
| `default_branch` | no | Only applies of this branch may use the apply roles. Default `main`. |
| `mount_path` | no | The JWT mount's path. Default `jwt-nojam`. |
| `login_namespace` | no | The namespace that holds the mount, roles and policies. Default: the root namespace. |
| `token_ttl` | no | Seconds a job token lasts at most. Default 3600. |
| `server_role` | no | Create the `nojam-server` role. Default `true`. |
| `job_token_cidrs` | no | Networks job tokens may be used from (the runners and Nojam's servers). Default: no binding. |
| `server_token_cidrs` | no | Networks the `nojam-server` tokens may be used from. Default: no binding. |

## Outputs

| Name | Description |
|---|---|
| `mount_path` | The JWT mount's path. |
| `roles` | Each repository's plan and apply role names. |

## Tested

Nojam's own test suite applies this module to real Vault (community and Enterprise) and OpenBao,
logs in as each role, and checks that a team's token is refused in another team's namespace.

More: [Vault setup](https://nojam.io/docs/vault-setup/) and
[Namespaces and vending](https://nojam.io/docs/namespaces/) in Nojam's docs.

## Licence

Apache License 2.0. Copyright 2026 I.M. PR Inc. See `LICENSE`.
