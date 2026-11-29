# Spec 01: GCP Org Bootstrap, Multi-Folder Governance, KMS State & Keyless WIF

| Field | Value |
| :--- | :--- |
| **Status** | `Approved` *(Graduated from `playground-cloud-engineering/platform_unified_data_gcp`)* |
| **Owner** | Xavier Ruiz |
| **Component** | `platform-gcp-org-bootstrap/` root module + `scripts/bootstrap_init.sh` |
| **Stack** | OpenTofu `>= 1.8.0, < 2.0.0` · `hashicorp/google ~> 6.0` · `hashicorp/random ~> 3.6` · `integrations/github ~> 6.0` |
| **Archetype / Tier** | Infrastructure-as-Code & GitOps (Org Bootstrap & Landing Zone) · Full Spec (`8 REQs`, `9 TCs`) |

---

## 1. Overview & Design

### TL;DR
Before any downstream platform or workload repository can deploy environments autonomously via GitOps, a GCP Organization needs a hardened bootstrap foundation. This spec establishes the Organization Seed project, client-side Cloud KMS-encrypted GCS remote state, declarative two-tier GCP Folders and Organization Policies, an org-wide keyless GitHub OIDC Workload Identity Federation (WIF) pool with isolated per-folder CI Service Accounts, and 7 org-owned GitHub Actions variables per CI folder—automated through a safe local preflight script.

### Architecture

```mermaid
%%{init: {"theme": "base", "themeCSS": "svg { background-color: #09090B !important; border-radius: 8px; }", "themeVariables": {"darkMode": true, "background": "#09090B", "mainBkg": "#18181B", "textColor": "#F4F4F5", "primaryColor": "#18181B", "primaryTextColor": "#F4F4F5", "primaryBorderColor": "#7C3AED", "lineColor": "#A855F7", "secondaryColor": "#16141F", "tertiaryColor": "#0F0F14", "edgeLabelBackground": "#18181B", "clusterBkg": "#0F0F14", "clusterBorder": "#52525B", "titleColor": "#D8B4FE", "fontFamily": "Inter, ui-sans-serif, system-ui, -apple-system, sans-serif", "fontSize": "13px"}, "flowchart": {"curve": "basis", "nodeSpacing": 42, "rankSpacing": 56, "padding": 14}}}%%
flowchart TB
    Preflight(["scripts/bootstrap_init.sh\nAuto-Discovery · Base Org IAM\nSafe tfvars Scaffolding"])

    subgraph OrgZone["GCP Organization Bootstrap (Root Module)"]
        OrgRoot["GCP Organization\norg_policies · Org Scope"]

        subgraph SeedZone["Seed Project & Encrypted Remote State"]
            SeedProj["Org Seed Project\nRandom -xxxx · PREVENT\nNo Default VPC · Bootstrap APIs"]
            StateBucket[("GCS Remote State Bucket\nVersioned · UBLA · PAP\n10v/30d · prevent_destroy")]
            KMSKey{"Cloud KMS KeyRing & Key\n90d Rotation · gcp_kms\nEnforced aes_gcm State"}
        end

        subgraph GovZone["Multi-Folder Hierarchy & Keyless CI"]
            WIFPool{"Org WIF Pool & GitHub OIDC\nAllowlisted Repos Only\nFail-Closed if Empty"}
            Folders["var.folders & var.subfolders\n2-Tier Folder Hierarchy\nPer-Folder org_policies"]
            PlanSA["Per-Folder Plan SA\nRead-Only PR Plan\n.tflock + Day-0 State Create-Only"]
            ApplySA["Per-Folder Apply SA\nBranch-Gated Apply\nFolder-Scoped IAM Only"]
        end
    end

    GHRepo(["Downstream GitHub Repos\n7 Org-Owned Variables\nZero Static JSON Keys"])

    Preflight ==>|"init / plan / apply"| SeedProj
    OrgRoot -->|"parents"| Folders
    OrgRoot -.->|"org root or seed_folder_key"| SeedProj
    SeedProj ==>|"hosts"| StateBucket
    SeedProj ==>|"hosts"| KMSKey
    SeedProj ==>|"hosts"| WIFPool
    KMSKey ==>|"encrypts state & plan"| StateBucket
    GHRepo ==>|"OIDC JWT"| WIFPool
    WIFPool -->|"repo match"| PlanSA
    WIFPool ==>|"repo + apply_branch"| ApplySA
    PlanSA -.->|"read-only + quota consumer"| Folders
    ApplySA ==>|"folder-scoped apply"| Folders
    SeedProj -.->|"syncs 7 repo vars"| GHRepo

    classDef core fill:#2E1065,stroke:#A855F7,stroke-width:2px,color:#F5F3FF
    classDef service fill:#18181B,stroke:#7C3AED,stroke-width:1.5px,color:#F4F4F5
    classDef store fill:#09090B,stroke:#C084FC,stroke-width:1.5px,color:#EDE9FE
    classDef external fill:#27272A,stroke:#71717A,stroke-width:1.5px,color:#E4E4E7
    classDef guard fill:#3B0764,stroke:#E879F9,stroke-width:2px,stroke-dasharray:5 3,color:#FAF5FF

    class SeedProj,Folders core
    class OrgRoot,PlanSA,ApplySA service
    class StateBucket store
    class Preflight,GHRepo external
    class KMSKey,WIFPool guard

    style OrgZone fill:#0F0F14,stroke:#52525B,stroke-width:1.5px,color:#D8B4FE
    style SeedZone fill:#16141F,stroke:#6D28D9,stroke-width:1.25px,stroke-dasharray:4 3,color:#C4B5FD
    style GovZone fill:#16141F,stroke:#6D28D9,stroke-width:1.25px,stroke-dasharray:4 3,color:#C4B5FD
```

