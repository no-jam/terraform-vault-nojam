output "mount_path" {
  value       = vault_jwt_auth_backend.nojam.path
  description = "The JWT auth mount's path."
}

output "roles" {
  value       = { for k in keys(var.repos) : k => { plan = vault_jwt_auth_backend_role.plan[k].role_name, apply = vault_jwt_auth_backend_role.apply[k].role_name } }
  description = "Each repository's plan and apply role names."
}
