mock_provider "random" {
  mock_resource "random_id" {
    defaults = {
      hex = "a1b2"
    }
  }
}

mock_provider "github" {}

mock_provider "google" {
  mock_resource "google_folder" {
    defaults = {
      name      = "folders/123456789012"
      folder_id = "123456789012"
    }
  }

  mock_resource "google_iam_workload_identity_pool" {
    defaults = {
      name = "projects/111111111111/locations/global/workloadIdentityPools/github-actions-pool"
    }
  }

  mock_resource "google_service_account" {
    defaults = {
      name  = "projects/org-seed-test-001/serviceAccounts/sa-tofu-mock@org-seed-test-001.iam.gserviceaccount.com"
      email = "sa-tofu-mock@org-seed-test-001.iam.gserviceaccount.com"
    }
  }

  mock_resource "google_kms_crypto_key" {
    defaults = {
      id = "projects/org-seed-test-001/locations/us-central1/keyRings/gcp-org-bootstrap-tofu-state/cryptoKeys/tofu-state-key"
    }
  }
}

variables {
  org_id                 = "999888777666"
  billing_account_id     = "01ABCD-23EFGH-45IJKL"
  github_owner           = "x-ruiz"
  bootstrap_name         = "gcp-org-bootstrap"
  kms_key_ring_name      = null
  seed_project_id        = "org-seed-test-001"
  seed_project_name      = "Org Bootstrap Seed"
  seed_folder_key        = null
  state_kms_key_id       = "projects/org-seed-test-001/locations/us-central1/keyRings/gcp-org-bootstrap-tofu-state/cryptoKeys/tofu-state-key"
  load_folders_from_yaml = false

  folders = {
    unified-data-platform = {
      display_name = "unified-data-platform"
      ci = {
        github_repository    = "x-ruiz/playground-cloud-engineering"
        plan_sa_account_id   = "sa-tofu-plan"
        apply_sa_account_id  = "sa-tofu-apply"
        github_var_prefix    = "UDP_GCP"
        folder_id_var_suffix = "PLATFORM_FOLDER_ID"
      }
    }
    ai-platform = {
      display_name = "ai-platform"
      ci = {
        github_repository = "x-ruiz/platform-ai-gcp"
        github_var_prefix = "AI_GCP"
      }
      org_policies = {
        "gcp.resourceLocations" = {
          rules = [{ allowed_values = ["in:us-locations"] }]
        }
      }
    }
    sandbox = {
      display_name        = "sandbox"
      deletion_protection = false
    }
  }

  subfolders = {
    ai-experiments = {
      parent_folder_key = "ai-platform"
      display_name      = "experiments"
    }
  }

  org_policies = {
    "iam.disableServiceAccountKeyCreation" = {
      rules = [{ enforce = true }]
    }
    "storage.uniformBucketLevelAccess" = {
      rules = [{ enforce = true }]
    }
  }
}

