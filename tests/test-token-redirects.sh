#!/usr/bin/env bash
# Prove that no script here re-sends its token to the host a redirect names
# (S019.T056). urllib follows a 3xx and copies every header, the token too,
# to the new address, so each script that sends one must refuse redirects.
# The Vault loader's own cases are T79 in tests/test-vault-secrets.sh.
#
# Each script is loaded from its file and calls a loopback server that answers
# with a redirect to a second one, which records what reaches it. Dummy
# tokens, no network; tests/validate.sh runs it.
#
# Usage: tests/test-token-redirects.sh
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 -B - <<'TEST'
import importlib.util
import json
import os
import re
import sys
import textwrap
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOKEN = "dummy-token-not-real"
for k in list(os.environ):  # a proxy would carry the loopback calls elsewhere
    if k.lower().endswith("_proxy"):
        del os.environ[k]
results = []


def serve(handler):
    srv = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    srv.seen = []
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, "http://127.0.0.1:%d" % srv.server_address[1]


class Plain(BaseHTTPRequestHandler):
    """Answers every request with one body that suits all three callers."""
    def reply(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        self.server.seen.append(" ".join(self.headers.values()))
        body = json.dumps({"ok": 1, "content": [{"type": "text", "text": "ok"}]}).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    do_GET = do_POST = reply

    def log_message(self, *a):
        pass


class Redirect(Plain):
    def reply(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        self.send_response(self.server.code)
        self.send_header("Location", other_url + self.path)
        self.send_header("Content-Length", "0")
        self.end_headers()
    do_GET = do_POST = reply


other, other_url = serve(Plain)
redirect, redirect_url = serve(Redirect)


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


vault_fetch = load("vault_fetch", "scripts/sandbox/vault-fetch.py")
with open(".github/workflows/ci-alert.yml", encoding="utf-8") as fh:
    program = re.search(r"^([ \t]*)python3 - <<'PY'\n(.*?)^\1PY[ \t]*$", fh.read(), re.S | re.M).group(2)
alert = {"__name__": "ci_alert_under_test"}
exec(compile(textwrap.dedent(program), "ci-alert.yml (embedded program)", "exec"), alert)
evals = load("evals_run", "evals/run.py")
evals.time.sleep = lambda *a: None
os.environ["ANTHROPIC_API_KEY"] = TOKEN


def ask_evals(url):
    evals.PROVIDERS["anthropic"] = (url,) + tuple(evals.PROVIDERS["anthropic"][1:])
    return evals.call_provider("anthropic", {"agent": None, "input": "x"})


CALLS = (("vault-fetch.py", lambda url: vault_fetch.call(url, "GET", "kv/data/x", token=TOKEN)),
         ("ci-alert.yml GET", lambda url: alert["http_call"](url, TOKEN)("GET", "repos/a/b")),
         ("ci-alert.yml POST", lambda url: alert["http_call"](url, TOKEN)("POST", "repos/a/b", {"x": 1})),
         ("evals/run.py", ask_evals))
for name, call in CALLS:
    other.seen.clear()
    try:
        call(other_url)
        ok, detail = any(TOKEN in h for h in other.seen), "token not sent"
    except Exception as e:
        ok, detail = False, "%s: %s" % (type(e).__name__, e)
    results.append(("%s reads a plain answer, its token sent to the configured server" % name, ok, detail))
    leaked, passed = [], []
    for redirect.code in (301, 302, 303, 307, 308):
        other.seen.clear()
        try:
            call(redirect_url)
            passed.append(redirect.code)
        except Exception:
            pass  # any failure will do: the job must not carry on
        if other.seen:
            leaked.append("%d%s" % (redirect.code, " with the token" if any(TOKEN in h for h in other.seen) else ""))
    results.append(("%s refuses a redirect: the second server gets nothing and the call fails" % name,
                    not leaked and not passed, "second server reached on %s; call succeeded on %s" % (leaked, passed)))

for name, ok, detail in results:
    print(("PASS  %s" % name) if ok else ("FAIL  %s: %s" % (name, detail)))
fails = [r for r in results if not r[1]]
if fails:
    print("test-token-redirects.sh: %d of %d case(s) FAILED" % (len(fails), len(results)))
    sys.exit(1)
print("test-token-redirects.sh: OK (%d cases)" % len(results))
TEST