### Key Design Decisions
- **Keyless OIDC federation with fail-closed allowlist:** One org-wide WIF pool federates only explicitly configured GitHub repositories and rejects all tokens (`"false"`) when empty, eliminating static JSON keys.
- **Strict folder-scoped dual CI identities:** Each CI-enabled folder receives a read-only `plan` SA and a branch-gated `apply` SA (`refs/heads/<apply_branch>`) with zero Organization-level IAM roles.
- **Enforced client-side KMS state encryption:** Native OpenTofu `gcp_kms` + `aes_gcm` encryption (`enforced = true`) protects remote state and plans without permitting plaintext fallback.
- **Clean Org vs. Platform ownership boundary:** Org bootstrap manages strictly the 7 org-owned GitHub variables per CI folder while leaving environment project IDs and budget alert emails to downstream platform repositories.
- **Optional org CI GitHub App instead of PATs:** Tokens minted from a least-privilege GitHub App (created with the shared `github-bot-identity` skill) let CI open PRs that trigger downstream checks (the default `GITHUB_TOKEN` cannot), with no personal token to create, rotate, or set by hand.

### Done Looks Like
- `tofu fmt -check -recursive`, `tofu validate`, `tflint --recursive`, `trivy config` (`HIGH,CRITICAL`), offline `tofu test`, and `scripts/test_bootstrap_init.sh` all exit `0`.
- Live apply produces an encrypted GCS state object with zero diff on re-plan, and `TC-001`–`TC-009` pass.

---

## 2. Scope