# Multi-folder creation, Seed hardening, WIF least privilege, Org Policies, and decoupled GitHub vars
run "multi_folder_hardening_and_org_policies" {
  command = plan

  assert {
    condition     = google_project.seed.project_id == "org-seed-test-001-a1b2" && google_project.seed.org_id == "999888777666" && google_project.seed.auto_create_network == false && google_project.seed.deletion_policy == "PREVENT"
    error_message = "Seed project must append 4-char hex suffix, sit under org_id when seed_folder_key is null, disable auto_create_network, and enforce deletion_policy = PREVENT."
  }

  assert {
    condition     = google_storage_bucket.state.uniform_bucket_level_access == true && google_storage_bucket.state.public_access_prevention == "enforced" && google_storage_bucket.state.force_destroy == false && google_storage_bucket.state.versioning[0].enabled == true
    error_message = "State bucket must enforce UBLA, PAP, versioning, and force_destroy = false."
  }

  assert {
    condition     = google_kms_crypto_key.state.rotation_period == "7776000s"
    error_message = "Cloud KMS state encryption key must configure 90-day automatic rotation."
  }

  assert {
    condition     = length(google_folder.folders) == 3 && google_folder.folders["unified-data-platform"].parent == "organizations/999888777666" && google_folder.folders["sandbox"].deletion_protection == false
    error_message = "All top-level folders must sit under org_id with configured deletion_protection."
  }

  assert {
    condition     = length(google_folder.subfolders) == 1 && google_folder.subfolders["ai-experiments"].display_name == "experiments"
    error_message = "Subfolders must be created under their parent top-level folder."
  }

  assert {
    condition     = google_iam_workload_identity_pool_provider.github.attribute_condition == "assertion.repository in ['x-ruiz/platform-ai-gcp', 'x-ruiz/playground-cloud-engineering']"
    error_message = "WIF OIDC provider must restrict federation strictly to the sorted set of authorized repositories."
  }

  assert {
    condition     = length(google_service_account.folder_plan) == 2 && length(google_service_account.folder_apply) == 2 && google_service_account.folder_plan["unified-data-platform"].account_id == "sa-tofu-plan" && google_service_account.folder_plan["ai-platform"].account_id == "sa-ai-platform-plan"
    error_message = "Only CI-enabled folders should provision plan/apply SAs (sandbox has no CI SAs), honoring custom and derived account IDs."
  }

  assert {
    condition     = endswith(google_service_account_iam_member.folder_wif_apply["unified-data-platform"].member, "/attribute.repository_ref/x-ruiz/playground-cloud-engineering:refs/heads/main") && endswith(google_service_account_iam_member.folder_wif_apply["ai-platform"].member, "/attribute.repository_ref/x-ruiz/platform-ai-gcp:refs/heads/main")
    error_message = "Each folder's apply SA WIF binding must be restricted strictly to its repository and apply branch."
  }

  assert {
    condition     = google_storage_bucket_iam_member.folder_plan_state_viewer["ai-platform"].role == "roles/storage.objectViewer" && google_storage_bucket_iam_member.folder_plan_state_lock["ai-platform"].condition[0].expression == "resource.name.endsWith(\".tflock\")"
    error_message = "Folder plan SAs must have read-only GCS objectViewer plus .tflock-only conditional lock permission."
  }

  assert {
    condition     = google_folder_iam_member.folder_plan_roles["unified-data-platform:roles/serviceusage.serviceUsageConsumer"].role == "roles/serviceusage.serviceUsageConsumer" && google_folder_iam_member.folder_plan_roles["ai-platform:roles/serviceusage.serviceUsageConsumer"].role == "roles/serviceusage.serviceUsageConsumer" && length([for k in keys(google_folder_iam_member.folder_plan_roles) : k if startswith(k, "unified-data-platform:")]) == 3
    error_message = "Every plan SA must hold read-only folder roles viewer, securityReviewer, and serviceUsageConsumer (serviceusage.services.use for user_project_override)."
  }

  assert {
    condition     = length(github_actions_variable.folder_ci) == 14 && contains(keys(github_actions_variable.folder_ci), "unified-data-platform:UDP_GCP_PLATFORM_FOLDER_ID") && contains(keys(github_actions_variable.folder_ci), "ai-platform:AI_GCP_FOLDER_ID") && !contains(keys(github_actions_variable.folder_ci), "unified-data-platform:UDP_GCP_DEV_PROJECT_ID") && !contains(keys(github_actions_variable.folder_ci), "unified-data-platform:UDP_GCP_BUDGET_ALERT_EMAIL")
    error_message = "Org bootstrap must sync 7 org-owned vars per CI folder and never manage platform dev_project_id or budget_alert_email."
  }

  assert {
    condition     = length(google_org_policy_policy.org) == 2 && google_org_policy_policy.org["iam.disableServiceAccountKeyCreation"].spec[0].rules[0].enforce == "TRUE" && length(google_org_policy_policy.folder) == 1 && google_org_policy_policy.folder["ai-platform:gcp.resourceLocations"].spec[0].rules[0].values[0].allowed_values[0] == "in:us-locations"
    error_message = "Org-level and folder-level Organization Policies must render boolean and list constraints accurately."
  }
}

run "single_repo_wif_condition_backward_compatible" {
  command = plan

  variables {
    seed_folder_key   = "unified-data-platform"
    seed_project_name = "UDP Seed"
    kms_key_ring_name = "unified-data-platform-tofu-state"
    subfolders        = {}
    org_policies      = {}
    folders = {
      unified-data-platform = {
        display_name = "unified-data-platform"
        ci = {
          github_repository    = "x-ruiz/playground-cloud-engineering"
          plan_sa_account_id   = "sa-tofu-plan"
          apply_sa_account_id  = "sa-tofu-apply"
          github_var_prefix    = "UDP_GCP"
          folder_id_var_suffix = "PLATFORM_FOLDER_ID"
        }
      }
    }
  }

  assert {
    condition     = google_iam_workload_identity_pool_provider.github.attribute_condition == "assertion.repository == 'x-ruiz/playground-cloud-engineering'"
    error_message = "Single-repo configuration must keep exact equality attribute_condition for backward compatibility."
  }

  assert {
    condition     = google_project.seed.org_id == null && google_project.seed.folder_id == "123456789012" && google_kms_key_ring.state.name == "unified-data-platform-tofu-state"
    error_message = "seed_folder_key and kms_key_ring_name overrides must preserve existing live Seed project and KeyRing placement."
  }
}

run "zero_repos_wif_fails_closed" {
  command = plan

  variables {
    folders      = {}
    subfolders   = {}
    org_policies = {}
  }

  assert {
    condition     = google_iam_workload_identity_pool_provider.github.attribute_condition == "false"
    error_message = "WIF OIDC provider must fail closed when no repositories are authorized."
  }
}

