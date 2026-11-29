#!/usr/bin/env python3
"""Create the org CI GitHub App via GitHub's App Manifest flow (Spec 01 REQ-08).

Workflows in CI repositories use this App to mint short-lived installation tokens
(actions/create-github-app-token). Unlike the default GITHUB_TOKEN, PRs opened with an
App token trigger pull_request workflows, and no personal access token is involved.

Usage:
    python3 scripts/create_ci_github_app.py --owner x-ruiz [--org] [--name x-ruiz-promotion]
        [--out-dir ~/.config/platform-gcp-org-bootstrap/ci-github-app] [--no-browser]

Flow (two clicks in the browser):
  1. A throwaway server on 127.0.0.1 auto-submits the App manifest to GitHub.
     Click "Create GitHub App".
  2. GitHub returns a one-time code; the App id and private key are saved to
     --out-dir (directory 0700, key 0600). Nothing is written inside this repository.
  3. Your browser opens the install page. Choose "Only select repositories", pick any
     one CI repository, and click Install. OpenTofu adds every other CI repository.
  4. GitHub redirects back with the installation id, and the script prints the
     `ci_github_app` block to paste into terraform.tfvars, then `tofu apply`.

Stdlib only.
"""

from __future__ import annotations

import argparse
import html
import json
import os
import pathlib
import re
import secrets
import sys
import threading
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
from http.server import BaseHTTPRequestHandler, HTTPServer

DEFAULT_OUT_DIR = "~/.config/platform-gcp-org-bootstrap/ci-github-app"
TIMEOUT_SECONDS = 600

# Least privilege for promotion workflows: push branches/tags and open/update PRs.
PERMISSIONS = {
    "metadata": "read",
    "contents": "write",
    "pull_requests": "write",
}


def build_manifest(name: str, owner: str, base_url: str) -> dict:
    """GitHub App manifest: private, no webhooks, setup_url captures the installation id."""
    return {
        "name": name,
        "url": f"https://github.com/{owner}",
        "description": f"CI automation app ({name}) for promotion workflows; managed by platform_gcp_org_bootstrap.",
        "redirect_url": f"{base_url}/callback",
        "setup_url": f"{base_url}/installed",
        "setup_on_update": False,
        "public": False,
        "hook_attributes": {"url": "https://example.com/unused", "active": False},
        "default_permissions": PERMISSIONS,
        "default_events": [],
    }


def render_tfvars(app_id: int | str, installation_id: int | str, key_path: str) -> str:
    return (
        "ci_github_app = {\n"
        f'  app_id           = "{app_id}"\n'
        f'  installation_id  = "{installation_id}"\n'
        f'  private_key_path = "{key_path}"\n'
        "}\n"
    )