### In Scope
- Automate local preflight setup (`scripts/bootstrap_init.sh`) with offline mocked tests (`scripts/test_bootstrap_init.sh`) covering metadata auto-discovery, base Org IAM bindings, Billing/ADC checks, safe `terraform.tfvars` preservation, and OpenTofu execution.
- Provision the hardened Org Seed project under `org_id` (or optional `seed_folder_key`), linked to `billing_account_id`, with required bootstrap APIs including `orgpolicy.googleapis.com`.
- Provision a hardened GCS remote state bucket paired with a Cloud KMS KeyRing and 90-day-rotating CryptoKey driving enforced OpenTofu `gcp_kms` + `aes_gcm` state and plan encryption.
- Manage a declarative two-tier GCP Folder hierarchy (`var.folders` + optional `var.subfolders`) with configurable deletion protection and opt-in Organization/Folder Policies.
- Provision an org-wide GitHub OIDC WIF pool, optional per-folder dual CI Service Accounts (`plan` and `apply`) with folder-scoped IAM, and strictly the 7 org-owned GitHub Actions variables per CI folder when `sync_github_vars = true`.
- When `ci_github_app_dir` points at an org CI GitHub App's credentials (created by the `github-bot-identity` skill), sync its id and private key to each synced CI repository.

### Out of Scope (Non-Goals)
- **Workload & environment projects:** Environment projects (`dev`/`uat`/`prod`), VPCs, budgets, and platform-specific GitHub variables (`*_DEV_PROJECT_ID`, `*_BUDGET_ALERT_EMAIL`) belong exclusively in downstream platform repositories.
- **Static credentials:** Zero `google_service_account_key` resources or long-lived GCP JSON secrets anywhere in code or CI.
- **Data-layer workloads:** BigQuery, BigLake, Dataproc, Composer, and medallion buckets belong in downstream platform repositories.
- **Creating GitHub Apps:** GitHub exposes no API for it, so creation and the first install use the shared `github-bot-identity` skill (`promotion` preset), not this repository.
- **CI App repository access:** Which repositories the App's installation covers is set in GitHub (currently all repositories). Installation endpoints reject the operator's `gh` OAuth token, and scoping is deferred to centralized repository onboarding.
- **One-time state migration mechanics:** Any temporary state-adoption shims belong in migration runbooks/PRs, not this evergreen contract.

---

## 3. Functional Requirements

Exact parameter names, defaults, and constraints live once in **Section 4**.

### Foundation, State & Governance

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-01` | Toolchain & version pinning | Prevents provider drift and guarantees reproducible applies | Pin OpenTofu `>= 1.8.0, < 2.0.0`, `google ~> 6.0`, `random ~> 3.6`, `github ~> 6.0`, and commit `.terraform.lock.hcl` |
| `REQ-02` | Org Seed project & folder hierarchy | Isolates bootstrap state from workloads and structures downstream platforms | Provision hardened Seed project (no default VPC, random `-xxxx`, `PREVENT`, mandatory labels, bootstrap APIs) + 2-tier folders with deletion protection |
| `REQ-03` | Hardened state bucket & KMS encryption | Protects remote state from deletion, public exposure, or plaintext storage | Versioned GCS bucket (UBLA, PAP enforced, 10v/30d noncurrent retention, `prevent_destroy`) + 90d-rotating KMS key enforcing `gcp_kms` + `aes_gcm` |
| `REQ-04` | Declarative Org & Folder policies | Codifies GCP guardrails while remaining opt-in by default | Manage boolean, list, and conditional Organization Policies across Org, Folder, and Subfolder scopes |

### Keyless Federation, GitHub Sync & Preflight

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-05` | Keyless Org WIF & dual per-folder CI SAs | Eliminates static keys and isolates CI blast radius per folder and branch | One org-wide WIF Pool & GitHub OIDC Provider allowlisting configured repos (failing closed when empty) + per-folder read-only `plan` and branch-gated `apply` SAs |
| `REQ-06` | Org-owned GitHub Actions variables | Delivers bootstrap coordinates to downstream repos without owning platform env vars | When `sync_github_vars = true`, manage strictly the 7 org-owned GitHub Actions variables per CI folder (§4.1) |
| `REQ-07` | Automated bootstrap preflight script | Prevents manual CLI mistakes while preserving hand-edited multi-folder configs | `scripts/bootstrap_init.sh` validates tools/inputs, binds base Org IAM (§4.4), verifies Billing & ADC, preserves existing `terraform.tfvars` by default, and runs OpenTofu |
| `REQ-08` | Optional org CI GitHub App | Lets CI open PRs that trigger downstream checks without personal tokens | OpenTofu reads the App's `github-bot-identity` credentials dir (`ci_github_app_dir`), and syncs its id/key to every synced CI repo (§4.1) |

