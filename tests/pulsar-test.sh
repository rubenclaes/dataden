#!/usr/bin/env bash
# Tests `dataden pulsar` against tests/pulsar_mock.py (needs python3, curl, jq).
set -euo pipefail
cd "$(dirname "$0")/.."

PORT=$((20000 + RANDOM % 20000))
python3 tests/pulsar_mock.py "$PORT" s3cret-token &
MOCK=$!
SANDBOX=$(mktemp -d)
trap 'kill $MOCK 2>/dev/null || true; rm -rf "$SANDBOX"' EXIT
for _ in $(seq 50); do curl -s "http://127.0.0.1:$PORT" >/dev/null && break; sleep 0.1; done

export XDG_CONFIG_HOME=$SANDBOX/config XDG_CACHE_HOME=$SANDBOX/cache   # never touch real config
export PULSAR_ADMIN_URL="http://127.0.0.1:$PORT/" PULSAR_TOKEN=s3cret-token
dd() { bin/dataden pulsar "$@" 2>&1; }
fails=0
# shellcheck disable=SC2001
expect() {   # expect "description" "needle" "output"
  if grep -qF -- "$2" <<<"$3"; then echo "  ok   $1"; else echo "  FAIL $1 (missing: $2)"; echo "$3" | sed 's/^/       | /'; fails=$((fails + 1)); fi
}
reject() {
  if grep -qF -- "$2" <<<"$3"; then echo "  FAIL $1 (unexpected: $2)"; fails=$((fails + 1)); else echo "  ok   $1"; fi
}

out=$(dd topics acme/events)
expect "topics: plain topic listed"            "acme/events/customers" "$out"
expect "topics: partitioned topic marked"      "acme/events/orders  (partitioned)" "$out"
reject "topics: partition children hidden"     "orders-partition-0" "$out"

out=$(dd peek acme/events/customers 2)
expect "peek: first message pretty JSON"       '"event": "CustomerCreated"' "$out"
expect "peek: publish time + key shown"        "2026-12-10T09:00:00.000Z  key: cust-101" "$out"
expect "peek: properties shown"                'properties: {"source": "crm"}' "$out"
expect "peek: second message"                  '"CustomerUpdated"' "$out"
reject "peek: stops at N"                      "plain text payload" "$out"

out=$(dd peek persistent://acme/events/customers 10 --latest)
expect "peek --latest: newest first"           "#1" "$out"
expect "peek: text payload shown as text"      "plain text payload" "$out"
expect "peek: stops cleanly at end of topic"   "#3" "$out"
reject "peek: no error at end of topic"        "✗" "$out"

out=$(dd peek acme/events/orders 1)
expect "peek partitioned: explains partition"  "Partitioned topic (2 partitions): showing partition 0" "$out"
expect "peek partitioned: reads partition 0"   '"order": 1' "$out"
out=$(dd peek acme/events/orders 1 --partition 1)
expect "peek --partition 1"                    '"order": 2' "$out"

out=$(dd peek acme/events/empty)
expect "peek empty topic"                      "The topic is empty." "$out"

out=$(dd stats acme/events/customers)
expect "stats: message count"                  "Messages published: 3" "$out"
expect "stats: human storage size"             "Storage:            2.5 MB" "$out"
expect "stats: subscription backlog"           "crm-sync: backlog 2, Shared, 2 consumer(s)" "$out"
out=$(dd stats acme/events/orders)
expect "stats partitioned"                     "Partitions:         2" "$out"

out=$(dd peek acme/events/nope || true)
expect "unknown topic: friendly error"         "topic acme/events/nope not found" "$out"
out=$(PULSAR_TOKEN=wrong dd topics acme/events || true)
expect "wrong token: friendly error"           "Check your token" "$out"
out=$(PULSAR_ADMIN_URL=http://127.0.0.1:1 dd topics acme/events || true)
expect "unreachable: friendly error"           "Can't reach" "$out"
out=$(env -u PULSAR_ADMIN_URL bin/dataden pulsar topics acme/events 2>&1 || true)
expect "no config: points to setup"            "dataden login pulsar" "$out"

# setup writes a private config file, and the token is never passed on a command line.
printf 'https://pulsar.example.com:8443/\nmy-token\n' | env -u PULSAR_ADMIN_URL -u PULSAR_TOKEN bin/dataden login pulsar >/dev/null 2>&1
conf=$XDG_CONFIG_HOME/dataden/pulsar.env
expect "setup: URL saved without trailing /"   "PULSAR_ADMIN_URL=https://pulsar.example.com:8443" "$(cat "$conf")"
expect "setup: file is private (600)"          "600" "$(stat -c %a "$conf")"
if grep -q 'curl.*PULSAR_TOKEN\|Bearer.*\$PULSAR_TOKEN.*curl' lib/pulsar.sh; then
  echo "  FAIL token on curl command line"; fails=$((fails + 1)); else echo "  ok   token passed via private header file"; fi

echo "pulsar tests: $fails failure(s)"
[[ $fails -eq 0 ]]
