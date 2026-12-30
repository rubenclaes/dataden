#!/usr/bin/env bash
# Second half of container-test.sh: runs as the non-root test user.
set -euxo pipefail
export DATADEN_GIT_NAME="CI Test" DATADEN_GIT_EMAIL="ci@example.invalid"

cd ~/dataden
time ./install.sh --yes | tee /tmp/rerun.log   # bootstrap.sh already installed once: re-runs must work
# An update should be short and calm: a summary, not every package name.
grep -q 'Up to date (took' /tmp/rerun.log
grep -q '\[1/' /tmp/rerun.log                     # numbered stages
# --dry-run asks nothing (with --yes), shows the plan and changes nothing.
./install.sh --dry-run --yes | tee /tmp/dry.log
grep -q 'Plan (dry run: nothing was changed)' /tmp/dry.log
# ...and must not keep the pipe open after it finishes (background sudo keep-alive).
start=$SECONDS; ./install.sh --yes | cat >/dev/null; [[ $((SECONDS - start)) -lt 40 ]]
if grep -E '^Using |^From https://' /tmp/rerun.log; then echo 'update output is too noisy'; exit 1; fi
if grep -qF $'\e[?25l' /tmp/rerun.log; then echo 'spinner drawn into a pipe'; exit 1; fi

# VS Code extensions, with a stand-in for the `code` command (there is no VS Code in the container):
# every extension on the list is installed, and a second run finds them all present.
fake_code=$(mktemp -d)
cat >"$fake_code/code" <<'FAKE'
#!/usr/bin/env bash
list="$(dirname "$0")/installed"
touch "$list"
case $1 in
  --list-extensions) cat "$list" ;;
  --install-extension) echo "$2" >>"$list" ;;
esac
FAKE
chmod +x "$fake_code/code"
PATH="$fake_code:$PATH" ./install.sh --yes >/tmp/vscode.log
grep -q 'Installed [0-9]* extension(s)' /tmp/vscode.log
grep -qx 'redhat.vscode-yaml' "$fake_code/installed"
PATH="$fake_code:$PATH" ./install.sh --yes >/tmp/vscode.log
grep -q 'All VS Code extensions present' /tmp/vscode.log
rm -rf "$fake_code"

eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
export PATH="$HOME/.local/bin:$PATH"
dataden doctor
# AsyncAPI tracking is off and the MCP servers are configured for Copilot and Claude Code.
grep -q '"analyticsEnabled":"false"' ~/.asyncapi-analytics
jq -e '.mcpServers.atlassian.url and .mcpServers.markitdown.command' ~/.copilot/mcp-config.json
# Registered in Claude Code with the right command. It no longer reports "Connected" in a folder that isn't
# trusted yet; whether the server answers is tested below, by talking to it.
[[ $(claude mcp get markitdown) == *"User config"*"/uvx"*markitdown-mcp* ]]
# A server still at an address dataden used before follows the move, in Copilot and Claude Code.
old_mcp=https://mcp.atlassian.com/v1/mcp new_mcp=$(jq -r '.mcpServers.atlassian.url' ~/dataden/vscode/mcp-config.json)
jq --arg u "$old_mcp" '.mcpServers.atlassian.url = $u' ~/.copilot/mcp-config.json >/tmp/mcp.json && mv /tmp/mcp.json ~/.copilot/mcp-config.json
claude mcp remove atlassian -s user >/dev/null
claude mcp add-json --scope user atlassian "$(jq -nc --arg u "$old_mcp" '{type: "http", url: $u}')" >/dev/null
./install.sh --yes >/dev/null
[[ $(jq -r '.mcpServers.atlassian.url' ~/.copilot/mcp-config.json) == "$new_mcp" && $new_mcp != "$old_mcp" ]]
[[ $(jq -r '.mcpServers.atlassian.url' ~/.claude.json) == "$new_mcp" ]]
# A removed server stays removed on the next update.
jq 'del(.mcpServers.atlassian)' ~/.copilot/mcp-config.json >/tmp/mcp.json && mv /tmp/mcp.json ~/.copilot/mcp-config.json
./install.sh --yes >/dev/null
if jq -e '.mcpServers.atlassian' ~/.copilot/mcp-config.json; then echo 'removed MCP server came back'; exit 1; fi
# MarkItDown answers over MCP (stdio), started exactly as configured.
mapfile -t markitdown < <(jq -r '.mcpServers.markitdown | [.command] + .args | .[]' ~/dataden/vscode/mcp-config.json)
mcp_out=$(printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' |
  { cat; sleep 20; } | timeout 90 "${markitdown[@]}" 2>/dev/null || true)