run "load_checked_in_folders_yaml_manifests" {
  command = plan

  variables {
    load_folders_from_yaml = true
    folders                = {}
    subfolders             = {}
    org_policies           = {}
  }

  assert {
    condition     = contains(keys(google_folder.folders), "unified-data-platform") && google_folder.folders["unified-data-platform"].display_name == "unified-data-platform" && google_service_account.folder_plan["unified-data-platform"].account_id == "sa-tofu-plan" && google_service_account.folder_apply["unified-data-platform"].account_id == "sa-tofu-apply" && contains(keys(github_actions_variable.folder_ci), "unified-data-platform:UDP_GCP_PLATFORM_FOLDER_ID")
    error_message = "Checked-in folders/*.yaml manifests must load cleanly and wire WIF, SAs, and GitHub Actions variables."
  }
}

run "reject_non_numeric_org_id" {
  command = plan

  variables {
    org_id = "org-invalid"
  }

  expect_failures = [var.org_id]
}

run "reject_invalid_folder_repo_format" {
  command = plan

  variables {
    subfolders = {}
    folders = {
      bad-repo = {
        display_name = "bad-repo"
        ci = {
          github_repository = "not-owner-slash-repo"
        }
      }
    }
  }

  expect_failures = [var.folders]
}

# ---- Spec 01 REQ-08 / TC-008: optional org CI GitHub App -------------------------------

run "ci_github_app_disabled_by_default" {
  command = plan

  # Explicit null: `tofu test` also loads a local (gitignored) terraform.tfvars that may set it.
  variables {
    ci_github_app_dir = null
  }

  assert {
    condition     = length(github_actions_variable.ci_app_id) == 0 && length(github_actions_secret.ci_app_private_key) == 0
    error_message = "With ci_github_app_dir = null, no CI App variables or secrets may be managed."
  }
}

run "ci_github_app_synced_per_ci_folder" {
  command = plan

  variables {
    subfolders        = {}
    org_policies      = {}
    ci_github_app_dir = "./tests/fixtures/ci_app"
    folders = {
      unified-data-platform = {
        display_name = "unified-data-platform"
        ci = {
          github_repository    = "x-ruiz/playground-cloud-engineering"
          plan_sa_account_id   = "sa-tofu-plan"
          apply_sa_account_id  = "sa-tofu-apply"
          github_var_prefix    = "UDP_GCP"
          folder_id_var_suffix = "PLATFORM_FOLDER_ID"
        }
      }
      shared-repo-folder = {
        display_name = "shared-repo-folder"
        ci = {
          github_repository = "x-ruiz/playground-cloud-engineering"
          github_var_prefix = "SHARED"
        }
      }
      no-sync-folder = {
        display_name = "no-sync-folder"
        ci = {
          github_repository = "x-ruiz/platform-ai-gcp"
          sync_github_vars  = false
        }
      }
    }
  }

  assert {
    condition     = github_actions_variable.ci_app_id["unified-data-platform"].variable_name == "UDP_GCP_CI_APP_ID" && github_actions_variable.ci_app_id["unified-data-platform"].value == "1234567" && github_actions_variable.ci_app_id["unified-data-platform"].repository == "playground-cloud-engineering"
    error_message = "CI App id must be synced as <PREFIX>_CI_APP_ID on the folder's repository."
  }

  assert {
    condition     = github_actions_secret.ci_app_private_key["unified-data-platform"].secret_name == "UDP_GCP_CI_APP_PRIVATE_KEY" && github_actions_secret.ci_app_private_key["shared-repo-folder"].secret_name == "SHARED_CI_APP_PRIVATE_KEY"
    error_message = "CI App private key must be synced as <PREFIX>_CI_APP_PRIVATE_KEY per CI folder."
  }

  assert {
    condition     = !contains(keys(github_actions_variable.ci_app_id), "no-sync-folder") && !contains(keys(github_actions_secret.ci_app_private_key), "no-sync-folder")
    error_message = "Folders with sync_github_vars = false must not receive CI App credentials."
  }

  assert {
    condition     = length(github_actions_variable.folder_ci) == 14
    error_message = "The 7 org-owned variables per CI folder must stay unchanged when the CI App is enabled."
  }
}

run "reject_ci_app_dir_with_non_numeric_app_id" {
  command = plan

  variables {
    ci_github_app_dir = "./tests/fixtures/ci_app_bad_app_id"
  }

  expect_failures = [var.ci_github_app_dir]
}

run "reject_missing_ci_app_dir" {
  command = plan

  variables {
    ci_github_app_dir = "./tests/fixtures/does-not-exist"
  }

  expect_failures = [var.ci_github_app_dir]
}

