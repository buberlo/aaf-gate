#!/usr/bin/env bash
# Reproducible 2-minute CLI demo for aaf-gate.
# Runs the kill-switch and audit flow in a temporary directory and removes it on exit.
# Requires Python 3 and the standard library only.

set -u
set -o pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORE="$ROOT/core"
WORKDIR="$(mktemp -d /tmp/aaf-demo-XXXXXX)"
DB="$WORKDIR/gate.sqlite"
AGENT="demo-agent"
CUSTOMER="demo-customer"
AUTHOR="demo-author"
TENANT="demo-tenant"

cleanup() {
  rm -rf "$WORKDIR"
}
trap cleanup EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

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
  printf '%s' "$LAST_JSON" | python3 -c "$checker" || fail "$description"
}

echo "aaf-gate 2-minute CLI demo"
echo "Temporary database: $DB"
echo "Working tree is left unchanged; the temporary directory is removed on exit."

step "1. version"
run_cli 0 version
assert_json "version output" '
import json, sys
body = json.loads(sys.stdin.read())
assert body.get("ok") is True, body
assert isinstance(body.get("core_version"), str) and body["core_version"], body
assert isinstance(body.get("schema_version"), str) and body["schema_version"], body
'

step "2. gate-init (agent principal)"
run_cli 0 gate-init --db "$DB" --principal "$AGENT" --tenant "$TENANT"
assert_json "gate-init output" '
import json, sys
body = json.loads(sys.stdin.read())
assert body.get("ok") is True, body
assert body.get("kind") == "agent", body
assert body.get("principal") == "demo-agent", body
assert body.get("tenant") == "demo-tenant", body
'

step "3. add customer and author principals"
run_cli 0 gate-principal-add --db "$DB" --principal "$CUSTOMER" --tenant "$TENANT" --role customer
assert_json "customer principal" '
import json, sys
body = json.loads(sys.stdin.read())
assert body.get("ok") is True, body
assert body.get("kind") == "human", body
assert body.get("principal") == "demo-customer", body
assert body.get("roles") == ["customer"], body
assert body.get("tenant") == "demo-tenant", body
'
run_cli 0 gate-principal-add --db "$DB" --principal "$AUTHOR" --tenant "$TENANT" --role author
assert_json "author principal" '
import json, sys
body = json.loads(sys.stdin.read())
assert body.get("ok") is True, body
assert body.get("kind") == "human", body
assert body.get("principal") == "demo-author", body
assert body.get("roles") == ["author"], body
assert body.get("tenant") == "demo-tenant", body
'

step "4. agent stop is denied (principal_kind_forbidden)"
run_cli 1 gate-stop --db "$DB" --principal "$AGENT"
assert_json "agent stop denial" '
import json, sys
body = json.loads(sys.stdin.read())
assert body.get("ok") is False, body
assert body.get("command") == "gate-stop", body
assert body.get("reason") == "principal_kind_forbidden", body
assert body.get("changed") is False, body
assert body.get("stopped") is False, body
'

step "5. customer stop succeeds"
run_cli 0 gate-stop --db "$DB" --principal "$CUSTOMER"
assert_json "customer stop" '
import json, sys
body = json.loads(sys.stdin.read())
assert body.get("ok") is True, body
assert body.get("command") == "gate-stop", body
assert body.get("reason") is None, body
assert body.get("changed") is True, body
assert body.get("stopped") is True, body
'
run_cli 0 gate-status --db "$DB" --tenant "$TENANT"
assert_json "status after customer stop" '
import json, sys
body = json.loads(sys.stdin.read())
assert body.get("ok") is True, body
assert body.get("stopped") is True, body
assert body.get("changed_by") == "demo-customer", body
assert body.get("tenant") == "demo-tenant", body
'

step "6. customer resume is denied (role_forbidden)"
run_cli 1 gate-resume --db "$DB" --principal "$CUSTOMER"
assert_json "customer resume denial" '
import json, sys
body = json.loads(sys.stdin.read())
assert body.get("ok") is False, body
assert body.get("command") == "gate-resume", body
assert body.get("reason") == "role_forbidden", body
assert body.get("changed") is False, body
assert body.get("stopped") is True, body
'

step "7. author resume succeeds"
run_cli 0 gate-resume --db "$DB" --principal "$AUTHOR"
assert_json "author resume" '
import json, sys
body = json.loads(sys.stdin.read())
assert body.get("ok") is True, body
assert body.get("command") == "gate-resume", body
assert body.get("reason") is None, body
assert body.get("changed") is True, body
assert body.get("stopped") is False, body
'

step "8. gate-audit verifies the hash chain (verify.ok)"
run_cli 0 gate-audit --db "$DB" --tenant "$TENANT"
assert_json "audit log and chain verification" '
import json, sys
body = json.loads(sys.stdin.read())
assert body.get("ok") is True, body
assert body.get("tenant") == "demo-tenant", body
verify = body.get("verify") or {}
assert verify.get("ok") is True, body
assert verify.get("count") == 4, body
assert verify.get("first_break") is None, body
assert verify.get("head_mismatch") is False, body
events = body.get("events") or []
assert len(events) == 4, body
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
    assert got == want, (got, want, event)
'

echo
echo "Demo completed: all assertions passed."