grep -q convert_to_markdown <<<"$mcp_out"
# The logo never prints when output isn't a terminal (scripts, CI, pipes).
[[ -z $(dataden logo) ]]
[[ -z $(dataden welcome) ]]

# Python environments work without installing packages into system Python.
venv_dir=$(mktemp -d)
trap 'rm -rf "$venv_dir"' EXIT
# Data tools: SQL on a CSV with DuckDB, and a SQLite database.
printf 'region,amount\nnorth,10\nsouth,5\nnorth,7\n' >"$venv_dir/sales.csv"
[[ $(duckdb -noheader -csv -c "SELECT sum(amount) FROM '$venv_dir/sales.csv' WHERE region = 'north'") == 17 ]]
[[ $(sqlite3 "$venv_dir/t.db" 'CREATE TABLE t(x); INSERT INTO t VALUES (42); SELECT x FROM t;') == 42 ]]
gh --version >/dev/null
lazygit --version >/dev/null
btop --version >/dev/null
zellij --version >/dev/null
copilot --version >/dev/null
# Cloud and development tools, as an analyst's shell sees them (JAVA_HOME comes from ~/.zshrc).
az version >/dev/null
zsh -i -c 'node --version && pnpm --version && java -version && mvn --version && go version && kubectl version --client' >/dev/null
/usr/bin/python3 -m venv "$venv_dir/venv"
"$venv_dir/venv/bin/python" -c 'import csv, json, sqlite3'
UV_CACHE_DIR="$venv_dir/cache" uv venv --offline --python /usr/bin/python3 "$venv_dir/uv-venv"
"$venv_dir/uv-venv/bin/python" -c 'import csv, json, sqlite3'
rm -rf "$venv_dir"
trap - EXIT

# API specs, with the real asyncapi and vacuum CLIs: valid ones pass, broken ones fail.
(cd ~/dataden/tests/specs/valid && dataden spec check)
if dataden spec check ~/dataden/tests/specs/broken/orders.openapi.yaml; then echo 'broken spec passed'; exit 1; fi
bash ~/dataden/tests/spec-diff-test.sh

# Interactive zsh starts cleanly with the managed config.
zsh -i -c 'echo "zsh ok: $DATADEN_HOME"; type csv >/dev/null'

# Tab completion for dataden is registered.
zsh -i -c 'whence -w _dataden && (( $+_comps[dataden] ))'

# --- Work and housekeeping commands (non-Windows parts; tests/windows-settings.Tests.ps1 covers Windows).
# says PATTERN CMD...: CMD's output (stdout and stderr) matches PATTERN. Captured first, so an early-exiting
# grep can't break the pipe (pipefail).
says() {
  local out
  out=$("${@:2}" 2>&1) || true
  grep -q -- "$1" <<<"$out" || { echo "expected '$1' from: ${*:2}"; echo "$out"; return 1; }
}
says 'convert FILE' dataden help
says 'Did you mean: dataden memory' dataden memroy
# Tab completion comes from the same command list as help.
# Every row of that list has exactly three fields (a | in a usage would split it).
awk '/^COMMAND_TABLE=\(/,/^\)/ { n = gsub(/\|/, "|"); if (n != 0 && n != 2) bad = 1 } END { exit bad }' ~/dataden/bin/dataden
[[ $(dataden _complete | cut -d: -f1 | paste -sd' ' -) == "desk jira log login spec pulsar convert share update doctor certs clean memory backup report org version uninstall" ]]
[[ $(dataden _complete pulsar | paste -sd' ' -) == 'topics peek stats' ]]
[[ $(dataden _complete spec diff old.yaml) == @spec ]]
[[ -z $(dataden _complete jira) ]]   # free text: nothing to offer

