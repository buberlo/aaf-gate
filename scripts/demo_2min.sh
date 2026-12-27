#!/usr/bin/env bash
# Reproducible 2-minute CLI demo for aaf-gate.
# Runs the kill-switch and audit flow in a temporary directory and removes it on exit.
# Requires Python 3 and the standard library only.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORE="$ROOT/core"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

WORKDIR=""
if ! WORKDIR="$(mktemp -d /tmp/aaf-demo-XXXXXX)"; then
  fail "mktemp failed to create a temporary directory"
fi
if [[ -z "$WORKDIR" || ! -d "$WORKDIR" ]]; then
  fail "mktemp did not produce a usable temporary directory"
fi

DB="$WORKDIR/gate.sqlite"
AGENT="demo-agent"
CUSTOMER="demo-customer"
AUTHOR="demo-author"
TENANT="demo-tenant"

cleanup() {
  if [[ -n "${WORKDIR}" && -d "${WORKDIR}" ]]; then
    rm -rf "$WORKDIR"
  fi
}
trap cleanup EXIT

step() {
  echo
  echo "== $* =="
}

run_cli() {
  local expected="$1"
  shift
  local out
  local code
  set +e
  out="$(cd "$CORE" && python3 -m framework.cli "$@")"
  code=$?
  set -e
  printf '%s\n' "$out"
  if [[ "$code" -ne "$expected" ]]; then
    fail "expected exit $expected, got $code for: python3 -m framework.cli $*"
  fi
  LAST_JSON="$out"
}

assert_json() {
  local description="$1"
  local checker="$2"
  printf '%s' "$LAST_JSON" | (cd "$CORE" && python3 -c "$checker") || fail "$description"
}

echo "aaf-gate 2-minute CLI demo"
echo "Temporary database: $DB"
echo "Working tree is left unchanged; the temporary directory is removed on exit."

step "1. version"
run_cli 0 version
assert_json "version output" '
import json, sys
from framework.version import VERSION
body = json.loads(sys.stdin.read())
if body.get("ok") is not True:
    raise SystemExit(body)
core_version = body.get("core_version")
if core_version != VERSION:
    raise SystemExit(body)
if not isinstance(body.get("schema_version"), str) or not body["schema_version"]:
    raise SystemExit(body)
'

step "2. gate-init (agent principal)"
run_cli 0 gate-init --db "$DB" --principal "$AGENT" --tenant "$TENANT"
assert_json "gate-init output" '
import json, sys
body = json.loads(sys.stdin.read())
if body.get("ok") is not True:
    raise SystemExit(body)
if body.get("kind") != "agent":
    raise SystemExit(body)
if body.get("principal") != "demo-agent":
    raise SystemExit(body)
if body.get("tenant") != "demo-tenant":
    raise SystemExit(body)
'

step "3. add customer and author principals"
run_cli 0 gate-principal-add --db "$DB" --principal "$CUSTOMER" --tenant "$TENANT" --role customer
assert_json "customer principal" '
import json, sys
body = json.loads(sys.stdin.read())
if body.get("ok") is not True:
    raise SystemExit(body)
if body.get("kind") != "human":
    raise SystemExit(body)
if body.get("principal") != "demo-customer":
    raise SystemExit(body)
if body.get("roles") != ["customer"]:
    raise SystemExit(body)
if body.get("tenant") != "demo-tenant":
    raise SystemExit(body)
'
run_cli 0 gate-principal-add --db "$DB" --principal "$AUTHOR" --tenant "$TENANT" --role author
assert_json "author principal" '
import json, sys
body = json.loads(sys.stdin.read())
if body.get("ok") is not True:
    raise SystemExit(body)
if body.get("kind") != "human":
    raise SystemExit(body)
if body.get("principal") != "demo-author":
    raise SystemExit(body)
if body.get("roles") != ["author"]:
    raise SystemExit(body)
if body.get("tenant") != "demo-tenant":
    raise SystemExit(body)
'

