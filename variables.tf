variable "issuer" {
  type        = string
  description = "Nojam's issuer URL (NOJAM_ISSUER_URL, by default NOJAM_PUBLIC_URL). Vault checks it against each JWT's iss claim."
}

variable "public_keys" {
  type        = list(string)
  default     = []
  description = "Nojam's public signing keys, as `nojam keys public` prints them (PEM). Given, Vault never contacts Nojam. Empty: Vault fetches them from the issuer's /.well-known/jwks.json."
}

variable "cluster_address" {
  type        = string
  description = "This Vault cluster's address, as targets in runner.yaml name it. It is the JWT audience: a token signed for one cluster is refused by every other."
}

variable "target" {
  type        = string
  description = "The Nojam target this cluster serves (dev, uat, prod-eu, ...), bound into every role."
}

variable "github_owner" {
  type        = string
  description = "The GitHub organisation or user that owns the repositories, as in owner/name."
}

variable "default_branch" {
  type        = string
  default     = "main"
  description = "Only applies of this branch may use the apply roles."
}

variable "mount_path" {
  type        = string
  default     = "jwt-nojam"
  description = "Path of the JWT auth mount (runner.yaml vault.mount; Nojam's default is jwt-nojam)."
}

variable "login_namespace" {
  type        = string
  default     = null
  description = "Vault Enterprise: the namespace that holds the mount, roles and policies (runner.yaml vault.login_namespace), for example \"admin\". Null: the root namespace (and on Vault community, the only one)."
}

variable "repos" {
  type = map(object({
    namespace    = optional(string)
    read_policy  = optional(string)
    write_policy = optional(string)
  }))
  description = <<-EOT
    The repositories Nojam manages on this cluster, by repository name (without the owner).
    - namespace: Vault Enterprise, the child namespace the repository's jobs work in, relative to
      login_namespace (for example "team-a"). The roles are then named <last part>-plan and
      -apply, as Nojam expects, and the default policies reach only that namespace, by path.
    - read_policy, write_policy: the policies' HCL. Required without a namespace; with one they
      default to read/list, and full access, under "<namespace>/*".
  EOT
  validation {
    condition     = alltrue([for k, r in var.repos : r.namespace != null || (r.read_policy != null && r.write_policy != null)])
    error_message = "Each repository needs a namespace, or both read_policy and write_policy."
  }
}

variable "token_ttl" {
  type        = number
  default     = 3600
  description = "Seconds a job token lasts at most; keep it at least NOJAM_JOB_TIMEOUT (default 3600, one hour). Nojam revokes it when the job ends anyway."
}

variable "server_role" {
  type        = bool
  default     = true
  description = "Create the nojam-server role and policy, which Nojam uses to revoke job tokens."
}

variable "job_token_cidrs" {
  type        = list(string)
  default     = []
  description = "Networks job tokens may log in from and be used from: the runners' networks, and Nojam's servers (the server uses a job token once, to wrap it for the sealed hand-over). A stolen token is refused anywhere else. Empty: no binding."
}

variable "server_token_cidrs" {
  type        = list(string)
  default     = []
  description = "Networks the nojam-server role's tokens may log in from and be used from: Nojam's servers. Empty: no binding."
}

variable "approle_roles" {
  type        = list(string)
  default     = []
  description = "Deprecated, for targets that still use auth: approle: the exact AppRole roles Nojam may make secret IDs for, at auth/approle. Never list an application's role. Empty (the default): none."
  validation {
    condition     = alltrue([for r in var.approle_roles : can(regex("^[A-Za-z0-9_.-]+$", r))])
    error_message = "approle_roles takes exact role names, without wildcards or slashes."
  }
}

variable "spiffe_trust_domain" {
  type        = string
  default     = ""
  description = <<-EOT
    The SPIFFE trust domain, when Nojam's server has NOJAM_SPIFFE_TRUST_DOMAIN set (for example
    "acme.internal"). The server's own login token then has the subject
    spiffe://<trust domain>/nojam/server, and the nojam-server role must expect it, or Nojam can
    no longer revoke job tokens. Empty: the subject is "nojam-server". The job roles do not change:
    they keep user_claim = "phase", so SPIFFE adds no Vault clients.
  EOT
  validation {
    condition     = can(regex("^[a-z0-9._-]*$", var.spiffe_trust_domain))
    error_message = "A SPIFFE trust domain has lower-case letters, digits, dots, dashes and underscores only, without spiffe:// (for example acme.internal)."
  }
}

variable "secret_mounts" {
  description = <<-EOT
    Configuration only: the secret engines whose values Nojam's jobs must never read or write, as
    mount path => type. Paths are relative to login_namespace and include any child namespace
    (team-a/secret). Types: kv-v2, kv (version 1), transit, pki, creds (any engine that hands out
    credentials: database, AWS, Azure, Google Cloud, LDAP, SSH). Nojam can still create, configure
    and remove these mounts and their roles. Empty (the default) adds nothing.
  EOT
  type        = map(string)
  default     = {}
  validation {
    condition     = alltrue([for t in values(var.secret_mounts) : contains(["kv-v2", "kv", "transit", "pki", "creds"], t)])
    error_message = "Each secret_mounts type is one of kv-v2, kv, transit, pki or creds."
  }
  validation {
    condition     = alltrue([for m in keys(var.secret_mounts) : can(regex("^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$", m))])
    error_message = "A secret_mounts path is the mount's path without slashes at either end and without wildcards (team-a/secret)."
  }
}
