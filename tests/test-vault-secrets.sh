#!/usr/bin/env bash
# Prove the vault-secrets loader offline (TASK-0131).
#
# Drives skills/vault-secrets/scripts/vault_secrets.py as a subprocess against
# a stub Vault served from this process on 127.0.0.1, with a throwaway HOME and
# no controlling terminal (so a password prompt can never block the gate). No
# network beyond loopback, no real Vault, no remote. tests/validate.sh runs it.
#
# THE CASES THAT MATTER MOST: login stores the read-only CHILD token and never
# the LDAP token, which may carry admin (T1); exec exports only the variables
# it was asked for (T4); an exported variable wins over Vault (T5); a
# non-loopback http:// is refused (T8); and no password, token or value ever
# reaches stdout or stderr (T15).
#
# WHAT THIS PROVES: the script's behaviour and requests against a stub that
# answers the way Vault's KV v2, token and LDAP endpoints are documented to; and
# that the repo's secrets.map is well-formed and documented in .env.example.
# Since TASK-0169 that map may be empty, and it must map no git remote token:
# their paths name a private mount, so only the per-host map holds them.
# WHAT IT DOES NOT PROVE: that the real Vault answers as the stub does, that its
# policies allow these calls, or that TLS verifies against the real CA.
# TASK-0131's live verification records that.
#
# TASK-0132 adds the AppRole method and several maps: T17-T25. The case that
# matters most there is T17 -- a token minted for one command is revoked BEFORE
# the child starts, so no live token outlives the fetch.
#
# TASK-0149 adds T26-T27: exec ends with the command's own exit status. On
# Windows os.execvpe returns status 0 before the command finishes, so exec
# runs the command and waits there instead. T27 drives that path directly,
# because the gate runs on Linux.
#
# TASK-0155 adds T28-T35: a project's declared backend (ADR-0034) -- init, the
# local .env backend, and exec refusing a CI backend. They run `git init` in
# throwaway directories (local git only), so the ignore checks are git's own.
#
# TASK-0156 adds T36-T43: provision against a stub that also serves sys/mounts,
# sys/policies/acl, sys/auth and the AppRole role endpoints. The cases that
# matter most: a second run writes nothing (T38), every refusal happens before
# the first write (T39), and no request ever asks Vault to delete (T42).
#
# TASK-0157 adds T44-T49: put and check on the gitlab and github backends,
# against a loopback GitLab stub and a `gh` shim on PATH. The case that matters
# most: a GitHub value reaches gh on stdin, never in argv where ps shows it.
#
# TASK-0158 adds T50-T55: import, which moves a migrated repository's existing
# env file into its declared backend on every backend, printing names only.
#
# TASK-0227 adds T56-T57: on Windows an AppRole file is judged by its access
# list, not its mode, which Python reports as 666 there for every file. T56
# runs the deciding rule on any platform; T57 reads real access lists and
# runs only on Windows.
#
# On Windows (Git Bash) every case runs, with three platform-gated adaptations:
# "private" and "others can read" mean the access list there, as they do in the
# script (private(), loosen(), tighten()); the throwaway home is USERPROFILE as
# well as HOME, because Python finds ~ through USERPROFILE there; and the gh shim
# is also built as gh.exe, the only name a bare `gh` resolves to there.
#
# Usage: tests/test-vault-secrets.sh [path/to/vault_secrets.py]   (a copy, for red proofs)
set -euo pipefail
cd "$(dirname "$0")/.."
# A pre-commit hook exports GIT_DIR and GIT_INDEX_FILE. From a linked worktree,
# T28-T35's throwaway `git init` then re-initialised the REAL repository and set
# `core.bare = true` in its shared config, which stopped every checkout
# (TASK-0165; check-publish.sh learned the same in TASK-0127). Clear the
# variables that locate a repository before any git call, the suite's own or
# vault_secrets.py's.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX \
      GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE \
      GIT_CEILING_DIRECTORIES GIT_DISCOVERY_ACROSS_FILESYSTEM
exec python3 - "${1:-skills/vault-secrets/scripts/vault_secrets.py}" <<'TEST'
import contextlib
import importlib.util
import io
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SCRIPT = os.path.abspath(sys.argv[1])
results, outputs = [], []


def check(name, ok, detail=""):
    results.append((name, bool(ok), detail))


# Every one of these must stay out of every output (T15).
PASSWORD = "pw-Secret-7731"
PARENT = "hvs.PARENT-carries-admin-0001"
CHILD = "hvs.CHILD-read-only-0002"
ROOT = "hvs.ROOT-token-0003"
STALE = "hvs.STALE-token-0004"
NEW_VALUE = "VAL-new-github-77e"
PUSH_VALUE, GITHUB_VALUE = "VAL-gitlab-push-9a1", "VAL-github-4c2"
ROLE_ID, SECRET_ID, APP = "role-id-5a7c", "sid-Secret-91fe", "hvs.APPROLE-token-0005"
PRIVATE_VALUE, APP_VALUE = "VAL-private-3d8", "VAL-written-by-approle-6b0"
ADMIN, CHILD_PROJ = "hvs.ADMIN-provisioner-0006", "hvs.CHILD-project-0007"
MFA_CODE, MFA_METHOD, MFA_REQUEST = "493817", "method-id-totp-0009", "mfa-request-0010"
DAILY, PROJECT_TOKEN, AGENT_TOKEN = "hvs.DAILY-session-0011", "hvs.PROJECT-scoped-0012", "hvs.AGENT-scoped-0013"
SESSION_VALUE = "VAL-session-project-8e1"
TRANSITION = "hvs.DAILY-transitional-0014"
TOKENS = {
    DAILY: ["default", "developer"],
    TRANSITION: ["default", "developer", "workstation-read"],
    PROJECT_TOKEN: ["demo-session-app"],
    AGENT_TOKEN: ["demo-session-app"],
    PARENT: ["admin", "default", "secrets-writer", "workstation-read", "demo-vault-read"],
    CHILD: ["default", "workstation-read"],
    CHILD_PROJ: ["default", "workstation-read", "demo-vault-read"],
    ROOT: ["root"],
    APP: ["ai-toolbox-app", "default"],
    ADMIN: ["default", "secrets-provisioner"],
}
state = {
    "requests": [],
    "store": {
        "ai-toolbox/push": ({"token": PUSH_VALUE}, 1),
        "ai-toolbox/github": ({"token": GITHUB_VALUE, "note": "keep-me"}, 3),
        "ai-toolbox/private": ({"password": PRIVATE_VALUE}, 1),
    },
    # Vault's own configuration, for provision (TASK-0156).
    "mounts": {"kv": {"type": "kv", "options": {"version": "2"}},
               "legacy": {"type": "kv", "options": {"version": "1"}}},
    "policies": {"clash-read": 'path "clash/data/*" { capabilities = ["read", "list"] }\n'},
    "auth": {"approle/": {"type": "approle"}, "ldap/": {"type": "ldap"}},
    "roles": {},
    "methods": [],  # every request's method, never cleared (T42)
    "mfa": None,  # None, "totp" or "no-totp": what an ldap login demands (T58-T60)
}