---

## 4. Contract & Blueprint

### 4.1 Provisioned Core Resources & GitHub Variables

| Resource | Contract & Guardrails |
| :--- | :--- |
| **Org Seed Project** | Under `org_id` or `seed_folder_key`; random `-xxxx` suffix; no default VPC; bootstrap APIs incl. `orgpolicy.googleapis.com`; mandatory labels; `deletion_policy = "PREVENT"` |
| **GCS Remote State Bucket** | Versioning enabled; UBLA; PAP `enforced`; noncurrent retention (10 versions / 30 days); `force_destroy = false`; `prevent_destroy = true` |
| **Cloud KMS KeyRing & Key** | 90-day rotation; `prevent_destroy = true`; drives OpenTofu `gcp_kms` + `aes_gcm` (`enforced = true`) |
| **Multi-Folder Hierarchy** | Top-level `var.folders` + 2nd-level `var.subfolders`; `deletion_protection = true` default; opt-in Organization Policies (`{}` default) |
| **Org WIF Pool & OIDC** | Single org-wide pool + GitHub OIDC provider; allowlists configured repos and fails closed (`"false"`) when empty |
| **GitHub Actions Variables** | Strictly 7 per CI folder (`sync_github_vars = true`): `<PREFIX>_WIF_PROVIDER`, `_PLAN_SA`, `_APPLY_SA`, `_STATE_BUCKET`, `_STATE_KMS_KEY_ID`, `_<FOLDER_ID_SUFFIX>`, `_BILLING_ACCOUNT_ID` |
| **CI GitHub App (optional)** | When `ci_github_app_dir` is set, per synced CI folder: variable `<PREFIX>_CI_APP_ID`, secret `<PREFIX>_CI_APP_PRIVATE_KEY`; App permissions `contents`/`pull_requests: write`, `metadata: read`, no webhooks |
| **Preflight Script** | Supports default run, `--dry-run` (zero mutations), `--skip-apply`, `--auto-approve`, and `--overwrite-tfvars` |

### 4.2 Root Module Inputs

| Input | Type | Default | Constraint |
| :--- | :--- | :--- | :--- |
| `org_id` | `string` | *required* | Numeric GCP Org ID (`^[0-9]+$`) |
| `billing_account_id` | `string` | *required* | `^[A-Z0-9]{6}-[A-Z0-9]{6}-[A-Z0-9]{6}$` |
| `github_owner` | `string` | *required* | GitHub org or username owning CI repositories |
| `bootstrap_name` | `string` | `"gcp-org-bootstrap"` | Lowercase slug for labels & default KMS KeyRing |
| `kms_key_ring_name` | `string` | `null` | Optional override for adopting an existing live KeyRing |
| `seed_project_id` | `string` | *required* | Base prefix (4–25 chars); `-xxxx` suffix appended |
| `seed_project_name` | `string` | `"Org Bootstrap Seed"` | Display name (4–30 chars) |
| `seed_folder_key` | `string` | `null` | Optional key in `var.folders` (defaults to Org root) |
| `region` | `string` | `"us-central1"` | Primary GCP region for Seed bucket & KMS |
| `cost_center` | `string` | `"platform-engineering"` | Mandatory `cost_center` label value |
| `state_kms_key_id` | `string` | *required* | Cloud KMS CryptoKey ID for `gcp_kms` encryption |
| `folders` | `map(object)` | `{}` | Top-level folders with optional `ci` (incl. `state_prefix`, default `"envs/"`, lowercase segments ending `/`) & `org_policies` |
| `subfolders` | `map(object)` | `{}` | 2nd-level folders with optional `org_policies` |
| `org_policies` | `map(object)` | `{}` | Organization-level policy rules |
| `ci_github_app_dir` | `string` | `null` | `github-bot-identity` dir (e.g. `~/.config/gh-bot/promotion`) with `app.json` (numeric `app_id`) and `private-key.pem` |

