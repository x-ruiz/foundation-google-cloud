# Spec 03: Central OAuth Project

| Field | Value |
| :--- | :--- |
| **Status** | `Implemented` |
| **Owner** | Xavier Ruiz |
| **Component** | `folders/general-projects.yaml` |
| **Stack** | OpenTofu `>= 1.8.0, < 2.0.0` · `hashicorp/google ~> 6.0` |
| **Archetype / Tier** | Infrastructure-as-Code · Mini-Spec (`5–10 TCs`) |
| **Footprint (est.)** | ~4 files · ~80 changed lines (budget: ≤ 15 files, ≤ 800 lines) |
| **Depends On** | `02` |
| **Supersedes** | `02 §6` (`TC-002`, `TC-003`, `TC-006` name the `gre-compass` project) |

---

## 1. Overview & Design

### TL;DR
One GCP project, `oauth-central`, holds the Google OAuth clients for every app, one client per app. The single-purpose `gre-compass` project from Spec 02 was empty, so it is removed in two safe steps instead of being kept.

### Architecture

```mermaid
%%{init: {"theme": "base", "themeCSS": "svg { background-color: #09090B !important; border-radius: 8px; }", "themeVariables": {"darkMode": true, "background": "#09090B", "mainBkg": "#18181B", "textColor": "#F4F4F5", "primaryColor": "#18181B", "primaryTextColor": "#F4F4F5", "primaryBorderColor": "#7C3AED", "lineColor": "#A855F7", "secondaryColor": "#16141F", "tertiaryColor": "#0F0F14", "edgeLabelBackground": "#18181B", "clusterBkg": "#0F0F14", "clusterBorder": "#52525B", "titleColor": "#D8B4FE", "fontFamily": "Inter, ui-sans-serif, system-ui, -apple-system, sans-serif", "fontSize": "13px"}, "flowchart": {"curve": "basis", "nodeSpacing": 42, "rankSpacing": 56, "padding": 14}}}%%
flowchart TB
    F["Folder: general-projects"] --> O["Project: oauth-central-xxxx\nconsent screen · clients"]
    O --> C1["Client: gre-compass"]
    O -.->|"later"| C2["Client: next app"]
    class O core
    class C1,C2 store
    class F external
    classDef core fill:#2E1065,stroke:#A855F7,stroke-width:2px,color:#F5F3FF
    classDef store fill:#09090B,stroke:#C084FC,stroke-width:1.5px,color:#EDE9FE
    classDef external fill:#27272A,stroke:#71717A,stroke-width:1.5px,color:#E4E4E7
```

### Key Design Decisions
- **One project, many clients:** The consent screen and user type are shared; secrets, redirect URIs and revocation stay per client.
- **Two-step removal:** A project with `deletion_policy = PREVENT` cannot be destroyed, so step 1 applies `DELETE` and step 2 drops the entry.
- **Clients stay manual:** OAuth web clients have no API; the README says where to create them.

### Done Looks Like
- `oauth-central` exists under `general-projects` and `gre-compass` is gone (`TC-001`–`TC-003`).

---

## 2. Scope

### In Scope
- The `oauth-central` project declaration and removal of the `gre-compass` declaration.
- README guidance for adding a client per app.

### Out of Scope (Non-Goals)
- Creating consent screens or OAuth clients.
- Moving any secret values.

---

## 3. Functional Requirements

| ID | What | Why | How |
| :--- | :--- | :--- | :--- |
| `REQ-01` | Declare `oauth-central` | Shared home for OAuth clients | Entry in `folders/general-projects.yaml` |
| `REQ-02` | Remove `gre-compass` safely | It is empty and single-purpose | Apply `deletion_policy: DELETE`, then remove the entry |
| `REQ-03` | Document the client-per-app rule | Consistent use | README section |

---

## 4. Contract & Blueprint

### 4.1 Project

| Field | Value |
| :--- | :--- |
| Key | `oauth-central` |
| Display name | `Central OAuth` |
| Folder | `general-projects` |

---

## 5. Invariants & Failure Modes

### Key Invariants
- **`oauth-central` keeps `PREVENT`.**

### Failure Modes

| Condition | Expected Behavior | Guarantee |
| :--- | :--- | :--- |
| Entry removed while policy is `PREVENT` | Destroy is refused | Project kept |

---

## 6. Acceptance & Verification (`TC-*`)

| Case | Scenario | Pass Condition |
| :--- | :--- | :--- |
| `TC-001` (`REQ-01`) | Load checked-in YAML | `oauth-central-a1b2` planned, `PREVENT`, in `general-projects` |
| `TC-002` (`REQ-02`) | Load checked-in YAML | No `gre-compass` project is planned |
| `TC-003` (`REQ-01`) | Plan | Output `general_project_ids` contains `oauth-central` |