def exchange(code: str) -> dict:
    req = urllib.request.Request(
        f"https://api.github.com/app-manifests/{urllib.parse.quote(code)}/conversions",
        method="POST",
        headers={"Accept": "application/vnd.github+json", "User-Agent": "platform-gcp-org-bootstrap"},
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def save(out_dir: pathlib.Path, owner: str, app: dict) -> pathlib.Path:
    out_dir.mkdir(parents=True, exist_ok=True)
    os.chmod(out_dir, 0o700)
    key = out_dir / "private-key.pem"
    fd = os.open(key, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as fh:
        fh.write(app["pem"])
    meta = {"app_id": app["id"], "slug": app["slug"], "owner": owner, "html_url": app.get("html_url")}
    (out_dir / "app.json").write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")
    return key


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--owner", required=True, help="GitHub user/org that owns the App (= var.github_owner)")
    ap.add_argument("--org", dest="owner_is_org", action="store_true",
                    help="--owner is a GitHub organization (default: a personal account)")
    ap.add_argument("--name", help="GitHub App name (default: <owner>-promotion)")
    ap.add_argument("--out-dir", default=DEFAULT_OUT_DIR, help=f"credentials directory (default: {DEFAULT_OUT_DIR})")
    ap.add_argument("--no-browser", action="store_true", help="print URLs instead of opening them")
    args = ap.parse_args(argv)

    if not re.fullmatch(r"[A-Za-z0-9_.-]+", args.owner):
        print(f"ERROR: invalid --owner '{args.owner}'.", file=sys.stderr)
        return 2
    name = args.name or f"{args.owner}-promotion"
    out_dir = pathlib.Path(os.path.expanduser(args.out_dir))
    if (out_dir / "app.json").exists():
        print(f"ERROR: an App is already recorded in {out_dir}; remove it first to create another.", file=sys.stderr)
        return 1
    try:
        out_dir.resolve().relative_to(pathlib.Path(__file__).resolve().parent.parent)
        print("ERROR: --out-dir must be outside this repository (the private key must never be committed).", file=sys.stderr)
        return 2
    except ValueError:
        pass

    state = secrets.token_urlsafe(16)
    result: dict = {}
    created, installed = threading.Event(), threading.Event()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):  # keep the terminal quiet
            pass

        def _send(self, body: str, status: int = 200) -> None:
            data = body.encode()
            self.send_response(status)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):  # noqa: N802
            url = urllib.parse.urlparse(self.path)
            q = urllib.parse.parse_qs(url.query)
            if url.path == "/":
                manifest = json.dumps(build_manifest(name, args.owner, base))
                target = "https://github.com/settings/apps/new"
                if args.owner_is_org:
                    target = f"https://github.com/organizations/{args.owner}/settings/apps/new"
                self._send(
                    "<!doctype html><title>Create GitHub App</title>"
                    f"<form id=f method=post action='{target}?state={state}'>"
                    f"<input type=hidden name=manifest value='{html.escape(manifest, quote=True)}'>"
                    f"<p>Redirecting to GitHub to create <b>{html.escape(name)}</b>…</p>"
                    "<button>Continue</button></form><script>document.getElementById('f').submit()</script>"
                )
            elif url.path == "/callback":
                if q.get("state", [""])[0] != state or "code" not in q:
                    self._send("<p>State mismatch or missing code.</p>", 400)
                    return
                try:
                    app = exchange(q["code"][0])
                except urllib.error.HTTPError as exc:
                    result["error"] = f"HTTP {exc.code}: {exc.read().decode(errors='replace')[:300]}"
                    self._send(f"<p>Exchange failed: HTTP {exc.code}</p>", 500)
                    created.set()
                    installed.set()
                    return
                result["key"] = save(out_dir, args.owner, app)
                result["app_id"] = app["id"]
                result["slug"] = app["slug"]
                result["install"] = f"https://github.com/apps/{app['slug']}/installations/new"
                created.set()
                self.send_response(302)
                self.send_header("Location", result["install"])
                self.end_headers()
            elif url.path == "/installed":
                installation_id = q.get("installation_id", [""])[0]
                if not installation_id.isdigit():
                    self._send("<p>Missing installation_id.</p>", 400)
                    return
                result["installation_id"] = installation_id
                self._send("<p>Installed. Return to your terminal.</p>")
                installed.set()
            else:
                self._send("not found", 404)

    server = HTTPServer(("127.0.0.1", 0), Handler)
    base = f"http://127.0.0.1:{server.server_port}"
    threading.Thread(target=server.serve_forever, daemon=True).start()
    print(f"Open {base}/ to create the '{name}' GitHub App (waiting up to {TIMEOUT_SECONDS // 60} min)…", flush=True)
    if not args.no_browser:
        webbrowser.open(f"{base}/")
    try:
        if not created.wait(timeout=TIMEOUT_SECONDS):
            print("ERROR: timed out waiting for the App to be created.", file=sys.stderr)
            return 1
        if "error" in result:
            print(f"ERROR: manifest exchange failed: {result['error']}", file=sys.stderr)
            return 1
        print(f"Created {result['slug']}[bot] (app_id {result['app_id']}); key saved to {result['key']}")
        print(f"Install it (Only select repositories → any one CI repo): {result['install']}", flush=True)
        if not installed.wait(timeout=TIMEOUT_SECONDS):
            print("ERROR: timed out waiting for the installation; rerun after removing the out-dir, or read", file=sys.stderr)
            print("       the installation id from the App's install URL and fill it in manually.", file=sys.stderr)
            return 1
    finally:
        server.shutdown()

    key_display = str(result["key"]).replace(str(pathlib.Path.home()), "~", 1)
    print("\nAdd this to terraform.tfvars, then run `tofu apply`:\n")
    print(render_tfvars(result["app_id"], result["installation_id"], key_display))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