### 4.3 Root Module Outputs

| Output | Format / Value | Consumer |
| :--- | :--- | :--- |
| `seed_project_id` | Provisioned Seed GCP project ID (with `-xxxx`) | Diagnostics & state audit |
| `state_bucket_name` | Seed GCS remote state bucket name | Downstream Terragrunt & GitHub vars |
| `kms_key_id` | Cloud KMS CryptoKey resource ID | OpenTofu `gcp_kms` & GitHub vars |
| `wif_provider_name` | Org WIF GitHub OIDC provider resource name | Downstream GitHub Actions workflows |
| `folder_ids` | Map of top-level folder IDs (`folders/<id>`) | Downstream platform stacks & GitHub vars |
| `subfolder_ids` | Map of 2nd-level subfolder IDs (`folders/<id>`) | Sub-domain platform stacks |
| `folder_ci_identities` | Map of per-folder `plan` & `apply` SA emails | Downstream GitHub Actions & audit |

### 4.4 IAM & WIF Principal Matrix

| Principal & Condition | Scope | Assigned Roles | Purpose |
| :--- | :--- | :--- | :--- |
| `folder_plan[k]` (`repository == ci.github_repository`) | Target Folder `k` | `viewer`, `iam.securityReviewer`, `serviceusage.serviceUsageConsumer` (configurable) | Read-only PR plan + API quota billing to env projects |
| `folder_plan[k]` (same repo) | State Bucket & KMS | `storage.objectViewer`, conditional `.tflock`-only `objectUser`, conditional create-only `objectCreator` on `<ci.state_prefix>…/default.tfstate`, `cloudkms.cryptoKeyEncrypterDecrypter` | Encrypted state init + lock handling; on Day-0 `tofu init` may **create** a missing empty state, but can never overwrite or delete existing state |
| `folder_apply[k]` (`repository_ref == <repo>:refs/heads/<apply_branch>`) | Target Folder `k` | `projectCreator`, `projectDeleter`, `projectIamAdmin`, `compute.networkAdmin`, `serviceUsageAdmin`, `monitoring.notificationChannelEditor` (configurable) | Provision env projects & infra inside folder `k` only |
| `folder_apply[k]` (same branch) | Billing, Bucket & KMS | Optional `billing.user`/`billing.costsManager`, `storage.objectUser`, `cloudkms.cryptoKeyEncrypterDecrypter` | Link projects, manage budgets & write encrypted state |
| Local Operator (`bootstrap_init.sh`) | Organization | `folderAdmin`, `projectCreator`, `billing.admin`, `orgpolicy.policyAdmin` | One-time Org bootstrap execution |

---

## 5. Invariants & Failure Modes

### Key Invariants
- **Zero Org-wide CI blast radius:** No folder CI Service Account holds Organization-level IAM roles, and WIF fails closed (`"false"`) when no repositories are authorized.
- **Plan SAs never modify state:** The only plan-SA write grants are conditional: `.tflock` objects, and **create-only** `default.tfstate` under the folder's `state_prefix` (Day-0 init). Overwriting or deleting existing state requires `storage.objects.delete`, which plan SAs never hold.
- **Zero static credentials:** No `google_service_account_key` resources or JSON keys exist anywhere in code or CI.
- **Destruction guardrails:** Seed project (`PREVENT`), state bucket (`force_destroy = false`, `prevent_destroy = true`), KMS key (`prevent_destroy = true`), and folders (`deletion_protection = true` default) reject accidental destroys.
- **CI App key custody:** The App private key lives only in the local key file, the KMS-encrypted state, and GitHub secrets; never in the repo or `terraform.tfvars`.
- **Org vs. Platform ownership boundary:** Platform environment variables (`*_DEV_PROJECT_ID`, `*_BUDGET_ALERT_EMAIL`) are never managed in this repository.

