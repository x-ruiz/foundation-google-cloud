# Spec 02: General Projects Folder and Declarative Projects

| Field | Value |
| :--- | :--- |
| **Status** | `Implemented` |
| **Owner** | Xavier Ruiz |
| **Component** | `projects.tf`, `folders/general-projects.yaml`, `variables.tf` |
| **Stack** | OpenTofu `>= 1.8.0, < 2.0.0` · `hashicorp/google ~> 6.0` · `hashicorp/random ~> 3.6` |
| **Archetype / Tier** | Infrastructure-as-Code · Mini-Spec (`5–10 TCs`) |
| **Footprint (est.)** | ~6 files · ~220 changed lines (budget: ≤ 15 files, ≤ 800 lines) |
| **Depends On** | `01` |
| **Supersedes** | `01` scope boundary (no workload projects in this repo), for general-purpose projects only |

---

## 1. Overview & Design

### TL;DR
Small standalone projects such as `project-gre-compass` need a GCP project to hold things like an OAuth client, and no downstream platform repo fits. This spec adds a `general-projects` folder and lets a folder manifest declare projects under it, so a new project is one YAML entry. Projects get a random suffix, no default network, billing attached, labels and a chosen set of APIs.

### Architecture

```mermaid
%%{init: {"theme": "base", "themeCSS": "svg { background-color: #09090B !important; border-radius: 8px; }", "themeVariables": {"darkMode": true, "background": "#09090B", "mainBkg": "#18181B", "textColor": "#F4F4F5", "primaryColor": "#18181B", "primaryTextColor": "#F4F4F5", "primaryBorderColor": "#7C3AED", "lineColor": "#A855F7", "secondaryColor": "#16141F", "tertiaryColor": "#0F0F14", "edgeLabelBackground": "#18181B", "clusterBkg": "#0F0F14", "clusterBorder": "#52525B", "titleColor": "#D8B4FE", "fontFamily": "Inter, ui-sans-serif, system-ui, -apple-system, sans-serif", "fontSize": "13px"}, "flowchart": {"curve": "basis", "nodeSpacing": 42, "rankSpacing": 56, "padding": 14}}}%%
flowchart TB
    Org["Organization"] --> F["Folder: general-projects\n(folders/general-projects.yaml)"]
    F --> P1["Project: gre-compass-xxxx\nbilling · labels · APIs"]
    F -.->|"add an entry"| P2["Future general project"]
    Y(["projects: map in the folder YAML"]) ==> F
    class F core
    class P1,P2 store
    class Org,Y external
    classDef core fill:#2E1065,stroke:#A855F7,stroke-width:2px,color:#F5F3FF
    classDef store fill:#09090B,stroke:#C084FC,stroke-width:1.5px,color:#EDE9FE
    classDef external fill:#27272A,stroke:#71717A,stroke-width:1.5px,color:#E4E4E7
```

### Key Design Decisions
- **Projects declared in the folder manifest:** One `projects:` map per folder YAML, merged with an optional `var.projects` override, mirrors how folders and subfolders already work.
- **Same hardening as the seed project:** Random 4-hex suffix, `auto_create_network = false`, `deletion_policy = PREVENT`, mandatory labels.
- **No CI identities yet:** The folder has no `ci` block, so no WIF or service accounts are created; add one later if a repo should deploy here.
- **OAuth clients stay manual:** Google offers no API for Web-application OAuth clients, so the project only supplies the home and the APIs.

### Done Looks Like
- `tofu plan` shows the `general-projects` folder and a `gre-compass` project, and mocked tests pass (`TC-001`–`TC-006`).

---

## 2. Scope

### In Scope
- New folder manifest, project declarations, API enablement, outputs, validation, mocked tests, README note.

### Out of Scope (Non-Goals)
- Creating OAuth clients, consent screens or secrets.
- CI identities for the new folder.
- Budgets and VPCs.

---

## 3. Functional Requirements

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-01` | A `general-projects` folder | Home for small projects | `folders/general-projects.yaml`, deletion protected |
| `REQ-02` | Declare projects in a folder manifest | One entry per project | `projects:` map in the YAML plus `var.projects` override |
| `REQ-03` | Harden every project | Same baseline as the seed | Random suffix, no default network, PREVENT, billing, labels |
| `REQ-04` | Enable chosen APIs | Projects start useful | One `google_project_service` per listed service |
| `REQ-05` | Validate declarations | Fail early | Prefix 4–25 chars, display name 4–30, services end in `.googleapis.com`, folder exists |
| `REQ-06` | Expose project ids | Downstream use | Output map of project key to project id |

---

## 4. Contract & Blueprint

### 4.1 Project Declaration

| Field | Meaning |
| :--- | :--- |
| `display_name` | Human name, 4–30 characters |
| `project_id_prefix` | 4–25 chars, lowercase, digits, hyphens; a 4-hex suffix is appended |
| `services` | Optional list of API names to enable |
| `labels` | Optional extra labels |
| `deletion_policy` | Optional; defaults to `PREVENT` |

### 4.2 Outputs

| Output | Meaning |
| :--- | :--- |
| `general_project_ids` | Map of project key to generated project id |

---

## 5. Invariants & Failure Modes

### Key Invariants
- **Every declared project sits in an existing folder** and has billing attached.
- **No project is created without the mandatory labels.**

### Failure Modes

| Condition | Expected Behavior | Guarantee |
| :--- | :--- | :--- |
| Bad prefix or display name | Plan fails with a clear message | Nothing created |
| Unknown folder key | Plan fails | Nothing created |
| Service name not `*.googleapis.com` | Plan fails | Nothing created |

---

## 6. Acceptance & Verification (`TC-*`)

| Case | Scenario | Pass Condition |
| :--- | :--- | :--- |
| `TC-001` (`REQ-01`) | Load checked-in YAML | `general-projects` folder planned with protection on |
| `TC-002` (`REQ-02`, `REQ-03`) | Checked-in `gre-compass` entry | Project id `gre-compass-a1b2`, in the folder, no default network, PREVENT |
| `TC-003` (`REQ-04`) | Entry lists a service | A matching `google_project_service` is planned |
| `TC-004` (`REQ-05`) | Prefix with uppercase | Plan fails |
| `TC-005` (`REQ-05`) | Unknown folder key in `var.projects` | Plan fails |
| `TC-006` (`REQ-06`) | Plan | `general_project_ids` contains `gre-compass` |
