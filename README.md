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

## Vault clients

Vault Enterprise and HCP Vault bill by client: each identity that logs in counts once a month. Since
1.1 the plan and apply roles use `user_claim = "phase"`, so every plan job on the mount is one
identity and every apply job another. With `nojam-server` that is three clients per JWT mount,
however many jobs run. Each job's ID, repository, commit and target stay in the token's metadata,
which Vault's audit log records.

**Coming from 1.0:** the two roles change in place, and nothing is replaced. 1.0 used
`user_claim = "sub"`, which makes a new identity for every job. Those already made stay in Vault
until you remove them; `nojam vault-entities find` (Nojam 1.3) lists them.

## SPIFFE

If Nojam's server has `NOJAM_SPIFFE_TRUST_DOMAIN` set, set `spiffe_trust_domain` to the same value
(for example `acme.internal`) before Nojam restarts with it. The server's own login token then has
the subject `spiffe://<trust domain>/nojam/server`, and the `nojam-server` role expects exactly
that. Without it, Vault refuses the server's login and Nojam can no longer revoke job tokens.

The job roles do not change. Keep their `user_claim = "phase"`: with SPIFFE on, a job token's `sub`
names the stack, target and phase, so a role with `user_claim = "sub"` would make one Vault client
for each of those. [SPIFFE identities for jobs](https://nojam.io/docs/spiffe/) has the details.

## Configuration only

Nojam's work is Vault's configuration. To keep its job roles away from secret values altogether,
list the secret engines in `secret_mounts`, as mount path => type (`kv-v2`, `kv` for version 1,
`transit`, `pki`, or `creds` for any engine that hands out credentials):

```hcl
secret_mounts = {
  "team-a/secret" = "kv-v2"
  "transit"       = "transit"
  "database"      = "creds"
}
```

The module then adds the policy `nojam-no-secret-values` to every plan and apply role. It refuses
reading and writing KV values and versions, encrypting, decrypting and exporting with Transit,
issuing certificates and handing out credentials. Nojam can still create, configure and remove these
engines and their roles. Vault enforces it, so it holds even if someone took over Nojam's server.

The rules name each mount, because Vault uses the most specific matching rule: a deny rule that
starts with a wildcard would lose to a role's own `team-a/*`. Terraform code that reads or writes a
secret's value then fails with "permission denied". [Configuration only](https://nojam.io/docs/vault-setup/)
in Nojam's docs has the details.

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
| `spiffe_trust_domain` | no | The SPIFFE trust domain, when Nojam's server has `NOJAM_SPIFFE_TRUST_DOMAIN` set. The `nojam-server` role then expects `spiffe://<trust domain>/nojam/server`. Default: none. |
| `secret_mounts` | no | Configuration only: the secret engines whose values Nojam's jobs must never read or write, as mount path => `kv-v2`, `kv`, `transit`, `pki` or `creds`. Default: none. |
| `approle_roles` | no | Deprecated. For targets that still use `auth: approle`: the exact AppRole roles Nojam may make secret IDs for. Default: none. |

## Outputs

| Name | Description |
|---|---|
| `mount_path` | The JWT mount's path. |
| `roles` | Each repository's plan and apply role names. |

## Tested

Nojam's own test suite applies this module to real Vault (community and Enterprise) and OpenBao,
logs in as each role, and checks that a team's token is refused in another team's namespace. With
`spiffe_trust_domain`, it checks that the `nojam-server` role expects exactly the subject Nojam's
server logs in with, on Vault and OpenBao. With `secret_mounts`, and the widest role policy there is
(`path "*"`), it checks on Vault and OpenBao that the apply role is refused every KV read and write,
Transit encryption and key export, and can still change engine settings, write policies, create
Transit keys and mount engines.

More: [Vault setup](https://nojam.io/docs/vault-setup/) and
[Namespaces and vending](https://nojam.io/docs/namespaces/) in Nojam's docs.

## Licence

Apache License 2.0. Copyright 2026 I.M. PR Inc. See `LICENSE`.