# memory: usage, and the WSL limit written into .wslconfig without touching anything else (CRLF kept).
says 'Ubuntu uses' dataden memory
conf=$(mktemp)
printf '[wsl2]\r\n# memory=8GB\r\nprocessors=4\r\n\r\n[experimental]\r\nautoMemoryReclaim=gradual\r\n' >"$conf"
DATADEN_WSLCONFIG=$conf dataden memory 6gb >/dev/null
grep -q $'^memory=6GB\r$' "$conf" && grep -q $'^processors=4\r$' "$conf" && grep -q $'^autoMemoryReclaim=gradual\r$' "$conf"
says 'WSL limit: 6GB' env DATADEN_WSLCONFIG="$conf" dataden memory
DATADEN_WSLCONFIG=$conf dataden memory default >/dev/null
grep -q $'^# memory=6GB\r$' "$conf"
printf '[experimental]\nx=1\n' >"$conf"
DATADEN_WSLCONFIG=$conf dataden memory 8GB >/dev/null
[[ $(grep -A1 '^\[wsl2\]' "$conf") == *$'\n'memory=8GB ]] && grep -q '^x=1$' "$conf"
rm -f "$conf"

# clean frees space and says how much.
says 'Freed' dataden clean

# backup: projects and settings in, caches and secrets out.
mkdir -p ~/projects/demo/node_modules/pkg ~/.ssh
echo 'region,amount' >~/projects/demo/data.csv
touch ~/projects/demo/node_modules/pkg/index.js ~/.ssh/id_test
says 'Saved' dataden backup
backup=$(ls ~/dataden-backups/dataden-backup-*.tar.gz)
tar -tzf "$backup" >/tmp/backup.list
grep -q '^./projects/demo/data.csv$' /tmp/backup.list
if grep -qE 'node_modules|\.ssh|\.cache/|pulsar.env' /tmp/backup.list; then echo 'backup holds caches or secrets'; exit 1; fi

# share copies to Downloads; report zips the checks.
dataden share ~/projects/demo/data.csv >/dev/null && [[ -f ~/Downloads/data.csv ]]
(cd /tmp && dataden report >/dev/null)
says doctor.txt unzip -l /tmp/dataden-report-*.zip
says 'GitHub API' unzip -p /tmp/dataden-report-*.zip doctor.txt   # the connections are in it

# doctor checks the connections too (in parallel).
says '✓ GitHub ' dataden doctor

# log: entries add up per task, one logged late goes in its place, and the week comes out as CSV.
export DATADEN_WORKLOG=/tmp/worklog
dataden log 8:00 standup >/dev/null
dataden log 8:30 ABC-1 order contract >/dev/null
dataden log 8:15 ABC-1 prep >/dev/null
[[ $(sed -n 2p "/tmp/worklog/$(date +%Y-%m).txt") == "$(date +%F) 08:15 ABC-1 prep" ]]
says '0:15  standup' dataden log
grep -q "^$(date +%F),\"standup\",0.25," <<<"$(dataden log week --csv)"
if dataden log 25:00 nonsense >/dev/null 2>&1; then echo 'log took 25:00'; exit 1; fi
# On a branch named after a Jira work item, the entry gets its key.
repo=$(mktemp -d)
git -C "$repo" init -q -b feature/ABC-9-refund
(cd "$repo" && dataden log refund event >/dev/null)
grep -q 'ABC-9 refund event$' "/tmp/worklog/$(date +%Y-%m).txt"
rm -rf "$repo"
unset DATADEN_WORKLOG
rm -rf /tmp/worklog

