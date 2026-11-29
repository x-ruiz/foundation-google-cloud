locals {
  # Only Org/Bootstrap-owned variables are synced here.
  # Platform/environment-specific variables (e.g., dev project IDs, budget alert emails)
  # belong in each downstream platform repository (e.g., infra/platform & infra/envs).
  folder_github_variables = merge([
    for folder_key, cfg in local.ci_folders : cfg.sync_github_vars ? {
      for suffix, val in {
        WIF_PROVIDER               = google_iam_workload_identity_pool_provider.github.name
        PLAN_SA                    = google_service_account.folder_plan[folder_key].email
        APPLY_SA                   = google_service_account.folder_apply[folder_key].email
        STATE_BUCKET               = google_storage_bucket.state.name
        STATE_KMS_KEY_ID           = google_kms_crypto_key.state.id
        (cfg.folder_id_var_suffix) = google_folder.folders[folder_key].name
        BILLING_ACCOUNT_ID         = var.billing_account_id
        } : "${folder_key}:${cfg.github_var_prefix}_${suffix}" => {
        owner         = split("/", cfg.github_repository)[0]
        repository    = split("/", cfg.github_repository)[1]
        variable_name = "${cfg.github_var_prefix}_${suffix}"
        value         = val
      }
    } : {}
  ]...)
}

resource "github_actions_variable" "folder_ci" {
  for_each = local.folder_github_variables

  repository    = each.value.repository
  variable_name = each.value.variable_name
  value         = each.value.value

  lifecycle {
    precondition {
      condition     = each.value.owner == var.github_owner
      error_message = "ci.github_repository owner must match var.github_owner when sync_github_vars is true."
    }
  }
}

# Spec 01 REQ-08: optional org CI GitHub App. Workflows mint short-lived installation tokens
# from it (PRs opened with GITHUB_TOKEN never trigger pull_request workflows).
# How the App id/key are copied into each CI repo: see the diagram in README.md
# ("CI GitHub App (Optional: PRs from CI That Trigger CI)").
locals {
  # Parsed ~/.config/gh-bot/<bot>/app.json (written by github-bot-identity create_app.py + `gh-bot <bot> whoami`):
  #   {
  #     app_id          = 5974927
  #     slug            = "x-ruiz-promotion"
  #     owner           = "x-ruiz"
  #     html_url        = "https://github.com/apps/x-ruiz-promotion"
  #     installation_id = 187040340
  #   }
  ci_app_config = var.ci_github_app_dir == null ? null : jsondecode(file("${pathexpand(var.ci_github_app_dir)}/app.json"))

  # One entry per CI folder with sync_github_vars = true (folders with sync off are skipped), e.g.:
  #   {
  #     "unified-data-platform" = {
  #       owner      = "x-ruiz"
  #       repository = "playground-cloud-engineering"
  #       prefix     = "UDP_GCP"   # -> UDP_GCP_CI_APP_ID / UDP_GCP_CI_APP_PRIVATE_KEY
  #     }
  #   }
  ci_app_folders = var.ci_github_app_dir == null ? {} : {
    for folder_key, cfg in local.ci_folders : folder_key => {
      owner      = split("/", cfg.github_repository)[0]
      repository = split("/", cfg.github_repository)[1]
      prefix     = cfg.github_var_prefix
    } if cfg.sync_github_vars
  }
  # One installation association per repository, even if several folders share it, e.g.:
  #   toset(["playground-cloud-engineering"])
  ci_app_repositories = toset([for f in local.ci_app_folders : f.repository])
}

# Copy flow (README.md diagram): app.json app_id -> <PREFIX>_CI_APP_ID variable, private-key.pem ->
# <PREFIX>_CI_APP_PRIVATE_KEY secret (one pair per entry in local.ci_app_folders), and the App
# installation is extended to each repository in local.ci_app_repositories.
resource "github_actions_variable" "ci_app_id" {
  for_each = local.ci_app_folders

  repository    = each.value.repository
  variable_name = "${each.value.prefix}_CI_APP_ID"
  value         = tostring(local.ci_app_config.app_id)

  lifecycle {
    precondition {
      condition     = each.value.owner == var.github_owner
      error_message = "ci.github_repository owner must match var.github_owner when ci_github_app_dir is set."
    }
  }
}

resource "github_actions_secret" "ci_app_private_key" {
  for_each = local.ci_app_folders

  repository  = each.value.repository
  secret_name = "${each.value.prefix}_CI_APP_PRIVATE_KEY"
  value       = sensitive(file("${pathexpand(var.ci_github_app_dir)}/private-key.pem"))
}

resource "github_app_installation_repository" "ci_app" {
  for_each = local.ci_app_repositories

  installation_id = tostring(local.ci_app_config.installation_id)
  repository      = each.value
}
