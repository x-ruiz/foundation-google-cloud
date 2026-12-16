# Spec 02: general-purpose projects declared in folders/*.yaml (`projects:`) or var.projects.
locals {
  yaml_projects = merge([
    for folder_key, raw in local.yaml_folders_raw : {
      for key, p in try(raw.projects, {}) : key => {
        folder_key        = folder_key
        display_name      = p.display_name
        project_id_prefix = p.project_id_prefix
        services          = toset(try(p.services, []))
        labels            = try(p.labels, {})
        deletion_policy   = try(p.deletion_policy, "PREVENT")
      }
    }
  ]...)

  effective_projects = merge(local.yaml_projects, var.projects)

  project_services = merge([
    for key, p in local.effective_projects : {
      for svc in p.services : "${key}:${svc}" => { project_key = key, service = svc }
    }
  ]...)
}

resource "random_id" "general_project_suffix" {
  for_each = local.effective_projects

  byte_length = 2
}

resource "google_project" "general" {
  for_each = local.effective_projects

  name                = each.value.display_name
  project_id          = "${each.value.project_id_prefix}-${random_id.general_project_suffix[each.key].hex}"
  folder_id           = google_folder.folders[each.value.folder_key].folder_id
  billing_account     = var.billing_account_id
  auto_create_network = false
  deletion_policy     = each.value.deletion_policy
  labels = merge(each.value.labels, {
    managed_by  = "opentofu"
    platform    = var.bootstrap_name
    environment = "general"
    cost_center = var.cost_center
  })

  lifecycle {
    precondition {
      condition     = can(regex("^[a-z][a-z0-9-]{2,23}[a-z0-9]$", each.value.project_id_prefix))
      error_message = "project_id_prefix must be 4-25 lowercase letters, digits or hyphens, starting with a letter."
    }

    precondition {
      condition     = length(each.value.display_name) >= 4 && length(each.value.display_name) <= 30
      error_message = "Project display_name must be 4-30 characters."
    }

    precondition {
      condition     = contains(keys(local.effective_folders), each.value.folder_key)
      error_message = "Each project's folder_key must match a key defined in folders/*.yaml or var.folders."
    }

    precondition {
      condition     = alltrue([for s in each.value.services : can(regex("^[a-z0-9-]+\\.googleapis\\.com$", s))])
      error_message = "Every service must be an API name ending in .googleapis.com."
    }
  }
}

resource "google_project_service" "general" {
  for_each = local.project_services

  project            = google_project.general[each.value.project_key].project_id
  service            = each.value.service
  disable_on_destroy = false
}