# convert: HTML and Excel to Markdown with MarkItDown.
printf '<h1>Quarterly report</h1><p>Revenue grew.</p>' >/tmp/report.html
dataden convert /tmp/report.html >/dev/null && grep -q '# Quarterly report' /tmp/report.md
uv run -q --no-project --with openpyxl python -c '
import openpyxl; wb = openpyxl.Workbook(); ws = wb.active
ws.append(["region", "amount"]); ws.append(["north", 17]); wb.save("/tmp/sales.xlsx")'
dataden convert /tmp/sales.xlsx >/dev/null && grep -q 'north' /tmp/sales.md

# login shows every service; jira explains how to sign in.
says 'GitHub (also Copilot CLI)' dataden login </dev/null
acli --version >/dev/null
have_xdg_open=$(command -v xdg-open) && [[ -n $have_xdg_open ]]   # acli's browser sign-in needs it
if dataden jira >/tmp/jira.log 2>&1; then echo 'jira worked without sign-in?'; exit 1; fi
grep -q 'dataden login jira' /tmp/jira.log
# desk: without a service_desk in the company settings, says how to add one.
if dataden desk >/tmp/desk.log 2>&1; then echo 'desk worked without settings?'; exit 1; fi
grep -q 'service_desk:' /tmp/desk.log
[[ $(dataden _complete desk | paste -sd' ' -) == 'all login new' ]]

# certs: a company CA (like a TLS-inspecting proxy) becomes trusted by curl, Node, Python and Java.
ca=$(mktemp -d)
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$ca/ca.key" -out "$ca/ca.pem" -days 2 -subj '/CN=Contoso Test Root CA' \
  -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign 2>/dev/null
openssl req -newkey rsa:2048 -nodes -keyout "$ca/site.key" -out "$ca/site.csr" -subj '/CN=localhost' 2>/dev/null
printf 'subjectAltName=DNS:localhost\nbasicConstraints=CA:FALSE\n' >"$ca/ext"
openssl x509 -req -in "$ca/site.csr" -CA "$ca/ca.pem" -CAkey "$ca/ca.key" -CAcreateserial -out "$ca/site.pem" -days 2 -extfile "$ca/ext" 2>/dev/null
openssl s_server -quiet -accept 8443 -cert "$ca/site.pem" -key "$ca/site.key" -www >/dev/null 2>&1 &
tls_server=$!
sleep 1
if curl -fsS https://localhost:8443 >/dev/null 2>&1; then echo 'untrusted certificate accepted'; exit 1; fi
says 'not a certificate authority' dataden certs --from "$ca/site.pem"
says 'Trusted: Contoso Test Root CA' dataden certs --from "$ca/ca.pem"
/usr/bin/curl -fsS https://localhost:8443 >/dev/null                  # Ubuntu's certificate store
zsh -i -c 'curl -fsS https://localhost:8443 >/dev/null'               # whichever curl the shell finds
zsh -i -c 'node -e "fetch(\"https://localhost:8443\").then(r => process.exit(r.ok ? 0 : 1), e => { console.error(e); process.exit(1) })"'
zsh -i -c 'uv run -q --no-project --python 3.12 python -c "import urllib.request; urllib.request.urlopen(\"https://localhost:8443\")"'
says '^dataden-' /home/linuxbrew/.linuxbrew/opt/openjdk@21/bin/keytool -list -cacerts -storepass changeit
says 'Contoso Test Root CA' dataden certs --list
says 'Nothing new' dataden certs --from "$ca/ca.pem"
./install.sh --yes >/dev/null   # an update keeps the certificate (and re-adds it to Java)
says '^dataden-' /home/linuxbrew/.linuxbrew/opt/openjdk@21/bin/keytool -list -cacerts -storepass changeit
dataden certs --remove >/dev/null
if /usr/bin/curl -fsS https://localhost:8443 >/dev/null 2>&1; then echo 'certificate still trusted after --remove'; exit 1; fi
if [[ $(/home/linuxbrew/.linuxbrew/opt/openjdk@21/bin/keytool -list -cacerts -storepass changeit) == *$'\n'dataden-* ]]; then
  echo 'certificate still in Java after --remove'; exit 1