class Stub(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, code, obj=None):
        body = b"" if obj is None else json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def route(self, method):
        n = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(n)) if n else None
        token = self.headers.get("X-Vault-Token")
        path = self.path[len("/v1/"):]
        state["requests"].append((method, path, token, body, time.time()))
        state["methods"].append(method)
        deny = {"errors": ["permission denied"]}
        if path.split("?")[0] == "sys/health":
            code = state.get("health", 200)  # T61-T64: 503 sealed, 501 not initialised
            return self.reply(code, {"initialized": code != 501, "sealed": code == 503})
        if re.fullmatch(r"auth/ldap/login/[^/]+", path) and method == "POST":
            if (body or {}).get("password") == PASSWORD and state["mfa"]:
                # Login MFA: 200, an empty token and the requirement (T58-T60).
                offered = [{"type": "totp", "id": MFA_METHOD, "uses_passcode": True}] if state["mfa"] == "totp" \
                    else [{"type": "duo", "id": "duo-method-0"}]
                return self.reply(200, {"auth": {"client_token": "", "mfa_requirement": {
                    "mfa_request_id": MFA_REQUEST, "mfa_constraints": {"ldap-totp": {"any": offered}}}}})
            if (body or {}).get("password") == PASSWORD:
                return self.reply(200, {"auth": {"client_token": state.get("session_login_token", PARENT), "policies": TOKENS[state.get("session_login_token", PARENT)],
                                                 "lease_duration": 28800}})
            return self.reply(400, {"errors": ["ldap operation failed: failed to bind as user"]})
        if path == "sys/mfa/validate" and method == "POST":
            if token is None and (body or {}).get("mfa_request_id") == MFA_REQUEST \
                    and (body.get("mfa_payload") or {}) == {MFA_METHOD: [MFA_CODE]}:
                return self.reply(200, {"auth": {"client_token": state.get("session_login_token", PARENT), "policies": TOKENS[state.get("session_login_token", PARENT)],
                                                 "lease_duration": 28800}})
            return self.reply(400, {"errors": ["failed to validate TOTP passcode"]})
        if path == "auth/approle/login" and method == "POST":
            if body == {"role_id": ROLE_ID, "secret_id": SECRET_ID}:
                return self.reply(200, {"auth": {"client_token": APP, "policies": TOKENS[APP],
                                                 "lease_duration": 600}})
            return self.reply(400, {"errors": ["invalid role or secret ID"]})
        if path == "auth/token/lookup-self":
            if token in (PROJECT_TOKEN, AGENT_TOKEN):
                return self.reply(403, deny)
            if token in TOKENS:
                return self.reply(200, {"data": {"policies": TOKENS[token], "ttl": 28000}})
            return self.reply(403, deny)
        if path in ("auth/token/create/demo-session", "auth/token/create/demo-session-agent") and method == "POST":
            if token != DAILY:
                return self.reply(403, deny)
            expected = {"policies": ["demo-session-app"], "no_default_policy": True,
                        "no_parent": False, "type": "service", "ttl": "8h", "explicit_max_ttl": "8h"}
            if body != expected:
                return self.reply(400, {"errors": ["incorrect role request"]})
            issued = AGENT_TOKEN if path.endswith("-agent") else PROJECT_TOKEN
            state.setdefault("session_revoked", set()).discard(issued)
            return self.reply(200, {"auth": {"client_token": issued, "policies": state.get("session_issued_policies", TOKENS[issued]),
                                             "lease_duration": state.get("session_issued_ttl", 28000),
                                             "orphan": state.get("session_issued_orphan", False), "token_type": "service"}})
        if path == "auth/token/create" and method == "POST":
            if token == TRANSITION and body.get("policies") == ["developer"] and body.get("no_parent") is False:
                return self.reply(200, {"auth": {"client_token": DAILY, "policies": TOKENS[DAILY],
                                                 "lease_duration": 28000, "orphan": False}})
            if token != PARENT:
                return self.reply(403, deny)
            # A non-root parent can only hand down policies it holds itself.
            wanted = body.get("policies") or []
            if "workstation-read" not in wanted or not set(wanted) <= set(TOKENS[PARENT]):
                return self.reply(400, {"errors": ["child policies must be a subset of the parent's"]})
            child = CHILD_PROJ if "demo-vault-read" in wanted else CHILD
            return self.reply(200, {"auth": {"client_token": child, "policies": TOKENS[child],
                                             "lease_duration": 28800}})
        if path == "auth/token/revoke-self":
            if token in (PROJECT_TOKEN, AGENT_TOKEN):
                if not state.get("session_revoke_allowed", True):
                    return self.reply(403, {"errors": ["denied " + PROJECT_TOKEN + " " + SESSION_VALUE]})
                state.setdefault("session_revoked", set()).add(token)
            return self.reply(204)
        sysm = re.fullmatch(r"sys/mounts/([^/]+)|sys/policies/acl/([^/]+)|sys/auth|auth/approle/role/([^/]+)", path)
        if sysm:
            if token != ADMIN:
                return self.reply(403, deny)
            mount, policy, role = sysm.groups()
            if path == "sys/auth":
                return self.reply(200, {"data": state["auth"]})
            table, key = ((state["mounts"], mount) if mount else
                          (state["policies"], policy) if policy else (state["roles"], role))
            if method == "GET":
                if key not in table:
                    # Vault answers 400 for an unknown mount, 404 for the rest.
                    return self.reply(400 if mount else 404, {"errors": []})
                if policy:
                    return self.reply(200, {"data": {"name": key, "policy": table[key]}})
                return self.reply(200, {"data": table[key]})
            if method in ("POST", "PUT"):
                if mount and key in table:
                    return self.reply(400, {"errors": ["path is already in use"]})
                table[key] = body["policy"] if policy else body
                return self.reply(204)
            return self.reply(405, {"errors": ["unsupported"]})
        m = re.fullmatch(r"(kv|demo-vault|projects-test)/data/(.+)", path)
        if m:
            if token in (PROJECT_TOKEN, AGENT_TOKEN):
                if token in state.get("session_revoked", set()) or m.group(1) != "projects-test" or not m.group(2).startswith("demo-session/"):
                    return self.reply(403, deny)
                if state.get("session_read_error"):
                    return self.reply(503, {"errors": [PROJECT_TOKEN + " " + SESSION_VALUE]})
            if token not in TOKENS:
                return self.reply(403, deny)
            key = m.group(2) if m.group(1) == "kv" else "%s:%s" % m.groups()
            if method == "GET":
                if key not in state["store"]:
                    return self.reply(404, {"errors": []})
                data, version = state["store"][key]
                return self.reply(200, {"data": {"data": data, "metadata": {"version": version}}})
            if not {"secrets-writer", "ai-toolbox-app", "demo-session-app"} & set(TOKENS[token]):
                return self.reply(403, deny)
            current = state["store"].get(key, ({}, 0))[1]
            if body["options"]["cas"] != current:
                return self.reply(400, {"errors": ["check-and-set parameter did not match"]})
            state["store"][key] = (body["data"], current + 1)
            return self.reply(200, {"data": {"version": current + 1}})
        return self.reply(404, {"errors": ["no handler for route"]})

    def do_GET(self):
        self.route("GET")

    def do_POST(self):
        self.route("POST")

    def do_PUT(self):
        self.route("PUT")

    def do_DELETE(self):  # recorded, so T42 can prove nothing ever asks for one
        self.route("DELETE")


server = ThreadingHTTPServer(("127.0.0.1", 0), Stub)
threading.Thread(target=server.serve_forever, daemon=True).start()

# GitLab's project variables API, for the gitlab backend (TASK-0157).
GL_TOKEN = "glpat-GITLAB-api-0008"
gitlab = {"requests": [], "vars": {"ALREADY_TOKEN": {"key": "ALREADY_TOKEN", "value": "VAL-gl-old-0e1"}}}


class GitLabStub(Stub):
    def route(self, method):
        n = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(n)) if n else None
        path, _, query = self.path.partition("?")
        gitlab["requests"].append((method, path, self.headers.get("PRIVATE-TOKEN"), body))
        if self.headers.get("PRIVATE-TOKEN") != GL_TOKEN:
            return self.reply(401, {"message": "401 Unauthorized"})
        m = re.fullmatch(r"/api/v4/projects/grp%2Fdemo/variables(?:/([A-Z_0-9]+))?", path)
        if not m:
            return self.reply(404, {"message": "404 Project Not Found"})
        key, table = m.group(1), gitlab["vars"]
        if method == "GET" and key is None:
            return self.reply(200, list(table.values()))
        if method == "GET":
            return self.reply(200, table[key]) if key in table else self.reply(404, {"message": "404 Variable Not Found"})
        if method == "POST" and key is None:
            if body["key"] in table:
                return self.reply(400, {"message": {"key": ["has already been taken"]}})
            table[body["key"]] = body
            return self.reply(201, body)
        if method == "PUT" and key in table:
            table[key] = dict(body)
            return self.reply(200, body)
        return self.reply(405, {"message": "unsupported"})


glserver = ThreadingHTTPServer(("127.0.0.1", 0), GitLabStub)
threading.Thread(target=glserver.serve_forever, daemon=True).start()
WORK = tempfile.mkdtemp(prefix="vault-secrets-test.")
HOME = os.path.join(WORK, "home")
os.mkdir(HOME)
TOKFILE = os.path.join(HOME, ".vault-token")
PROBE = os.path.join(WORK, "probe.json")


def write(name, text):
    path = os.path.join(WORK, name)
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text)
    return path


MAP = write("secrets.map", "# test map\nPUSH_TOKEN=kv/ai-toolbox/push#token\n"
                           "GITHUB_TOKEN=kv/ai-toolbox/github#token\n")
GONE_MAP = write("gone.map", "GONE_TOKEN=kv/ai-toolbox/never-written#token\n"
                             "ODD_TOKEN=kv/ai-toolbox/github#nofield\n")
BASE_ENV = {k: v for k, v in os.environ.items()
            if not k.startswith("VAULT_") and k not in ("GITHUB_TOKEN", "GITLAB_TOKEN", "PUSH_TOKEN")}
BASE_ENV.update({"HOME": HOME, "VAULT_USER": "tester",
                 "VAULT_ADDR": "http://127.0.0.1:%d" % server.server_address[1]})
if os.name == "nt":
    # Python finds ~ through USERPROFILE on Windows, never HOME: without this the
    # script under test logs in to, and out of, the real ~/.vault-token.
    BASE_ENV["USERPROFILE"] = HOME


def run(args, stdin="", env=None, cwd=None):
    if os.path.exists(PROBE):  # one case's leftover must not satisfy the next
        os.remove(PROBE)
    e = dict(BASE_ENV)
    e.update(env or {})
    e = {k: v for k, v in e.items() if v is not None}
    p = subprocess.run([sys.executable, SCRIPT] + args, input=stdin, capture_output=True, text=True,
                       env=e, cwd=cwd or WORK, timeout=30, start_new_session=True)
    outputs.append(p.stdout + p.stderr)
    return p


def probe_cmd(*names):
    code = ("import json,os,sys,time; d = {k: os.environ.get(k) for k in sys.argv[2:]}; "
            "d['_started'] = time.time(); json.dump(d, open(sys.argv[1], 'w'))")
    return ["--", sys.executable, "-c", code, PROBE] + list(names)


def probe():
    try:
        with open(PROBE, encoding="utf-8") as fh:
            seen = json.load(fh)
        os.remove(PROBE)
        return seen
    except FileNotFoundError:
        return None


def tok():
    try:
        with open(TOKFILE, encoding="utf-8") as fh:
            return fh.read()
    except FileNotFoundError:
        return None


def label(t):
    return {CHILD: "child", PARENT: "LDAP token", ROOT: "root", STALE: "stale", None: "none"}.get(t, "other")


def set_tok(t):
    with open(TOKFILE, "w", encoding="utf-8") as fh:
        fh.write(t)
    os.chmod(TOKFILE, 0o600)


def clear_tok():
    if os.path.exists(TOKFILE):
        os.remove(TOKFILE)


def taken():
    r = list(state["requests"])
    state["requests"].clear()
    return r


_mod = []


def script_mod():
    """The script under test, imported once."""
    if not _mod:
        sys.dont_write_bytecode = True  # leave no __pycache__ in the skill
        spec = importlib.util.spec_from_file_location("vault_secrets", SCRIPT)
        m = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(m)
        _mod.append(m)
    return _mod[0]


def private(path):
    """Only its owner can read PATH: mode 600. On Windows, where Python reports
    every file as 666, an access list that grants read to nobody besides the
    owner, SYSTEM and Administrators -- the script's own rule (TASK-0227)."""
    if not os.path.exists(path):
        return False
    if os.name == "nt":
        m = script_mod()
        return m.windows_other_readers(*m.windows_read_grants(path)) == []
    return stat.S_IMODE(os.stat(path).st_mode) == 0o600