step "4. agent stop is denied (principal_kind_forbidden)"
run_cli 1 gate-stop --db "$DB" --principal "$AGENT"
assert_json "agent stop denial" '
import json, sys
body = json.loads(sys.stdin.read())
if body.get("ok") is not False:
    raise SystemExit(body)
if body.get("command") != "gate-stop":
    raise SystemExit(body)
if body.get("reason") != "principal_kind_forbidden":
    raise SystemExit(body)
if body.get("changed") is not False:
    raise SystemExit(body)
if body.get("stopped") is not False:
    raise SystemExit(body)
'

step "5. customer stop succeeds"
run_cli 0 gate-stop --db "$DB" --principal "$CUSTOMER"
assert_json "customer stop" '
import json, sys
body = json.loads(sys.stdin.read())
if body.get("ok") is not True:
    raise SystemExit(body)
if body.get("command") != "gate-stop":
    raise SystemExit(body)
if body.get("reason") is not None:
    raise SystemExit(body)
if body.get("changed") is not True:
    raise SystemExit(body)
if body.get("stopped") is not True:
    raise SystemExit(body)
'
run_cli 0 gate-status --db "$DB" --tenant "$TENANT"
assert_json "status after customer stop" '
import json, sys
body = json.loads(sys.stdin.read())
if body.get("ok") is not True:
    raise SystemExit(body)
if body.get("stopped") is not True:
    raise SystemExit(body)
if body.get("changed_by") != "demo-customer":
    raise SystemExit(body)
if body.get("tenant") != "demo-tenant":
    raise SystemExit(body)
'

step "6. customer resume is denied (role_forbidden)"
run_cli 1 gate-resume --db "$DB" --principal "$CUSTOMER"
assert_json "customer resume denial" '
import json, sys
body = json.loads(sys.stdin.read())
if body.get("ok") is not False:
    raise SystemExit(body)
if body.get("command") != "gate-resume":
    raise SystemExit(body)
if body.get("reason") != "role_forbidden":
    raise SystemExit(body)
if body.get("changed") is not False:
    raise SystemExit(body)
if body.get("stopped") is not True:
    raise SystemExit(body)
'

step "7. author resume succeeds"
run_cli 0 gate-resume --db "$DB" --principal "$AUTHOR"
assert_json "author resume" '
import json, sys
body = json.loads(sys.stdin.read())
if body.get("ok") is not True:
    raise SystemExit(body)
if body.get("command") != "gate-resume":
    raise SystemExit(body)
if body.get("reason") is not None:
    raise SystemExit(body)
if body.get("changed") is not True:
    raise SystemExit(body)
if body.get("stopped") is not False:
    raise SystemExit(body)
'

step "8. gate-audit verifies the hash chain (verify.ok)"
run_cli 0 gate-audit --db "$DB" --tenant "$TENANT"
assert_json "audit log and chain verification" '
import json, sys
body = json.loads(sys.stdin.read())
if body.get("ok") is not True:
    raise SystemExit(body)
if body.get("tenant") != "demo-tenant":
    raise SystemExit(body)
verify = body.get("verify") or {}
if verify.get("ok") is not True:
    raise SystemExit(body)
if verify.get("count") != 4:
    raise SystemExit(body)
if verify.get("first_break") is not None:
    raise SystemExit(body)
if verify.get("head_mismatch") is not False:
    raise SystemExit(body)
events = body.get("events") or []
if len(events) != 4:
    raise SystemExit(body)
expected = [
    (1, "demo-agent", "agent", "gate_stop", "deny", "principal_kind_forbidden"),
    (2, "demo-customer", "human", "gate_stop", "allow", None),
    (3, "demo-customer", "human", "gate_resume", "deny", "role_forbidden"),
    (4, "demo-author", "human", "gate_resume", "allow", None),
]
for event, want in zip(events, expected):
    got = (
        event.get("sequence"),
        event.get("actor_id"),
        event.get("principal_kind"),
        event.get("operation"),
        event.get("outcome"),
        event.get("error_code"),
    )
    if got != want:
        raise SystemExit((got, want, event))
'

echo
echo "Demo completed: all checks passed."