# ---- Spec 01 REQ-05 / TC-009: plan SA Day-0 create-only state binding --------------------

run "plan_sa_day0_state_create_only" {
  command = plan

  variables {
    subfolders   = {}
    org_policies = {}
    folders = {
      unified-data-platform = {
        display_name = "unified-data-platform"
        ci = {
          github_repository = "x-ruiz/platform-unified-data"
          github_var_prefix = "UDP_GCP"
        }
      }
      custom-prefix-folder = {
        display_name = "custom-prefix-folder"
        ci = {
          github_repository = "x-ruiz/platform-other"
          state_prefix      = "teams/other/"
        }
      }
    }
  }

  assert {
    condition     = google_storage_bucket_iam_member.folder_plan_state_bootstrap["unified-data-platform"].role == "roles/storage.objectCreator"
    error_message = "Day-0 state binding must be create-only (roles/storage.objectCreator cannot overwrite or delete)."
  }

  assert {
    condition = alltrue([
      strcontains(google_storage_bucket_iam_member.folder_plan_state_bootstrap["unified-data-platform"].condition[0].expression, "/objects/envs/"),
      strcontains(google_storage_bucket_iam_member.folder_plan_state_bootstrap["unified-data-platform"].condition[0].expression, "endsWith(\"/default.tfstate\")"),
      strcontains(google_storage_bucket_iam_member.folder_plan_state_bootstrap["custom-prefix-folder"].condition[0].expression, "/objects/teams/other/"),
    ])
    error_message = "Day-0 state binding must be scoped to default.tfstate under each folder's state_prefix (default envs/)."
  }

  assert {
    condition     = google_storage_bucket_iam_member.folder_plan_state_viewer["unified-data-platform"].role == "roles/storage.objectViewer"
    error_message = "Plan SA read access to state must remain objectViewer."
  }
}

run "reject_invalid_state_prefix" {
  command = plan

  variables {
    folders = {
      bad-prefix = {
        display_name = "bad-prefix"
        ci = {
          github_repository = "x-ruiz/platform-bad"
          state_prefix      = "/envs"
        }
      }
    }
  }

  expect_failures = [var.folders]
}

run "general_projects_folder_and_project" {
  command = plan

  variables {
    load_folders_from_yaml = true
    folders                = {}
    subfolders             = {}
    org_policies           = {}
  }

  assert {
    condition     = google_folder.folders["general-projects"].display_name == "general-projects" && google_folder.folders["general-projects"].deletion_protection == true
    error_message = "The general-projects folder must load from folders/general-projects.yaml with deletion protection."
  }

  assert {
    condition     = google_project.general["oauth-central"].project_id == "oauth-central-a1b2" && google_project.general["oauth-central"].auto_create_network == false && google_project.general["oauth-central"].deletion_policy == "PREVENT" && google_project.general["oauth-central"].labels["environment"] == "general" && !contains(keys(google_project.general), "gre-compass")
    error_message = "Declared projects must get the suffix, no default network, PREVENT and mandatory labels."
  }

  assert {
    condition     = contains(keys(google_project_service.general), "oauth-central:secretmanager.googleapis.com")
    error_message = "Listed services must be enabled on the project."
  }
}

run "reject_invalid_project_prefix" {
  command = plan

  variables {
    projects = {
      bad = { folder_key = "ai-platform", display_name = "Bad Project", project_id_prefix = "Bad_Prefix" }
    }
  }

  expect_failures = [google_project.general]
}

run "reject_project_in_unknown_folder" {
  command = plan

  variables {
    projects = {
      lost = { folder_key = "does-not-exist", display_name = "Lost Project", project_id_prefix = "lost-project" }
    }
  }

  expect_failures = [google_project.general]
}

# ---- Spec 04: unified-app-platform folder and CI identity ------------------------------

run "unified_app_platform_folder_and_ci" {
  command = plan

  variables {
    load_folders_from_yaml = true
    folders                = {}
    subfolders             = {}
    org_policies           = {}
  }

  assert {
    condition     = google_folder.folders["unified-app-platform"].display_name == "unified-app-platform" && google_folder.folders["unified-app-platform"].deletion_protection == true
    error_message = "The unified-app-platform folder must load with deletion protection (TC-001)."
  }

  assert {
    condition     = contains(keys(google_service_account.folder_plan), "unified-app-platform") && contains(keys(google_service_account.folder_apply), "unified-app-platform")
    error_message = "The folder must get plan and apply service accounts (TC-002)."
  }

  assert {
    condition     = contains(keys(github_actions_variable.folder_ci), "unified-app-platform:UAP_GCP_PLATFORM_FOLDER_ID") && contains(keys(github_actions_variable.folder_ci), "unified-app-platform:UAP_GCP_WIF_PROVIDER")
    error_message = "Variables with prefix UAP_GCP must be synced (TC-004)."
  }
}