fi
kill "$tls_server"
rm -rf "$ca"

# gitleaks: a commit with a token is stopped, a clean one goes through, the repo's own hooks still run.
repo=$(mktemp -d)
git -C "$repo" init -q
printf '#!/bin/sh\ntouch "$(git rev-parse --git-dir)/own-hook-ran"\n' >"$repo/.git/hooks/commit-msg"
chmod +x "$repo/.git/hooks/commit-msg"
echo notes >"$repo/README.md"
git -C "$repo" add README.md && git -C "$repo" commit -qm clean
[[ -f $repo/.git/own-hook-ran ]]
echo "token = ghp_$(openssl rand -hex 18)" >"$repo/app.env"
git -C "$repo" add app.env
if git -C "$repo" commit -qm leak 2>/tmp/leak.log; then echo 'a token got committed'; exit 1; fi
says 'Commit stopped' cat /tmp/leak.log
git -C "$repo" commit -qm 'on purpose' --no-verify
rm -rf "$repo"

# Usage tracking is off in every tool's own settings.
says 'disabled' brew analytics state
[[ $(gh config get telemetry) == disabled ]]
grep -qiE '^collect_telemetry *= *false' ~/.azure/config
[[ $(go telemetry) == off ]]
jq -e '.env.DISABLE_TELEMETRY' ~/.claude/settings.json >/dev/null
says 'Usage tracking off' dataden doctor

# Company settings (--org): one .yml file; every setting is applied, and nothing in it is run.
org=$(mktemp -d)/contoso.yml
openssl req -x509 -newkey rsa:2048 -nodes -keyout /dev/null -out /tmp/contoso.crt -days 2 \
  -subj '/CN=Contoso Org Root CA' -addext basicConstraints=critical,CA:TRUE 2>/dev/null
cat >"$org" <<'EOF'
name: Contoso Test
atlassian_site: contoso-test.atlassian.net
service_desk: https://contoso-test.atlassian.net/servicedesk/customer/portal/3
pulsar_url: http://127.0.0.1:9
network_checks:
  Example site: https://example.com
  $(touch /tmp/org-conf-ran): https://example.com
brew: [hello]
apt: [figlet]
mcp_servers:
  contoso-docs: {type: http, url: "https://mcp.contoso-test.invalid/mcp", tools: ["*"]}
secret_patterns:
  - id: contoso-api-key
    regex: 'CTS-[0-9a-f]{32}'
    keywords: [cts-]