### Failure Modes

| Condition | Expected Behavior | Guarantee |
| :--- | :--- | :--- |
| Invalid `org_id`, `billing_account_id`, `seed_project_id`, or `ci.github_repository` | OpenTofu validation error (or script exit `2`) | Fails fast before any GCP API call or file write |
| Non-`apply_branch` attempts to impersonate `folder_apply[k]` | GCP STS `403 PERMISSION_DENIED` | Enforced server-side by WIF principal binding |
| Missing `roles/billing.admin` on external Billing Account or mismatched ADC | `bootstrap_init.sh` exit `1` (or ADC refresh prompt) | Prints remediation before running `tofu apply` |
| Missing `app.json`/`private-key.pem` or non-numeric `app_id` in `ci_github_app_dir` | OpenTofu validation error | Fails at plan; zero GitHub writes |
| `tofu init` without KMS decrypt permission | OpenTofu `Failed to decrypt state` | Fail-closed (`enforced = true`); rejects plaintext state |

---

## 6. Acceptance & Verification (`TC-*`)

| Case | Scenario | Pass Condition |
| :--- | :--- | :--- |
| `TC-001` (`REQ-01`) | Static hygiene & security scan | `tofu fmt -check`, `tofu validate`, `tflint --recursive`, and `trivy config` exit `0` with zero HIGH/CRITICAL findings. |
| `TC-002` (`REQ-02`–`06`) | Multi-folder, WIF & Org Policy invariants (Mocked) | `tofu test` verifies Seed hardening, bucket UBLA/PAP/versioning, 90d KMS rotation, multi-folder + subfolder creation, allowlisted WIF, strictly 7 org-owned GitHub vars per CI folder, and boolean/list Org & Folder Policies. |
| `TC-003` (`REQ-02`, `REQ-03`, `REQ-05`) | Single-repo compatibility & fail-closed zero-repo WIF (Mocked) | Single-repo config honors `seed_folder_key` / `kms_key_ring_name`; zero-repo config sets WIF condition to `"false"`. |
| `TC-004` (`REQ-02`, `REQ-05`) | Input validation negative tests (Mocked) | Invalid `org_id` and malformed `ci.github_repository` fail plan via `expect_failures`. |
| `TC-005` (`REQ-03`, `REQ-06`) | Live apply & KMS state encryption | Encrypted GCS state verified (ciphertext, zero plaintext fallback) and subsequent `tofu plan` yields zero diff. |
| `TC-006` (`REQ-07`) | Preflight script happy path & modes (Mocked) | `scripts/test_bootstrap_init.sh` verifies auto-discovery, Org IAM, decoupled `tfvars`, `--skip-apply`, `--auto-approve`, and exit `2`/`1` negative paths. |
| `TC-007` (`REQ-07`) | Preflight dry-run & `tfvars` preservation (Mocked) | `--dry-run` performs zero mutations; re-running against an existing `terraform.tfvars` preserves custom `folders` and `org_policies` maps untouched. |
| `TC-008` (`REQ-08`) | CI GitHub App sync & script (Mocked) | `tofu test` proves zero App resources by default, `<PREFIX>_CI_APP_ID`/`_CI_APP_PRIVATE_KEY` per synced folder, skipped `sync_github_vars = false` folders, unchanged 7 variables, and validation failures (missing dir, non-numeric `app_id`). |
| `TC-009` (`REQ-05`) | Plan SA Day-0 state create-only (Mocked) | `tofu test` proves each CI folder's plan SA gets `roles/storage.objectCreator` conditioned on `objects/<state_prefix>` + `/default.tfstate` (default `envs/`, custom prefixes honored), `objectViewer` stays unchanged, and a malformed `state_prefix` fails validation. |