def loosen(path):
    """Let others read PATH: mode 644; on Windows, a read grant to Everyone."""
    if os.name == "nt":
        subprocess.run(["icacls", path, "/grant", "*S-1-1-0:R"], check=True, capture_output=True)
    else:
        os.chmod(path, 0o644)


def tighten(path):
    """Undo loosen(): mode 600; on Windows, drop the Everyone grant again."""
    if os.name == "nt":
        subprocess.run(["icacls", path, "/remove:g", "*S-1-1-0"], check=True, capture_output=True)
    else:
        os.chmod(path, 0o600)


try:
    # T1 - LDAP login stores the read-only child, never the LDAP token.
    clear_tok(); taken()
    p = run(["login"], stdin=PASSWORD + "\n")
    creates = [x for x in taken() if x[1] == "auth/token/create"]
    check("T1 ldap login exits 0", p.returncode == 0, p.stderr.strip())
    check("T1 stored token is the read-only child, not the LDAP token", tok() == CHILD, "stored: " + label(tok()))
    check("T1 token file is mode 600", tok() is not None and private(TOKFILE))
    check("T1 the child is created by the LDAP token with workstation-read only",
          len(creates) == 1 and creates[0][2] == PARENT and creates[0][3]["policies"] == ["workstation-read"])

    # T2 - a wrong password fails with the login exit code and stores nothing.
    clear_tok()
    p = run(["login"], stdin="wrong-password\n")
    check("T2 wrong password exits 3 and stores nothing", p.returncode == 3 and tok() is None, p.stderr.strip())

    # T3 - token login stores a token as given, but never a root token.
    p = run(["login"], stdin=ROOT + "\n", env={"VAULT_AUTH_METHOD": "token"})
    check("T3 token login refuses to store a root token", p.returncode == 1 and tok() is None and "root" in p.stderr)
    p = run(["login"], stdin=CHILD + "\n", env={"VAULT_AUTH_METHOD": "token"})
    check("T3 token login stores a non-root token as given", p.returncode == 0 and tok() == CHILD, p.stderr.strip())

    # T4 - exec exports only the variables it was asked for.
    set_tok(CHILD)
    p = run(["exec", "--map", MAP, "GITHUB_TOKEN"] + probe_cmd("GITHUB_TOKEN", "PUSH_TOKEN"))
    seen = probe() or {}
    check("T4 exec runs the command", p.returncode == 0 and seen, p.stderr.strip())
    check("T4 the named variable arrives with Vault's value", seen.get("GITHUB_TOKEN") == GITHUB_VALUE)
    check("T4 an unnamed mapped variable is NOT exported", "PUSH_TOKEN" in seen and seen["PUSH_TOKEN"] is None)

    # T5 - an exported variable wins, and Vault is not consulted for it.
    taken()
    p = run(["exec", "--map", MAP, "GITHUB_TOKEN"] + probe_cmd("GITHUB_TOKEN"),
            env={"GITHUB_TOKEN": "from-the-environment"})
    seen = probe() or {}
    check("T5 an exported variable wins over Vault", seen.get("GITHUB_TOKEN") == "from-the-environment")
    check("T5 Vault is not consulted for it", not any(x[1].startswith("kv/") for x in taken()))
    p = run(["exec", "--map", MAP, "GITHUB_TOKEN"] + probe_cmd("GITHUB_TOKEN"),
            env={"GITHUB_TOKEN": "from-the-environment", "VAULT_ADDR": None})
    check("T5 with every named variable exported, exec needs no Vault at all (CI)",
          p.returncode == 0 and (probe() or {}).get("GITHUB_TOKEN") == "from-the-environment", p.stderr.strip())

    # T6 - --all exports every mapped variable.
    p = run(["exec", "--map", MAP, "--all"] + probe_cmd("GITHUB_TOKEN", "PUSH_TOKEN"))
    seen = probe() or {}
    check("T6 --all exports every mapped variable",
          seen.get("GITHUB_TOKEN") == GITHUB_VALUE and seen.get("PUSH_TOKEN") == PUSH_VALUE, p.stderr.strip())

    # T7 - naming nothing is refused.
    p = run(["exec", "--map", MAP] + probe_cmd("GITHUB_TOKEN"))
    check("T7 exec with no variable and no --all exits 2 and runs nothing", p.returncode == 2 and probe() is None)

    # T8 - plain http to anything but loopback is refused before any request.
    for cmd, stdin in ((["exec", "--map", MAP, "GITHUB_TOKEN"] + probe_cmd("GITHUB_TOKEN"), ""),
                       (["login"], PASSWORD + "\n")):
        p = run(cmd, stdin=stdin, env={"VAULT_ADDR": "http://vault.example.invalid:8200"})
        check("T8 %s refuses a non-loopback http:// address" % cmd[0],
              p.returncode == 1 and "cleartext" in p.stderr and probe() is None, p.stderr.strip())

    # T9 - a missing secret or field fails, names the variable and path, runs nothing.
    p = run(["exec", "--map", GONE_MAP, "GONE_TOKEN"] + probe_cmd("GONE_TOKEN"))
    check("T9 a missing secret exits 1, names variable and path, runs nothing",
          p.returncode == 1 and "GONE_TOKEN" in p.stderr and "ai-toolbox/never-written" in p.stderr
          and probe() is None, p.stderr.strip())
    p = run(["exec", "--map", GONE_MAP, "ODD_TOKEN"] + probe_cmd("ODD_TOKEN"))
    check("T9 a missing field exits 1 and names it", p.returncode == 1 and "nofield" in p.stderr and probe() is None)

    # T10 - a rejected token exits 3 and says to log in.
    set_tok(STALE)
    p = run(["exec", "--map", MAP, "GITHUB_TOKEN"] + probe_cmd("GITHUB_TOKEN"))
    check("T10 a rejected token exits 3, says login, runs nothing",
          p.returncode == 3 and "login" in p.stderr and probe() is None, p.stderr.strip())

    # T11 - check reports by name.
    set_tok(CHILD)
    p = run(["check", "--map", MAP], env={"PUSH_TOKEN": "exported"})
    check("T11 check exits 0 when everything is readable or shadowed", p.returncode == 0, (p.stdout + p.stderr).strip())
    check("T11 check reports a readable variable", "GITHUB_TOKEN: readable from kv/ai-toolbox/github#token" in p.stdout)
    check("T11 check names a shadowed variable", "PUSH_TOKEN: set in the environment, shadows Vault" in p.stdout)
    p = run(["check", "--map", GONE_MAP])
    check("T11 check exits 1 and says MISSING for an absent secret",
          p.returncode == 1 and "GONE_TOKEN: MISSING" in p.stdout, (p.stdout + p.stderr).strip())

    # T12 - put writes with a fresh login, merges, and uses check-and-set.
    set_tok(CHILD); taken()
    p = run(["put", "--map", MAP, "GITHUB_TOKEN"], stdin=PASSWORD + "\n" + NEW_VALUE + "\n")
    writes = [x for x in taken() if x[0] == "POST" and x[1] == "kv/data/ai-toolbox/github"]
    check("T12 put exits 0", p.returncode == 0, p.stderr.strip())
    check("T12 put writes with a fresh LDAP login, not the stored read-only token",
          len(writes) == 1 and writes[0][2] == PARENT, "writer: " + (label(writes[0][2]) if writes else "no write"))
    check("T12 put merges: other fields kept, value replaced",
          bool(writes) and writes[0][3]["data"] == {"token": NEW_VALUE, "note": "keep-me"})
    check("T12 put uses check-and-set on the version it read", bool(writes) and writes[0][3]["options"]["cas"] == 3)
    check("T12 a write leaves the stored token unchanged", tok() == CHILD)

    # T13 - logout revokes and removes.
    taken()
    p = run(["logout"])
    check("T13 logout revokes the token and removes the file",
          p.returncode == 0 and tok() is None
          and any(x[1] == "auth/token/revoke-self" and x[2] == CHILD for x in taken()), p.stderr.strip())

    # T14 - a malformed map line fails by line number and is never echoed.
    bad = write("bad.map", "GITHUB_TOKEN=ghp_PASTEDVALUE123\n")
    p = run(["check", "--map", bad])
    check("T14 a malformed map line fails with its line number, unechoed",
          p.returncode == 1 and "bad.map:1" in p.stderr and "ghp_PASTEDVALUE123" not in p.stdout + p.stderr)

    # T17-T25 - the AppRole method and several maps (TASK-0132).
    vault_dir = os.path.join(HOME, ".config", "vault")
    os.makedirs(vault_dir)
    def cred(name, secret_id, mode):
        path = os.path.join(vault_dir, name)
        with open(path, "w", encoding="utf-8") as fh:
            json.dump({"role_id": ROLE_ID, "secret_id": secret_id}, fh)
        os.chmod(path, mode)
        if os.name == "nt" and mode & 0o077:
            loosen(path)  # a mode never reaches a Windows access list
        return path
    APPROLE, LOOSE, BADSID = cred("app.approle", SECRET_ID, 0o600), cred("loose.approle", SECRET_ID, 0o644), \
        cred("bad.approle", "sid-wrong", 0o600)
    EXTRA = write("private.map", "PRIVATE_PASSWORD=kv/ai-toolbox/private#password\n")
    DUP = write("dup.map", "GITHUB_TOKEN=kv/ai-toolbox/elsewhere#token\n")
    approle = {"VAULT_AUTH_METHOD": "approle", "VAULT_APPROLE_FILE": APPROLE}

    clear_tok(); taken()
    current = state["store"]["ai-toolbox/github"][0]["token"]  # T12 rewrote it
    p = run(["exec", "--map", MAP, "GITHUB_TOKEN"] + probe_cmd("GITHUB_TOKEN"), env=approle)
    seen, r = probe() or {}, taken()
    revokes = [x for x in r if x[1] == "auth/token/revoke-self" and x[2] == APP]
    check("T17 approle exec delivers the value with no stored token and no prompt",
          p.returncode == 0 and seen.get("GITHUB_TOKEN") == current and tok() is None, p.stderr.strip())
    check("T17 the value was read with the AppRole token",
          any(x[1] == "kv/data/ai-toolbox/github" and x[2] == APP for x in r))
    check("T17 the AppRole token is revoked BEFORE the child starts",
          len(revokes) == 1 and "_started" in seen and revokes[0][4] < seen["_started"])

    p = run(["put", "--map", MAP, "GITHUB_TOKEN"], stdin=APP_VALUE + "\n", env=approle)
    r = taken()
    writes = [x for x in r if x[0] == "POST" and x[1] == "kv/data/ai-toolbox/github"]
    check("T18 approle put writes with the AppRole token, no password prompt",
          p.returncode == 0 and len(writes) == 1 and writes[0][2] == APP
          and writes[0][3]["data"]["token"] == APP_VALUE, p.stderr.strip())
    check("T18 the AppRole token is revoked after the write",
          any(x[1] == "auth/token/revoke-self" and x[2] == APP for x in r))

    p = run(["exec", "--map", MAP, "GITHUB_TOKEN"] + probe_cmd("GITHUB_TOKEN"),
            env=dict(approle, VAULT_APPROLE_FILE=LOOSE))
    check("T19 a credential file readable by others is refused before any login",
          p.returncode == 1 and probe() is None
          and ("can be read by S-1-1-0" if os.name == "nt" else "readable by group or others") in p.stderr
          and not any(x[1] == "auth/approle/login" for x in taken()), p.stderr.strip())

    p = run(["exec", "--map", MAP, "GITHUB_TOKEN"] + probe_cmd("GITHUB_TOKEN"),
            env=dict(approle, VAULT_APPROLE_FILE=BADSID))
    check("T20 a wrong secret_id exits 3 and runs nothing",
          p.returncode == 3 and "AppRole login failed" in p.stderr and probe() is None, p.stderr.strip())

    p = run(["login"], env=approle)
    check("T21 approle login verifies, prints policies, stores nothing",
          p.returncode == 0 and "ai-toolbox-app" in p.stdout and tok() is None
          and any(x[1] == "auth/token/revoke-self" and x[2] == APP for x in taken()), p.stderr.strip())

    set_tok(CHILD)
    p = run(["exec", "--map", MAP, "--map", EXTRA, "GITHUB_TOKEN", "PRIVATE_PASSWORD"]
            + probe_cmd("GITHUB_TOKEN", "PRIVATE_PASSWORD"))
    seen = probe() or {}
    check("T22 two --map files combine", p.returncode == 0 and seen.get("PRIVATE_PASSWORD") == PRIVATE_VALUE
          and seen.get("GITHUB_TOKEN") == APP_VALUE, p.stderr.strip())
    p = run(["exec", "--map", MAP, "--map", DUP, "GITHUB_TOKEN"] + probe_cmd("GITHUB_TOKEN"))
    check("T23 a variable mapped in two files is an error, not an override",
          p.returncode == 1 and "mapped twice" in p.stderr and probe() is None, p.stderr.strip())
    p = run(["exec", "PRIVATE_PASSWORD"] + probe_cmd("PRIVATE_PASSWORD"),
            env={"VAULT_SECRETS_MAPS": MAP + ":" + EXTRA})
    check("T24 VAULT_SECRETS_MAPS names the maps when no --map is given",
          p.returncode == 0 and (probe() or {}).get("PRIVATE_PASSWORD") == PRIVATE_VALUE, p.stderr.strip())

    clear_tok(); taken()
    p = run(["check", "--map", MAP, "--map", EXTRA], env=approle)
    check("T25 approle check reads every mapped variable and revokes its token",
          p.returncode == 0 and "PRIVATE_PASSWORD: readable" in p.stdout and "revoked after this check" in p.stdout
          and any(x[1] == "auth/token/revoke-self" and x[2] == APP for x in taken()), (p.stdout + p.stderr).strip())

    # T26 - exec ends with the command's own exit status, not its own 0.
    # The variable is exported, so no Vault state from earlier cases matters.
    p = run(["exec", "--map", MAP, "GITHUB_TOKEN", "--", sys.executable, "-c", "import sys; sys.exit(7)"],
            env={"GITHUB_TOKEN": "exported-t26"})
    check("T26 exec exits with the command's status", p.returncode == 7, "exit %s" % p.returncode)

    # T28-T35 - a declared backend (ADR-0034, TASK-0155): init, the local .env
    # backend, and exec refusing a CI backend. Each project is its own git repo,
    # so the ignore checks run against git's real resolution.
    def project(name, conf=None, example=None, gitignore=None):
        d = os.path.join(WORK, name)
        os.mkdir(d)
        subprocess.run(["git", "init", "-q", d], check=True, capture_output=True)
        for fname, text in ((CONF, conf), (".env.example", example), (".gitignore", gitignore)):
            if text is not None:
                with open(os.path.join(d, fname), "w", encoding="utf-8") as fh:
                    fh.write(text)
        return d
    def load_env_value(d, var):
        for line in (read(d, ".env") or "").splitlines():
            if line.startswith(var + "="):
                return line.split("=", 1)[1]
        return None
    def read(d, fname):
        try:
            with open(os.path.join(d, fname), encoding="utf-8") as fh:
                return fh.read()
        except FileNotFoundError:
            return None
    def ignored(d, fname):
        return subprocess.run(["git", "-C", d, "check-ignore", "-q", "--no-index", fname]).returncode == 0
    CONF = "secrets.conf"

    P = project("p-local")
    p = run(["init", "--backend", "local", "--project", "demo-app"], cwd=P)
    check("T28 init local exits 0", p.returncode == 0, p.stderr.strip())
    check("T28 init writes secrets.conf with backend and project",
          "backend = local\n" in (read(P, CONF) or "") and "project = demo-app\n" in (read(P, CONF) or ""))
    check("T28 init makes .env ignored and keeps .env.example addable",
          ignored(P, ".env") and ignored(P, ".env.local") and not ignored(P, ".env.example"))
    check("T28 init creates .env.example and no secrets.map for local",
          read(P, ".env.example") is not None and read(P, "secrets.map") is None)
    before = [read(P, f) for f in (CONF, ".gitignore", ".env.example")]
    p = run(["init", "--backend", "local", "--project", "demo-app"], cwd=P)
    check("T28 a second identical init changes nothing",
          p.returncode == 0 and "nothing to change" in p.stdout
          and [read(P, f) for f in (CONF, ".gitignore", ".env.example")] == before, p.stdout.strip())
    p = run(["init", "--backend", "vault", "--project", "demo-app"], cwd=P)
    check("T28 init refuses to redeclare a different backend, and leaves the file",
          p.returncode == 1 and "already declares" in p.stderr and read(P, CONF) == before[0], p.stderr.strip())

    for i, (args, why) in enumerate(((["--backend", "vault", "--project", "kv"], "reserved"),
                                     (["--backend", "local", "--project", "Demo_App"], "must match"),
                                     (["--backend", "gitlab", "--project", "demo"], "needs gitlab_project"),
                                     (["--backend", "local", "--project", "demo", "--github-repo", "o/demo"],
                                      "belongs to backend github"))):
        d = project("p-refused-%d" % i)
        p = run(["init"] + args, cwd=d)
        check("T29 init refuses (%s) and writes nothing" % why,
              p.returncode == 1 and why in p.stderr and sorted(os.listdir(d)) == [".git"], p.stderr.strip())

    V = project("p-vault", gitignore="!.env.example\n")
    p = run(["init", "--backend", "vault", "--project", "demo-vault"], cwd=V)
    check("T29 init vault starts a secrets.map on the project's own mount",
          p.returncode == 0 and "# EXAMPLE_TOKEN=demo-vault/example#token" in (read(V, "secrets.map") or ""),
          p.stderr.strip())
    check("T29 an earlier lone !.env.example cannot leave the template ignored",
          ignored(V, ".env") and not ignored(V, ".env.example"))

    B = project("p-badconf", conf="backend = local\nproject = demo\nflavour = mint\n")
    p = run(["check"], cwd=B)
    check("T30 an unknown secrets.conf key fails with its line number",
          p.returncode == 1 and "secrets.conf:3" in p.stderr, p.stderr.strip())

    LOCAL_VALUE, LOCAL_VALUE2, OTHER_VALUE = "VAL-local-1f3", "VAL-local-replaced-8d2", "VAL-other-5c9"
    with open(os.path.join(P, ".env.example"), "a", encoding="utf-8") as fh:
        fh.write("DEMO_TOKEN=\nOTHER_TOKEN=\n")
    p = run(["put", "DEMO_TOKEN"], stdin=LOCAL_VALUE + "\n", cwd=P)
    envfile = os.path.join(P, ".env")
    check("T31 local put writes .env", p.returncode == 0 and "DEMO_TOKEN=%s\n" % LOCAL_VALUE == read(P, ".env"),
          p.stderr.strip())
    check("T31 .env is mode 600", private(envfile))
    p = run(["put", "DEMO_TOKEN"], stdin=LOCAL_VALUE2 + "\n", cwd=P)
    check("T31 a second put replaces the line, never duplicates it",
          p.returncode == 0 and read(P, ".env") == "DEMO_TOKEN=%s\n" % LOCAL_VALUE2)
    p = run(["put", "NOT_DECLARED"], stdin="x\n", cwd=P)
    check("T31 put of a variable .env.example does not name exits 2", p.returncode == 2, p.stderr.strip())
    p = run(["put", "--map", MAP, "DEMO_TOKEN"], stdin="x\n", cwd=P)
    check("T31 --map with the local backend exits 2", p.returncode == 2, p.stderr.strip())

    Q = project("p-unignored", conf="backend = local\nproject = demo\n", example="DEMO_TOKEN=\n")
    p = run(["put", "DEMO_TOKEN"], stdin=LOCAL_VALUE + "\n", cwd=Q)
    check("T32 local put refuses while .env is not git-ignored, writes nothing",
          p.returncode == 1 and "not git-ignored" in p.stderr and read(Q, ".env") is None, p.stderr.strip())

    p = run(["exec", "DEMO_TOKEN"] + probe_cmd("DEMO_TOKEN", "OTHER_TOKEN"), cwd=P)
    seen = probe() or {}
    check("T33 local exec exports only the named variable from .env",
          p.returncode == 0 and seen.get("DEMO_TOKEN") == LOCAL_VALUE2 and seen.get("OTHER_TOKEN") is None,
          p.stderr.strip())
    p = run(["exec", "DEMO_TOKEN"] + probe_cmd("DEMO_TOKEN"), env={"DEMO_TOKEN": "from-the-environment"}, cwd=P)
    check("T33 an exported variable wins over .env", (probe() or {}).get("DEMO_TOKEN") == "from-the-environment")
    p = run(["exec", "OTHER_TOKEN"] + probe_cmd("OTHER_TOKEN"), cwd=P)
    check("T33 a variable missing from .env exits 1, names it, runs nothing",
          p.returncode == 1 and "OTHER_TOKEN" in p.stderr and probe() is None, p.stderr.strip())
    spaced = "  padded value  "
    run(["put", "OTHER_TOKEN"], stdin=spaced + "\n", cwd=P)
    run(["exec", "OTHER_TOKEN"] + probe_cmd("OTHER_TOKEN"), cwd=P)
    check("T33 a value with outer spaces round-trips through .env", (probe() or {}).get("OTHER_TOKEN") == spaced)

    run(["put", "OTHER_TOKEN"], stdin=OTHER_VALUE + "\n", cwd=P)
    p = run(["check"], cwd=P)
    check("T34 local check exits 0 and reports by name",
          p.returncode == 0 and ".env: git-ignored" in p.stdout and "DEMO_TOKEN: set in .env" in p.stdout,
          (p.stdout + p.stderr).strip())
    if os.path.exists(envfile):
        loosen(envfile)
    p = run(["check"], cwd=P)
    check("T34 local check fails on a .env others can read", p.returncode == 1
          and ("can be read by S-1-1-0" if os.name == "nt" else "mode 644") in p.stdout)
    if os.path.exists(envfile):
        tighten(envfile)
    with open(os.path.join(P, ".env.example"), "a", encoding="utf-8") as fh:
        fh.write("THIRD_TOKEN=\n")
    p = run(["check"], cwd=P)
    check("T34 local check says MISSING and exits 1", p.returncode == 1 and "THIRD_TOKEN: MISSING" in p.stdout)

    for backend, extra in (("github", ["--github-repo", "owner/demo"]), ("gitlab", ["--gitlab-project", "grp/demo"])):
        d = project("p-" + backend)
        run(["init", "--backend", backend, "--project", "demo"] + extra, cwd=d)
        p = run(["exec", "DEMO_TOKEN"] + probe_cmd("DEMO_TOKEN"), cwd=d)
        check("T35 exec refuses the %s backend: its values live in CI" % backend,
              p.returncode == 2 and "not readable here" in p.stderr and probe() is None, p.stderr.strip())

    # T36-T43 - provision a project's own mount, policies and AppRole, and a
    # login that hands that mount's read policy down (ADR-0034, TASK-0156).
    def writes_in(r):
        return [x for x in r if x[0] in ("POST", "PUT", "DELETE") and x[1] != "auth/token/revoke-self"]
    admin = {"VAULT_TOKEN": ADMIN}
    taken()
    p = run(["provision", "--dry-run"], cwd=V, env={"VAULT_ADDR": None})
    check("T36 provision --dry-run needs no Vault and makes no request",
          p.returncode == 0 and not taken() and "would ensure mount demo-vault/ (KV v2)" in p.stdout
          and 'path "demo-vault/data/*"' in p.stdout, (p.stdout + p.stderr).strip())

    p = run(["provision"], cwd=V, env=admin)
    w = writes_in(taken())
    check("T37 provision exits 0", p.returncode == 0, (p.stdout + p.stderr).strip())
    check("T37 provision creates a KV v2 mount named after the project",
          state["mounts"].get("demo-vault") == {"type": "kv", "options": {"version": "2"},
                                               "description": "demo-vault secrets (ADR-0034)"})
    check("T37 provision writes the three policies, each confined to the mount",
          sorted(k for k in state["policies"] if k.startswith("demo-vault-")) ==
          ["demo-vault-app", "demo-vault-read", "demo-vault-write"]
          and all('"demo-vault/data/*"' in state["policies"][k] and "@@" not in state["policies"][k]
                  and '"delete"' not in state["policies"][k]
                  for k in ("demo-vault-app", "demo-vault-read", "demo-vault-write")))
    check("T37 the AppRole carries only the app policy, with ADR-0031's limits",
          state["roles"].get("demo-vault") == {"token_policies": ["demo-vault-app"], "token_ttl": 600,
                                              "token_max_ttl": 1800, "secret_id_ttl": 31536000})
    check("T37 provision writes five objects with the admin token", len(w) == 5 and all(x[2] == ADMIN for x in w),
          "%d writes" % len(w))

    p = run(["provision"], cwd=V, env=admin)
    w = writes_in(taken())
    check("T38 a second provision writes nothing and says unchanged",
          p.returncode == 0 and not w and p.stdout.count("unchanged:") == 5, (p.stdout + p.stderr).strip())

    for name, drop_approle, why in (("legacy", False, "not KV v2"), ("clash", False, "different body"),
                                    ("noauth", True, "approle auth method is not enabled")):
        d = project("p-prov-" + name)
        run(["init", "--backend", "vault", "--project", name], cwd=d)
        saved = state["auth"].pop("approle/") if drop_approle else None
        taken()
        p = run(["provision"], cwd=d, env=admin)
        if saved:
            state["auth"]["approle/"] = saved
        check("T39 provision refuses (%s) before writing anything" % why,
              p.returncode == 1 and why in p.stderr and not writes_in(taken()), p.stderr.strip())
    p = run(["provision"], cwd=V, env={"VAULT_TOKEN": CHILD})
    check("T39 a token without the provisioner policy is told what it needs",
          p.returncode == 1 and "secrets-provisioner" in p.stderr and not writes_in(taken()), p.stderr.strip())

    taken()
    p = run(["provision"], cwd=V, env={"VAULT_TOKEN": ROOT})
    r = taken()
    check("T40 provision refuses a root token before touching Vault's configuration",
          p.returncode == 1 and "root" in p.stderr and not any(x[1].startswith("sys/") for x in r), p.stderr.strip())
    p = run(["provision"], cwd=V, env=approle)
    check("T40 an AppRole identity cannot provision", p.returncode == 1 and "cannot provision" in p.stderr
          and not writes_in(taken()), p.stderr.strip())

    p = run(["provision"], cwd=P, env=admin)
    check("T41 provision on a non-vault backend exits 2", p.returncode == 2, p.stderr.strip())

    clear_tok(); taken()
    p = run(["login"], stdin=PASSWORD + "\n", cwd=V)
    creates = [x for x in taken() if x[1] == "auth/token/create"]
    check("T43 login in a vault project hands its mount's read policy down",
          p.returncode == 0 and tok() == CHILD_PROJ and len(creates) == 1
          and creates[0][3]["policies"] == ["workstation-read", "demo-vault-read"], p.stderr.strip())
    O = project("p-vault-other")
    run(["init", "--backend", "vault", "--project", "other-proj"], cwd=O)
    clear_tok(); taken()
    p = run(["login"], stdin=PASSWORD + "\n", cwd=O)
    creates = [x for x in taken() if x[1] == "auth/token/create"]
    check("T43 a policy the login lacks is not requested, and the human is told",
          p.returncode == 0 and tok() == CHILD and "does not carry other-proj-read" in p.stderr
          and bool(creates) and creates[0][3]["policies"] == ["workstation-read"], p.stderr.strip())

    # T44-T49 - put and check on the CI backends (ADR-0034, TASK-0157): GitHub
    # through a `gh` shim that records its argv and stdin, GitLab against the
    # loopback stub above.
    GH_VALUE, GL_VALUE, GL_VALUE2 = "VAL-github-secret-2b7", "VAL-gitlab-var-4e0", "VAL-gitlab-var2-9f6"
    shim_dir = os.path.join(WORK, "shim")
    os.mkdir(shim_dir)
    GH_LOG = os.path.join(WORK, "gh.json")
    with open(os.path.join(shim_dir, "gh"), "w", encoding="utf-8") as fh:
        fh.write("#!%s\nimport json, sys\n"
                 "args = sys.argv[1:]\n"
                 "if args[:2] == ['secret', 'list']:\n"
                 "    print(json.dumps([{'name': 'DEMO_TOKEN'}]))\n"
                 "else:\n"
                 "    json.dump({'argv': args, 'stdin': sys.stdin.read()}, open(%r, 'w'))\n"
                 % (sys.executable, GH_LOG))
    os.chmod(os.path.join(shim_dir, "gh"), 0o755)
    if os.name == "nt":
        # subprocess on Windows resolves a bare `gh` to gh.exe only -- no #! line,
        # no PATHEXT -- so the real gh would run instead of the shim above. Wrap
        # the shim as pip builds a console script: pip's launcher, a #! line
        # naming this Python, then a zip whose __main__.py is the shim.
        import platform
        import zipfile
        pip_spec = importlib.util.find_spec("pip")
        if pip_spec is None:
            raise SystemExit("test-vault-secrets: the Windows gh shim needs pip's launcher (python -m ensurepip)")
        launcher = os.path.join(os.path.dirname(pip_spec.origin), "_vendor", "distlib",
                                "t64-arm.exe" if platform.machine().lower() in ("arm64", "aarch64")
                                else "t64.exe" if sys.maxsize > 2 ** 32 else "t32.exe")
        packed = io.BytesIO()
        with zipfile.ZipFile(packed, "w") as z:
            z.write(os.path.join(shim_dir, "gh"), "__main__.py")
        with open(launcher, "rb") as fh, open(os.path.join(shim_dir, "gh.exe"), "wb") as out:
            out.write(fh.read() + b'#!"' + os.fsencode(sys.executable) + b'"\r\n' + packed.getvalue())
    shim = {"PATH": shim_dir + os.pathsep + os.environ.get("PATH", "")}
    G, L = os.path.join(WORK, "p-github"), os.path.join(WORK, "p-gitlab")
    for d in (G, L):
        with open(os.path.join(d, ".env.example"), "a", encoding="utf-8") as fh:
            fh.write("DEMO_TOKEN=\n")

    p = run(["put", "DEMO_TOKEN"], stdin=GH_VALUE + "\n", env=shim, cwd=G)
    try:
        with open(GH_LOG, encoding="utf-8") as fh:
            ghcall = json.load(fh)
    except FileNotFoundError:
        ghcall = {}
    check("T44 github put runs gh secret set on the declared repo", p.returncode == 0
          and ghcall.get("argv") == ["secret", "set", "DEMO_TOKEN", "--repo", "owner/demo"], p.stderr.strip())
    check("T44 the value reaches gh on stdin and never in its argv",
          ghcall.get("stdin") == GH_VALUE and GH_VALUE not in json.dumps(ghcall.get("argv")))
    p = run(["put", "NOT_DECLARED"], stdin="x\n", env=shim, cwd=G)
    check("T44 github put of an undeclared variable exits 2", p.returncode == 2, p.stderr.strip())

    with open(os.path.join(G, ".env.example"), "a", encoding="utf-8") as fh:
        fh.write("MISSING_TOKEN=\n")
    p = run(["check"], env=shim, cwd=G)
    check("T45 github check lists names only and says MISSING", p.returncode == 1
          and "DEMO_TOKEN: set in GitHub" in p.stdout and "MISSING_TOKEN: MISSING" in p.stdout,
          (p.stdout + p.stderr).strip())

    gl = "http://127.0.0.1:%d" % glserver.server_address[1]
    gitlab["requests"].clear()
    p = run(["put", "DEMO_TOKEN"], stdin=GL_VALUE + "\n",
            env={"GITLAB_URL": "http://gitlab.example.invalid", "GITLAB_TOKEN": GL_TOKEN}, cwd=L)
    check("T46 gitlab put refuses a non-loopback http:// without --allow-http, before any request",
          p.returncode == 1 and "cleartext" in p.stderr and "--allow-http" in p.stderr and not gitlab["requests"],
          p.stderr.strip())
    p = run(["put", "--allow-http", "DEMO_TOKEN"], stdin="x\n", env=shim, cwd=G)
    check("T46 --allow-http on another backend exits 2", p.returncode == 2, p.stderr.strip())

    glenv = {"GITLAB_URL": gl, "GITLAB_TOKEN": GL_TOKEN}
    p = run(["put", "DEMO_TOKEN"], stdin=GL_VALUE + "\n", env=glenv, cwd=L)
    check("T47 gitlab put creates a masked, protected variable",
          p.returncode == 0 and "created" in p.stdout and gitlab["vars"].get("DEMO_TOKEN", {}).get("value") == GL_VALUE
          and gitlab["vars"]["DEMO_TOKEN"].get("masked") is True and gitlab["vars"]["DEMO_TOKEN"].get("protected") is True,
          p.stderr.strip())
    gitlab["requests"].clear()
    p = run(["put", "DEMO_TOKEN"], stdin=GL_VALUE2 + "\n", env=glenv, cwd=L)
    verbs = [r[0] for r in gitlab["requests"]]
    check("T47 a second gitlab put updates in place (GET, then PUT), never a second create",
          p.returncode == 0 and "updated" in p.stdout and verbs == ["GET", "PUT"]
          and gitlab["vars"]["DEMO_TOKEN"]["value"] == GL_VALUE2, "%s %s" % (verbs, p.stderr.strip()))
    p = run(["put", "DEMO_TOKEN"], stdin=GL_TOKEN + "\n" + GL_VALUE + "\n", env={"GITLAB_URL": gl}, cwd=L)
    check("T47 with no GITLAB_TOKEN exported, put prompts for it and holds it in memory",
          p.returncode == 0 and gitlab["vars"]["DEMO_TOKEN"]["value"] == GL_VALUE, p.stderr.strip())

    p = run(["put", "DEMO_TOKEN"], stdin=GL_VALUE2 + "\n", env={"GITLAB_URL": gl, "GITLAB_TOKEN": "glpat-wrong"}, cwd=L)
    check("T48 a rejected GitLab token exits 1 and says what the token needs",
          p.returncode == 1 and "401" in p.stderr and "api scope" in p.stderr
          and gitlab["vars"]["DEMO_TOKEN"]["value"] == GL_VALUE, p.stderr.strip())

    with open(os.path.join(L, ".env.example"), "a", encoding="utf-8") as fh:
        fh.write("MISSING_TOKEN=\n")
    p = run(["check"], env=glenv, cwd=L)
    check("T49 gitlab check lists names only and says MISSING", p.returncode == 1
          and "DEMO_TOKEN: set in GitLab" in p.stdout and "MISSING_TOKEN: MISSING" in p.stdout
          and "VAL-gl-old-0e1" not in p.stdout + p.stderr, (p.stdout + p.stderr).strip())

    # T50-T55 - import moves values from an existing env file into the declared
    # backend, for a migrated repository (TASK-0158). Nothing is printed but names.
    MIG1, MIG2, STRAY = "VAL-migrated-a71", "VAL-migrated-b82", "VAL-stray-c93"
    IMP_LOCAL, IMP_GH, IMP_GL1, IMP_GL2 = "VAL-imp-local-d04", "VAL-imp-gh-e15", "VAL-imp-gl-f26", "VAL-imp-gl-0a7"
    IMP_CLEAN1, IMP_CLEAN2, IMP_KEYLINE = "VAL-imp-clean-1b8", "VAL-imp-clean-2c9", "VALIMPKEYLINE3D0"
    def write_in(d, fname, text, mode="w"):
        with open(os.path.join(d, fname), mode, encoding="utf-8") as fh:
            fh.write(text)
    write_in(V, ".env.example", "MIG_TOKEN=\nMIG_OTHER=\nUNMAPPED_TOKEN=\n", "a")
    write_in(V, "secrets.map", "MIG_TOKEN=demo-vault/mig#token\nMIG_OTHER=demo-vault/mig#other\n", "a")
    write_in(V, "old.env", "MIG_TOKEN=%s\nexport MIG_OTHER='%s'\nSTRAY_TOKEN=%s\nUNMAPPED_TOKEN=x\n"
             % (MIG1, MIG2, STRAY))

    taken()
    p = run(["import", "--from", "old.env", "--dry-run"], cwd=V, env={"VAULT_ADDR": None})
    check("T50 import --dry-run lists names and destinations, contacts nothing",
          p.returncode == 0 and not taken() and "would import MIG_TOKEN to demo-vault/mig#token" in p.stdout
          and "skipped STRAY_TOKEN: not in .env.example" in p.stdout and "skipped UNMAPPED_TOKEN" in p.stdout,
          (p.stdout + p.stderr).strip())

    p = run(["import", "--from", "old.env"], cwd=V, env={"VAULT_TOKEN": PARENT})
    w = [x for x in taken() if x[0] == "POST" and x[1] == "demo-vault/data/mig"]
    check("T51 vault import writes each mapped value into the project's mount",
          p.returncode == 0 and state["store"].get("demo-vault:mig", ({}, 0))[0] == {"token": MIG1, "other": MIG2}
          and len(w) == 2, (p.stdout + p.stderr).strip())
    check("T51 import leaves the source file in place and says so",
          os.path.exists(os.path.join(V, "old.env")) and "still holds every value" in p.stdout)

    p = run(["import", "--from", "old.env", "MIG_TOKEN", "STRAY_TOKEN"], cwd=V, env={"VAULT_TOKEN": PARENT})
    check("T52 naming a variable that cannot be imported exits 2 and writes nothing",
          p.returncode == 2 and not [x for x in taken() if x[0] == "POST" and "/data/" in x[1]], p.stderr.strip())

    write_in(P, "old.env", "DEMO_TOKEN=%s\n" % IMP_LOCAL)
    p = run(["import", "--from", "old.env", "DEMO_TOKEN"], cwd=P)
    check("T53 local import writes the value to .env", p.returncode == 0
          and load_env_value(P, "DEMO_TOKEN") == IMP_LOCAL, p.stderr.strip())
    p = run(["import", "--from", ".env"], cwd=P)
    check("T53 importing .env into the local backend exits 2", p.returncode == 2, p.stderr.strip())

    write_in(G, "old.env", "DEMO_TOKEN=%s\n" % IMP_GH)
    if os.path.exists(GH_LOG):
        os.remove(GH_LOG)
    p = run(["import", "--from", "old.env", "DEMO_TOKEN"], env=shim, cwd=G)
    try:
        with open(GH_LOG, encoding="utf-8") as fh:
            ghcall = json.load(fh)
    except FileNotFoundError:
        ghcall = {}
    check("T54 github import hands each value to gh on stdin",
          p.returncode == 0 and ghcall.get("stdin") == IMP_GH and IMP_GH not in json.dumps(ghcall.get("argv")),
          p.stderr.strip())

    write_in(L, "old.env", "DEMO_TOKEN=%s\nMISSING_TOKEN=%s\n" % (IMP_GL1, IMP_GL2))
    p = run(["import", "--from", "old.env"], stdin=GL_TOKEN + "\n", env={"GITLAB_URL": gl}, cwd=L)
    check("T55 gitlab import sets every declared variable, asking for the token once",
          p.returncode == 0 and gitlab["vars"]["DEMO_TOKEN"]["value"] == IMP_GL1
          and gitlab["vars"].get("MISSING_TOKEN", {}).get("value") == IMP_GL2
          and gitlab["vars"]["MISSING_TOKEN"].get("masked") is True, (p.stdout + p.stderr).strip())

    # T58-T60 - Vault enforces TOTP on the ldap login: the script completes it.
    state["mfa"] = "totp"
    clear_tok(); taken()
    p = run(["login"], stdin=PASSWORD + "\n" + MFA_CODE + "\n")
    reqs = taken()
    val = [x for x in reqs if x[1] == "sys/mfa/validate"]
    creates = [x for x in reqs if x[1] == "auth/token/create"]
    check("T58 an ldap login that needs TOTP exits 0 and stores the child",
          p.returncode == 0 and tok() == CHILD, "%s: %s" % (label(tok()), p.stderr.strip()))
    check("T58 the code goes to sys/mfa/validate without a token, for the offered method",
          len(val) == 1 and val[0][2] is None and val[0][3] == {
              "mfa_request_id": MFA_REQUEST, "mfa_payload": {MFA_METHOD: [MFA_CODE]}})
    check("T58 the child is created with the token validate returned",
          len(creates) == 1 and creates[0][2] == PARENT)
    # The prompt text: Windows prints none for a piped stdin, so ask the function.
    asked, mod58 = [], script_mod()
    real_prompt = mod58.prompt_secret
    mod58.prompt_secret = lambda text: asked.append(text) or MFA_CODE

    class FakeVault:
        def call(self, *a, **k):
            return {"auth": {"client_token": PARENT}}
    try:
        mod58.totp_validate(FakeVault(), "tester", {"mfa_request_id": MFA_REQUEST, "mfa_constraints": {
            "c": {"any": [{"type": "totp", "id": MFA_METHOD}]}}})
    finally:
        mod58.prompt_secret = real_prompt
    check("T58 the prompt names the user and not the code", asked == ["TOTP code for tester: "], str(asked))

    # One TOTP method id per constraint, whatever else a constraint offers.
    def mfa_payload(constraints):
        sent, asked = [], []
        mod = script_mod()
        mod.prompt_secret = lambda text: asked.append(text) or MFA_CODE

        class V:
            def call(self, method, path, *a, **k):
                sent.append((path, k.get("body")))
                return {"auth": {"client_token": PARENT}}
        try:
            mod.totp_validate(V(), "tester", {"mfa_request_id": MFA_REQUEST, "mfa_constraints": constraints})
            code = 0
        except SystemExit as e:
            code = e.code
        return sent, asked, code
    sent, asked, code = mfa_payload({"c": {"any": [{"type": "totp", "id": "t1"}, {"type": "totp", "id": "t2"}]}})
    check("T61 one constraint with two TOTP methods sends only the first",
          code == 0 and len(asked) == 1 and [b["mfa_payload"] for _, b in sent] == [{"t1": [MFA_CODE]}], str(sent))
    sent, asked, code = mfa_payload({"a": {"any": [{"type": "duo", "id": "d1"}, {"type": "totp", "id": "ta"}]},
                                     "b": {"any": [{"type": "totp", "id": "tb1"}, {"type": "totp", "id": "tb2"}]}})
    check("T61 two constraints send one id each and the code is asked once",
          code == 0 and len(asked) == 1 and [b["mfa_payload"] for _, b in sent]
          == [{"ta": [MFA_CODE], "tb1": [MFA_CODE]}], str(sent))
    sent, asked, code = mfa_payload({"a": {"any": [{"type": "totp", "id": "ta"}]},
                                     "b": {"any": [{"type": "duo", "id": "d1"}]}})
    check("T61 a constraint with only a non-TOTP method dies (3) before any prompt or validate call",
          code == 3 and sent == [] and asked == [], "%s %s %s" % (code, sent, asked))

    clear_tok(); taken()
    p = run(["login"], stdin=PASSWORD + "\n000000\n")
    check("T58 a wrong code exits 3 naming the user, stores nothing, and does not echo the code",
          p.returncode == 3 and tok() is None and "tester" in p.stderr and "000000" not in p.stdout + p.stderr,
          p.stderr.strip())
    p = run(["login"], stdin=PASSWORD + "\n\n")
    check("T58 an empty code is refused before validate",
          p.returncode == 1 and tok() is None and "empty TOTP code" in p.stderr, p.stderr.strip())

    state["mfa"] = "no-totp"
    taken()
    p = run(["login"], stdin=PASSWORD + "\n" + MFA_CODE + "\n")
    check("T59 a requirement with no TOTP method exits 3, asks for no code, stores nothing",
          p.returncode == 3 and tok() is None and "no TOTP method" in p.stderr
          and not any(x[1] == "sys/mfa/validate" for x in taken()), p.stderr.strip())

    state["mfa"] = None
    p = run(["login"], stdin=PASSWORD + "\n")
    check("T60 without MFA the login is unchanged (no TOTP prompt)",
          p.returncode == 0 and tok() == CHILD and "TOTP" not in p.stderr, p.stderr.strip())
    clear_tok()

    # T79 - a redirect is refused: urllib would re-send the token to whatever
    # host it names, http:// included. SINK is that second host; it records
    # what reaches it, so nothing depends on how the fake Vault answers.
    sunk = []

    class Sink(BaseHTTPRequestHandler):
        def do_GET(self):
            sunk.append((self.command, self.path, {k.lower(): v for k, v in self.headers.items()}))
            self.send_response(200)
            self.send_header("Content-Length", "2")
            self.end_headers()
            self.wfile.write(b"{}")
        do_POST = do_PUT = do_GET

        def log_message(self, *a):
            pass

    class Redirector(Sink):
        code = 307

        def do_GET(self):
            self.send_response(self.code)
            self.send_header("Location", "http://127.0.0.1:%d%s" % (sink.server_address[1], self.path))
            self.send_header("Content-Length", "0")
            self.end_headers()
        do_POST = do_PUT = do_GET
    sink = ThreadingHTTPServer(("127.0.0.1", 0), Sink)
    redirector = ThreadingHTTPServer(("127.0.0.1", 0), Redirector)
    for srv in (sink, redirector):
        threading.Thread(target=srv.serve_forever, daemon=True).start()
    redirect = "http://127.0.0.1:%d" % redirector.server_address[1]
    for Redirector.code in (301, 302, 303, 307, 308):
        sunk.clear()
        if os.path.exists(PROBE):
            os.remove(PROBE)
        p = run(["exec", "--map", MAP, "PUSH_TOKEN"] + probe_cmd("PUSH_TOKEN"),
                env={"VAULT_ADDR": redirect, "VAULT_TOKEN": CHILD})
        check("T79 a Vault answering %d is refused: the token goes nowhere else and nothing runs" % Redirector.code,
              p.returncode == 1 and "redirect" in p.stderr and not sunk and probe() is None,
              "second host got %d request(s), token %s: %s" % (
                  len(sunk), "sent" if any("x-vault-token" in h for _, _, h in sunk) else "not sent", p.stderr.strip()))
    sunk.clear()
    p = run(["check"], cwd=L, env={"GITLAB_URL": redirect, "GITLAB_TOKEN": GL_TOKEN})
    check("T79 a redirecting GitLab is refused the same way",
          p.returncode == 1 and "redirect" in p.stderr and not sunk,
          "second host got %d request(s), token %s: %s" % (
              len(sunk), "sent" if any("private-token" in h for _, _, h in sunk) else "not sent", p.stderr.strip()))
    sunk.clear()
    p = run(["reach"], env={"VAULT_ADDR": redirect})
    check("T79 reach does not call a redirecting Vault reachable",
          p.returncode == 1 and "redirect" in p.stdout and not sunk, (p.stdout + p.stderr).strip())

    # T80 - logout removes the token file even when the token cannot be revoked.
    for what, addr in (("unreachable", "http://127.0.0.1:1"), ("redirecting", redirect)):
        Redirector.code = 302  # urllib turns a POST answered 302 into a GET, token included
        sunk.clear()
        with open(TOKFILE, "w", encoding="utf-8") as fh:
            fh.write(STALE)
        p = run(["logout"], env={"VAULT_ADDR": addr})
        check("T80 logout with Vault %s removes the file, says the token was not revoked, exits 1" % what,
              p.returncode == 1 and tok() is None and "not revoked" in p.stderr
              and "logged out" not in p.stdout and not sunk, (p.stdout + p.stderr).strip())
        clear_tok()
    for srv in (sink, redirector):
        srv.shutdown()

    # T81 - import reads a file it did not write: a comment after a value is
    # dropped, and a line it cannot use is skipped by number, never echoed.
    write_in(P, "old2.env", 'npm_config_registry=x\nDEMO_TOKEN="%s"  # rotated in "May"\n' % IMP_CLEAN1)
    p = run(["import", "--from", "old2.env", "DEMO_TOKEN"], cwd=P)
    check("T81 import drops the comment after a quoted value and skips a foreign line by number",
          p.returncode == 0 and load_env_value(P, "DEMO_TOKEN") == IMP_CLEAN1
          and "skipped old2.env:1:" in p.stdout and "npm_config" not in p.stdout + p.stderr,
          (p.stdout + p.stderr).strip())
    write_in(P, "old2.env", "DEMO_TOKEN=%s#1 # note\n" % IMP_CLEAN2)
    p = run(["import", "--from", "old2.env"], cwd=P)
    check("T81 import drops the comment after an unquoted value, and keeps a # inside it",
          p.returncode == 0 and load_env_value(P, "DEMO_TOKEN") == IMP_CLEAN2 + "#1", (p.stdout + p.stderr).strip())
    write_in(P, "old2.env", "DEMO_TOKEN= # fill me in\n")
    p = run(["import", "--from", "old2.env", "DEMO_TOKEN"], cwd=P)
    check("T81 a variable followed only by a comment is empty, not the comment",
          p.returncode == 2 and "DEMO_TOKEN: empty or absent" in p.stdout
          and load_env_value(P, "DEMO_TOKEN") == IMP_CLEAN2 + "#1", (p.stdout + p.stderr).strip())
    # The second line looks like a variable; its "name" is part of the value.
    write_in(P, "old2.env", 'DEMO_TOKEN="first\n%s==\nlast"\nOTHER_TOKEN=%s\n' % (IMP_KEYLINE, IMP_CLEAN1))
    p = run(["import", "--from", "old2.env", "DEMO_TOKEN"], cwd=P)
    check("T81 a multi-line quoted value is refused by name and line range, no part of it echoed",
          p.returncode == 2 and load_env_value(P, "DEMO_TOKEN") == IMP_CLEAN2 + "#1"
          and "skipped old2.env:1-3: DEMO_TOKEN" in p.stdout and IMP_KEYLINE not in p.stdout + p.stderr,
          (p.stdout + p.stderr).strip())
    p = run(["import", "--from", "old2.env", "OTHER_TOKEN", "--dry-run"], cwd=P)
    check("T81 the line after a multi-line value is read again",
          "OTHER_TOKEN" in p.stdout and "OTHER_TOKEN: empty or absent" not in p.stdout, (p.stdout + p.stderr).strip())

    # T62-T71 run inside this same fake server and temporary HOME.
    with open("tests/vault-session-cases.py", encoding="utf-8") as session_cases:
        exec(compile(session_cases.read(), "tests/vault-session-cases.py", "exec"), globals())

    # T42 - nothing this script did, in any case above, asked Vault to delete.
    check("T42 no DELETE request was ever sent", "DELETE" not in state["methods"])

    # T15 - nothing secret in any output, across every run above.
    blob = "\n".join(outputs)
    leaked = [name for name, s in (("password", PASSWORD), ("LDAP token", PARENT), ("child token", CHILD),
                                   ("root token", ROOT), ("stale token", STALE), ("new value", NEW_VALUE),
                                   ("push value", PUSH_VALUE), ("github value", GITHUB_VALUE),
                                   ("role_id", ROLE_ID), ("secret_id", SECRET_ID), ("AppRole token", APP),
                                   ("private value", PRIVATE_VALUE), ("approle-written value", APP_VALUE),
                                   ("local value", LOCAL_VALUE), ("replaced local value", LOCAL_VALUE2),
                                   ("other local value", OTHER_VALUE), ("admin token", ADMIN),
                                   ("project child token", CHILD_PROJ), ("github secret value", GH_VALUE),
                                   ("gitlab value", GL_VALUE), ("second gitlab value", GL_VALUE2),
                                   ("gitlab token", GL_TOKEN), ("gitlab row value", "VAL-gl-old-0e1"),
                                   ("migrated value", MIG1), ("second migrated value", MIG2), ("stray value", STRAY),
                                   ("cleaned import value", IMP_CLEAN1), ("second cleaned import value", IMP_CLEAN2), ("key line", IMP_KEYLINE),
                                   ("imported local value", IMP_LOCAL), ("imported github value", IMP_GH),
                                   ("imported gitlab value", IMP_GL1), ("second imported gitlab value", IMP_GL2),
                                   ("transitional session", TRANSITION), ("daily session", DAILY), ("project token", PROJECT_TOKEN), ("agent token", AGENT_TOKEN), ("session value", SESSION_VALUE), ("TOTP code", MFA_CODE), ("wrong TOTP code", "000000"))
              if s in blob]
    check("T15 no password, token or value in any output (%d runs)" % len(outputs), not leaked, ", ".join(leaked))

    # T16 - the repo's own map: well-formed, and documented in .env.example.
    mod = script_mod()

    # T27 - the Windows path: run the command, wait for it, exit with its status.
    def spawned(command):
        if os.path.exists(PROBE):
            os.remove(PROBE)
        try:
            with contextlib.redirect_stderr(io.StringIO()):  # die()'s message
                mod.run_command(command, dict(os.environ), spawn=True)
        except SystemExit as e:
            return e.code
        return None
    code = spawned([sys.executable, "-c", "import json,sys,time; time.sleep(0.5); "
                    "json.dump({}, open(sys.argv[1], 'w')); sys.exit(7)", PROBE])
    check("T27 on Windows, exec waits for the command and exits with its status",
          code == 7 and probe() == {}, "exit %s" % code)
    # An absolute path: a bare name searched along a WSL PATH can raise EACCES.
    code = spawned([os.path.join(WORK, "no-such-command-t27")])
    check("T27 on Windows, a missing command exits 127", code == 127, "exit %s" % code)

    # T56 - who besides the owner may read, on Windows (TASK-0227).
    me, other = "S-1-5-21-1-2-3-1001", "S-1-5-21-1-2-3-1002"
    check("T56 owner, SYSTEM, Administrators and OWNER RIGHTS are private",
          mod.windows_other_readers(me, [me, "S-1-5-18", "S-1-5-32-544", "S-1-3-4"]) == [])
    check("T56 Everyone, Users or another account is named",
          mod.windows_other_readers(me, [me, "S-1-1-0", "S-1-5-32-545", other])
          == sorted(["S-1-1-0", "S-1-5-32-545", other]))
    check("T56 a file with no access list is readable by everyone",
          mod.windows_other_readers(me, None) == ["everyone (the file has no access list)"])

    # T57 - real access lists, on Windows only.
    if os.name == "nt":
        acl_dir = tempfile.mkdtemp(dir=os.path.expanduser("~"))
        acl_file = os.path.join(acl_dir, "t57.approle")
        with open(acl_file, "w", encoding="utf-8") as fh:
            json.dump({"role_id": ROLE_ID, "secret_id": SECRET_ID}, fh)
        try:
            check("T57 a fresh file under the profile is private",
                  mod.windows_other_readers(*mod.windows_read_grants(acl_file)) == [])
            subprocess.run(["icacls", acl_file, "/grant", "*S-1-1-0:R"], capture_output=True)
            p = run(["exec", "--map", MAP, "GITHUB_TOKEN"] + probe_cmd("GITHUB_TOKEN"),
                    env={"VAULT_AUTH_METHOD": "approle", "VAULT_APPROLE_FILE": acl_file})
            check("T57 a file Everyone can read is refused before any login, with the fix",
                  p.returncode == 1 and "S-1-1-0" in p.stderr and "/remove:g *S-1-1-0" in p.stderr
                  and probe() is None and not any(x[1] == "auth/approle/login" for x in taken()),
                  p.stderr.strip())
        finally:
            os.remove(acl_file)
            os.rmdir(acl_dir)

    if not os.path.exists("secrets.map"):
        check("T16 secrets.map exists at the repo root", False)
    else:
        with open("secrets.map", encoding="utf-8") as fh:
            lines = [l.strip() for l in fh if l.strip() and not l.strip().startswith("#")]
        with open(".env.example", encoding="utf-8") as fh:
            documented = set(re.findall(r"(?m)^([A-Z_][A-Z0-9_]*)=", fh.read()))
        malformed = [i for i, l in enumerate(lines, 1) if not mod.MAP_LINE.match(l)]
        undocumented = [m["var"] for m in map(mod.MAP_LINE.match, lines) if m and m["var"] not in documented]
        check("T16 secrets.map lines are VAR=<mount>/<path>#<field>", not malformed,
              "entries %s" % malformed)
        check("T16 every secrets.map variable is documented in .env.example", not undocumented,
              ", ".join(undocumented))
        # TASK-0169: these paths name a private mount, so only the per-host map holds them.
        tracked = sorted(set(m["var"] for m in map(mod.MAP_LINE.match, lines) if m)
                         & {"GITLAB_PUSH_TOKEN", "GITLAB_TOKEN", "GITHUB_TOKEN"})
        check("T16 the tracked secrets.map maps no git remote token", not tracked, ", ".join(tracked))
    # T61-T64 (S020.T006) - reach: doctor.sh's start check. sys/health with no
    # token and no login, whatever token is stored, and one line saying why not.
    set_tok(CHILD); taken()
    p = run(["reach"], env={"VAULT_TOKEN": PARENT})
    seen = taken()
    check("T61 reach: a healthy Vault is reachable, exit 0",
          p.returncode == 0 and "reachable" in p.stdout, p.stdout + p.stderr)
    check("T61 reach sends one request, sys/health, with no token and no login",
          [(m, q.split("?")[0], tk) for m, q, tk, _, _ in seen] == [("GET", "sys/health", None)], repr(seen))
    state["health"] = 503
    p = run(["reach"]); taken()
    check("T62 reach: a sealed Vault exits 1 and says sealed", p.returncode == 1 and "sealed" in p.stdout, p.stdout + p.stderr)
    state["health"] = 200
    p = run(["reach"], env={"VAULT_ADDR": "https://vault.does-not-resolve.invalid:8200"})
    check("T63 reach: a name that does not resolve exits 1 and says so",
          p.returncode == 1 and "does not resolve" in p.stdout, p.stdout + p.stderr)
    p = run(["reach"], env={"VAULT_ADDR": None})
    check("T64 reach with no VAULT_ADDR exits 1 and names it", p.returncode == 1 and "VAULT_ADDR" in p.stdout + p.stderr,
          p.stdout + p.stderr)
    clear_tok()
finally:
    server.shutdown()
    glserver.shutdown()
    shutil.rmtree(WORK, ignore_errors=True)

failed = 0
for name, ok, detail in results:
    print("%s %s%s" % ("PASS" if ok else "FAIL", name, "" if ok or not detail else ": " + detail))
    failed += not ok
print("test-vault-secrets: %d/%d passed" % (len(results) - failed, len(results)))
sys.exit(1 if failed else 0)
TEST
