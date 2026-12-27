# Spec 04: Unified App Platform Folder and CI Identity

| Field | Value |
| :--- | :--- |
| **Status** | `Draft (Pending Approval)` |
| **Owner** | Xavier Ruiz |
| **Component** | `folders/unified-app-platform.yaml` · OpenTofu (existing stack) |
| **Archetype / Tier** | Infrastructure-as-Code · Mini-Spec (`5–10 TCs`) |
| **Footprint (est.)** | ~3 files · ~60 changed lines (budget: ≤ 15 files, ≤ 800 lines) |
| **Depends On** | `01` |

---

## 1. Overview & Design

### TL;DR
The new `platform-unified-app` repo deploys Cloud Run hosting onto GCP, but the organization has no folder or keyless CI identity for it. This spec adds a `unified-app-platform` folder whose manifest enables the same dual plan/apply service accounts used for the data platform. The app platform repo then creates its own environment projects inside that folder.

### Architecture

```mermaid
%%{init: {"theme": "base", "themeCSS": "svg { background-color: #09090B !important; border-radius: 8px; }", "themeVariables": {"darkMode": true, "background": "#09090B", "mainBkg": "#18181B", "textColor": "#F4F4F5", "primaryColor": "#18181B", "primaryTextColor": "#F4F4F5", "primaryBorderColor": "#7C3AED", "lineColor": "#A855F7", "secondaryColor": "#16141F", "tertiaryColor": "#0F0F14", "edgeLabelBackground": "#18181B", "clusterBkg": "#0F0F14", "clusterBorder": "#52525B", "titleColor": "#D8B4FE", "fontFamily": "Inter, ui-sans-serif, system-ui, -apple-system, sans-serif", "fontSize": "13px"}, "flowchart": {"curve": "basis", "nodeSpacing": 42, "rankSpacing": 56, "padding": 14}}}%%
flowchart LR
    Y(["folders/unified-app-platform.yaml"]) ==> F["Folder: unified-app-platform"]
    F ==> SA["Plan SA · Apply SA\nfolder-scoped, keyless"]
    SA ==> V["GitHub Actions variables\nUAP_GCP_*"]
    V ==> R(["x-ruiz/platform-unified-app"])
    R -.->|"creates env projects in"| F

    classDef core fill:#2E1065,stroke:#A855F7,stroke-width:2px,color:#F5F3FF
    classDef store fill:#09090B,stroke:#C084FC,stroke-width:1.5px,color:#EDE9FE
    classDef external fill:#27272A,stroke:#71717A,stroke-width:1.5px,color:#E4E4E7
    class F,SA core
    class V store
    class Y,R external
```

### Key Design Decisions
- **Folder, not project:** Environment projects are created by the app platform repo, so adding or removing an environment never touches the org bootstrap.
- **Reuse the existing CI pattern:** The `ci` block from Spec 01 already yields isolated plan and apply identities, so no new mechanism is added.
- **Distinct variable prefix:** `UAP_GCP` keeps this repo's variables separate from the data platform's.

### Done Looks Like
- `tofu plan` shows the new folder, two service accounts, WIF bindings for the repo and the variable sync, and mocked tests pass (`TC-001`–`TC-006`).

---

## 2. Scope

### In Scope
- A folder manifest for `unified-app-platform` with a `ci` block for `x-ruiz/platform-unified-app`.
- Authorizing that repository in the org WIF pool and syncing its variables.
- Mocked test coverage for the new folder.

### Out of Scope (Non-Goals)
- Environment projects, networks, Cloud Run, Artifact Registry (owned by `platform-unified-app`).
- Changes to the WIF pool, KMS state or org policies mechanisms.
- CI identities for the apps deployed onto the platform.

---

## 3. Functional Requirements

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-01` | A `unified-app-platform` folder | Home for the app platform's projects | New folder manifest, deletion protected |
| `REQ-02` | Dual CI identities for the repo | Plan and apply stay isolated | `ci` block per §4.1 reuses Spec 01 |
| `REQ-03` | Repository authorized in WIF | Keyless auth for the repo only | Repo added to the pool allowlist from the manifest |
| `REQ-04` | Variables delivered to the repo | CI needs coordinates without hand setup | `sync_github_vars` with prefix `UAP_GCP` |
| `REQ-05` | Apply allowed to create projects | The platform stack creates env projects | Billing access granted on the apply identity |
| `REQ-06` | Apply limited to the default branch | No PR-time mutation | Apply SA bound to the `apply_branch` ref |

---

## 4. Contract & Blueprint

### 4.1 Folder Manifest Fields

| Field | Value | Meaning |
| :--- | :--- | :--- |
| `display_name` | `unified-app-platform` | Folder name |
| `deletion_protection` | `true` | Folder cannot be deleted by apply |
| `ci.github_repository` | `x-ruiz/platform-unified-app` | Authorized repository |
| `ci.apply_branch` | `main` | Only ref allowed to apply |
| `ci.github_var_prefix` | `UAP_GCP` | Variable name prefix |
| `ci.grant_billing_access` | `true` | Lets apply attach billing to new projects |
| `ci.sync_github_vars` | `true` | Variables are written to the repo |

### 4.2 Outputs

| Output | Meaning | Consumer |
| :--- | :--- | :--- |
| `folder_ids` | Gains the `unified-app-platform` entry | Operators, tests |

---

## 5. Invariants & Failure Modes

### Key Invariants
- **No org-level roles:** Both new identities hold roles on the folder only.
- **No static keys:** Authentication is OIDC only.

### Failure Modes

| Condition | Expected Behavior | Guarantee |
| :--- | :--- | :--- |
| Repository not `owner/name` | Plan fails with a validation error | Nothing created |
| Variable prefix collides with another folder | Plan fails | Nothing created |
| Run from a non-default branch ref | Apply identity token exchange is denied | No mutation |

---

## 6. Acceptance & Verification (`TC-*`)

| Case | Scenario | Pass Condition |
| :--- | :--- | :--- |
| `TC-001` (`REQ-01`) | Load checked-in manifest | Folder planned with protection on |
| `TC-002` (`REQ-02`) | Plan | A plan and an apply service account exist for the folder |
| `TC-003` (`REQ-03`) | Plan | The pool allowlist contains the repository |
| `TC-004` (`REQ-04`) | Plan | Variables with prefix `UAP_GCP` are planned for the repository |
| `TC-005` (`REQ-05`, `REQ-06`) | Plan | Apply SA has billing access and is bound to the `main` ref only |
| `TC-006` (`REQ-02`) | Repository set to `bad` | Plan fails validation |
