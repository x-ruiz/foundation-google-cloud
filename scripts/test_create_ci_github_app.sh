#!/usr/bin/env bash
# Offline tests for scripts/create_ci_github_app.py (Spec 01 TC-008): manifest shape,
# tfvars rendering, and argument guards. Never contacts GitHub.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

python3 -I - "${SCRIPT_DIR}/create_ci_github_app.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("app", sys.argv[1])
app = importlib.util.module_from_spec(spec); spec.loader.exec_module(app)

m = app.build_manifest("x-ruiz-promotion", "x-ruiz", "http://127.0.0.1:9")
assert m["public"] is False, "App must be private"
assert m["hook_attributes"]["active"] is False, "webhooks must be off"
assert m["default_permissions"] == {"metadata": "read", "contents": "write", "pull_requests": "write"}, m["default_permissions"]
assert m["redirect_url"].endswith("/callback") and m["setup_url"].endswith("/installed")
assert m["default_events"] == []

out = app.render_tfvars(123, "456", "~/.config/x/private-key.pem")
for line in ('app_id           = "123"', 'installation_id  = "456"', 'private_key_path = "~/.config/x/private-key.pem"'):
    assert line in out, out
assert out.startswith("ci_github_app = {") and out.rstrip().endswith("}")
print("PASS: manifest permissions, webhook-off, setup_url, and tfvars rendering")
PY

expect_exit() { # expect_exit <want> <name> <args...>
  local want="$1" name="$2" got=0
  shift 2
  python3 -I "${SCRIPT_DIR}/create_ci_github_app.py" "$@" --no-browser >/dev/null 2>&1 </dev/null || got=$?
  if [[ "${got}" != "${want}" ]]; then echo "FAIL: ${name} (exit ${got}, want ${want})"; exit 1; fi
  echo "PASS: ${name}"
}

expect_exit 2 "rejects invalid --owner" --owner 'bad owner!' --out-dir "${WORK}/a"
expect_exit 2 "rejects --out-dir inside the repository" --owner x-ruiz --out-dir "${REPO_ROOT}/.ci-app"
mkdir -p "${WORK}/existing" && echo '{}' >"${WORK}/existing/app.json"
expect_exit 1 "refuses to overwrite an existing App record" --owner x-ruiz --out-dir "${WORK}/existing"

echo "All create_ci_github_app tests passed."