certificates: |
EOF
sed 's/^/  /' /tmp/contoso.crt >>"$org"
./install.sh --yes --org "$org" >/tmp/org.log
says 'Company settings: Contoso Test' cat /tmp/org.log
[[ ! -e /tmp/org-conf-ran ]]
command -v hello >/dev/null && command -v figlet >/dev/null
jq -e '.mcpServers["contoso-docs"]' ~/.copilot/mcp-config.json >/dev/null
says 'Contoso Org Root CA' dataden certs --list
dataden doctor >/tmp/net.log 2>&1 || true
says 'contoso-test.atlassian.net' cat /tmp/net.log
says 'Example site' cat /tmp/net.log
says 'Company settings: Contoso Test' dataden doctor
says 'contoso-test.atlassian.net' dataden org
says 'contoso-docs' dataden org
says 'portal/3' dataden org
says 'dataden desk login' dataden desk </dev/null   # settings found; asks to sign in
says '127.0.0.1:9' dataden pulsar topics acme/events   # the company Pulsar URL is the default
repo=$(mktemp -d)
git -C "$repo" init -q
echo "key = CTS-$(openssl rand -hex 16)" >"$repo/app.conf"
git -C "$repo" add app.conf
if git -C "$repo" commit -qm leak 2>/tmp/leak.log; then echo 'company secret pattern not applied'; exit 1; fi
says 'contoso-api-key' cat /tmp/leak.log
./install.sh --yes >/tmp/org.log   # remembered for later updates
says 'Company settings: Contoso Test' cat /tmp/org.log
# An edit counts right away; a new tool waits for dataden update.
echo 'service_desk: https://contoso-test.atlassian.net/servicedesk/customer/portal/7' >>"$org"
says 'portal/7' dataden org
echo 'vscode_extensions: [hediet.vscode-drawio]' >>"$org"
says "aren't installed yet" dataden org
./install.sh --yes >/dev/null
if grep -q "aren't installed yet" < <(dataden org 2>&1); then echo 'update did not install the new settings'; exit 1; fi
# A mistake in the file is refused with what and where, and the settings in use stay.
printf 'name: Typo\nbrwe: [kcat]\n' >/tmp/typo.yml
if dataden org use /tmp/typo.yml >/tmp/org.log 2>&1; then echo 'a typo was accepted'; exit 1; fi
says 'unknown setting "brwe"' cat /tmp/org.log
printf 'service_desk: https://contoso.atlassian.net/browse/X-1\n' >/tmp/typo.yml
if dataden org use /tmp/typo.yml >/tmp/org.log 2>&1; then echo 'a wrong service_desk was accepted'; exit 1; fi
says "service_desk: expected the portal's link" cat /tmp/org.log
says 'Company settings: Contoso Test' dataden org
# One git repo with a file per company: URL#name picks name.yml.
multi=$(mktemp -d)
git -C "$multi" init -q
cp "$org" "$multi/contoso.yml" && echo 'name: Fabrikam' >"$multi/fabrikam.yml"
git -C "$multi" add -A && git -C "$multi" -c user.name=t -c user.email=t@example.invalid commit -qm settings --no-verify
./install.sh --yes --org "$multi#fabrikam" >/tmp/org.log
says 'Company settings: Fabrikam' cat /tmp/org.log
says 'file fabrikam.yml' dataden org
./install.sh --yes --org "$multi#nope" >/tmp/org.log
says 'No nope.yml' cat /tmp/org.log
says 'contoso.yml fabrikam.yml' cat /tmp/org.log
./install.sh --yes --org "$org" >/dev/null   # back to the file for the checks below
rm -rf "$multi" "$repo" "$(dirname "$org")" /tmp/typo.yml /tmp/contoso.crt
# org new starts a file in ~/dataden-settings with nothing set but the name, and uses it.
dataden org remove >/dev/null
dataden org new "New Team" >/dev/null
says 'Company settings: New Team' dataden org
[[ $(grep -vE '^[[:space:]]*(#|$)' ~/dataden-settings/new-team.yml) == 'name: "New Team"' ]]
# A second one (another client) is started, but doesn't replace the settings in use.
dataden org new "Other Client" >/dev/null
[[ -f ~/dataden-settings/other-client.yml ]]
says 'Company settings: New Team' dataden org
dataden org remove >/dev/null
says 'Company settings: none' dataden org
rm -rf ~/dataden-settings

# Uninstall restores a clean state, keeping MCP servers that aren't dataden's.
jq '.mcpServers.mine = {"type": "http", "url": "https://example.invalid/mcp"}' ~/.copilot/mcp-config.json >/tmp/mcp.json &&
  mv /tmp/mcp.json ~/.copilot/mcp-config.json
dataden uninstall --yes
[[ ! -L ~/.zshrc ]]
[[ $(jq -c '.mcpServers | keys' ~/.copilot/mcp-config.json) == '["mine"]' ]]
if claude mcp get markitdown >/dev/null 2>&1; then echo 'markitdown left in Claude Code'; exit 1; fi
if git config --global --get-all include.path | grep dataden; then echo 'git include not removed'; exit 1; fi
[[ ! -e ~/.local/bin/dataden ]]
[[ -z $(git config --global --get core.hooksPath || true) ]]
echo "uninstall ok"
