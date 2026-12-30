# shellcheck shell=bash
# shellcheck disable=SC2034  # variables are used by the scripts that source this file
# Shared helpers for install.sh and bin/dataden.

if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
  C_BOLD=$'\e[1m' C_DIM=$'\e[2m' C_GREEN=$'\e[32m' C_YELLOW=$'\e[33m' C_RED=$'\e[31m' C_CYAN=$'\e[36m' C_OFF=$'\e[0m'
  C_ACCENT=$'\e[38;5;39m' C_PINK=$'\e[38;5;213m'
else
  C_BOLD='' C_DIM='' C_GREEN='' C_YELLOW='' C_RED='' C_CYAN='' C_OFF='' C_ACCENT='' C_PINK=''
fi

step() { printf '\n%s==> %s%s\n' "$C_BOLD$C_CYAN" "$*" "$C_OFF"; }
info() { printf '    %s\n' "$*"; }
ok()   { printf '    %s✓%s %s\n' "$C_GREEN" "$C_OFF" "$*"; }
warn() { printf '    %s!%s %s\n' "$C_YELLOW" "$C_OFF" "$*"; }
fail() { printf '    %s✗%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; }
die()  { printf '%s✗ %s%s\n' "$C_RED" "$*" "$C_OFF" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
tilde() { printf '%s' "${1/#"$HOME"/\~}"; }   # /home/you/x -> ~/x for messages

# Print a package list file without comments or blank lines.
read_list() { sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^[[:space:]]*$/d' "$1"; }

is_wsl() { grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null; }

# Tracking off, company certificates, Windows browser: the same as in the terminal.
# shellcheck source=lib/env.sh
. "$DATADEN_HOME/lib/env.sh"

STATE_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/dataden"
BREW_BIN=/home/linuxbrew/.linuxbrew/bin/brew

# Company settings (dataden org use SOURCE): one .yml file, on disk or in a git repo. Every update
# turns it into the files in $ORG_DIR (lib/org-settings.py), which the rest of dataden applies.
ORG_DIR="$STATE_DIR/org"
ORG_SOURCE_FILE="$STATE_DIR/org-source"

# org_convert FILE [DIR]: check a settings file and turn it into DIR (default $ORG_DIR). A file with a
# mistake changes nothing: the message says what and where.
org_convert() {
  local out=${2:-$ORG_DIR}
  rm -rf "$out.new"
  if ! /usr/bin/python3 -I "$DATADEN_HOME/lib/org-settings.py" "$1" "$out.new"; then
    rm -rf "$out.new"
    return 1
  fi
  rm -rf "$out" && mv "$out.new" "$out"
}

# Reads $ORG_DIR/org.conf into ORG_* variables. Only known keys, values taken literally: the file is
# parsed, never run.
org_load() {
  local key val
  ORG_NAME="" ORG_ATLASSIAN_SITE="" ORG_SERVICE_DESK="" ORG_GITHUB_HOST="" ORG_PULSAR_ADMIN_URL="" ORG_WSL_MEMORY="" ORG_WSL_NETWORKING="" ORG_NET_CHECKS=""
  [[ -f $ORG_DIR/org.conf ]] || return 0
  while IFS='=' read -r key val; do
    key=${key//[[:space:]]/}
    val=${val%$'\r'}
    val=${val#"${val%%[![:space:]]*}"}
    val=${val%"${val##*[![:space:]]}"}
    [[ $val == \"*\" || $val == \'*\' ]] && val=${val:1:${#val}-2}
    case $key in
      NAME|ATLASSIAN_SITE|SERVICE_DESK|GITHUB_HOST|PULSAR_ADMIN_URL|WSL_MEMORY|WSL_NETWORKING|NET_CHECKS) printf -v "ORG_$key" '%s' "$val" ;;
    esac
  done < <(grep -E '^[[:space:]]*[A-Z_]+[[:space:]]*=' "$ORG_DIR/org.conf")
}
org_load

# What the last `dataden update` installed from the company settings (tools, extensions, ...).
ORG_APPLIED="$STATE_DIR/org-applied"
ORG_INSTALLED=(Brewfile apt.txt vscode-extensions.txt mcp-config.json certs/company.crt)

# org_refresh: the settings file is on this laptop and changed: read it again, so values such as the
# service desk or Pulsar URL work right away. What has to be installed waits for dataden update.
org_refresh() {
  local src err
  [[ -s $ORG_SOURCE_FILE ]] || return 0
  src=$(head -n 1 "$ORG_SOURCE_FILE")
  if [[ ! -f $src ]] || cmp -s "$src" "$ORG_DIR/settings.yml"; then return 0; fi
  if err=$(org_convert "$src" 2>&1); then
    org_load
    ok "Read $(tilde "$src") again" >&2
    if org_install_pending; then info "It adds tools, extensions or certificates: run ${C_ACCENT}dataden update${C_OFF}" >&2; fi
  else
    warn "$err" >&2
    info "Still using the previous company settings until that's fixed." >&2
  fi
}

# org_install_pending: true when the settings ask for tools, extensions, MCP servers or certificates
# the last update didn't install.
org_install_pending() {
  local f
  [[ -d $ORG_APPLIED ]] || return 1   # never updated with these settings yet: nothing to compare
  for f in "${ORG_INSTALLED[@]}"; do
    if [[ -e $ORG_DIR/$f || -e $ORG_APPLIED/$f ]] && ! cmp -s "$ORG_DIR/$f" "$ORG_APPLIED/$f"; then return 0; fi
  done
  return 1
}

org_mark_installed() {   # after an update: everything in the settings is installed
  rm -rf "$ORG_APPLIED"
  if [[ -d $ORG_DIR ]]; then cp -a "$ORG_DIR" "$ORG_APPLIED"; fi
}

# dataden's MCP servers plus the company's (company entries win), as one JSON file; prints its path.
mcp_defaults() {
  local out="$STATE_DIR/mcp-defaults.json" org="$ORG_DIR/mcp-config.json"
  mkdir -p "$STATE_DIR"
  if [[ -f $org ]]; then
    jq -s '{mcpServers: ((.[0].mcpServers // {}) + (.[1].mcpServers // {}))}' "$DATADEN_HOME/vscode/mcp-config.json" "$org" >"$out"
  else
    cp "$DATADEN_HOME/vscode/mcp-config.json" "$out"
  fi
  printf '%s' "$out"
}

# The VS Code extensions to install: dataden's list plus the company's, lower case, one per line.
wanted_extensions() {
  local files=("$DATADEN_HOME/packages/vscode-extensions.txt")
  # Only when there is one: a missing file would fail the whole pipeline under `set -o pipefail`.
  if [[ -f $ORG_DIR/vscode-extensions.txt ]]; then files+=("$ORG_DIR/vscode-extensions.txt"); fi
  cat "${files[@]}" |
    sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d' | tr '[:upper:]' '[:lower:]' | sort -u
}

# The wanted extensions that aren't installed yet, one per line. Some only run in VS Code's window on
# Windows, not in WSL (extensionKind "ui", or browser code only): those count when they're installed there.
missing_extensions() {
  local installed ext win_dir dir
  installed=$(code --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)   # VS Code not answering: all of them
  win_dir="$(windows_home)/.vscode/extensions"
  for ext in $(wanted_extensions); do
    if grep -qxF "$ext" <<<"$installed"; then continue; fi
    dir=''
    if [[ -f $win_dir/extensions.json ]]; then
      dir=$(jq -r --arg id "$ext" 'map(select(.identifier.id | ascii_downcase == $id))[0].relativeLocation // empty' \
        "$win_dir/extensions.json" 2>/dev/null || true)
    fi
    if [[ -n $dir ]] && jq -e '([.extensionKind] | flatten) == ["ui"] or (.browser and (.main | not))' "$win_dir/$dir/package.json" >/dev/null 2>&1; then continue; fi
    printf '%s\n' "$ext"
  done
}

# install_extension ID: in WSL, or on Windows when VS Code says it can't run in WSL. In that case
# `code` still exits with 0, so its message is what counts.
install_extension() {
  run_quiet --soft "Installing extension $1" code --install-extension "$1" --force || return 1
  grep -q 'declared to not run in this setup' "$LAST_OUTPUT" || return 0
  have powershell.exe || return 1
  # code.cmd by its full path: plain `code` can be Code.exe, which opens a window instead.
  # shellcheck disable=SC2016  # PowerShell variables
  local cmd='$c = Join-Path $env:LOCALAPPDATA "Programs\Microsoft VS Code\bin\code.cmd"
    if (-not (Test-Path $c)) { $c = (Get-Command code.cmd -ErrorAction Stop).Source }
    & $c --install-extension '"$1"' --force; exit $LASTEXITCODE'
  run_quiet --soft "Installing extension $1 on Windows" powershell.exe -NoProfile -Command "$cmd"
}

LOG_FILE="${XDG_CACHE_HOME:-$HOME/.cache}/dataden/install.log"
LAST_OUTPUT=""   # temp file holding the output of the last run_quiet command

fmt_duration() {   # 75 -> "1m 15s", 9 -> "9s"
  if (($1 < 60)); then printf '%ds' "$1"; else printf '%dm %02ds' $(($1 / 60)) $(($1 % 60)); fi
}

# Spinners only on a real terminal; CI logs and pipes get plain, calm output.
spinner_enabled() { [[ -t 1 && ${TERM:-dumb} != dumb && -z ${CI:-} && -z ${DATADEN_NO_SPINNER:-} ]]; }

# _spinner "label" OUTPUT_FILE: runs in the background next to a long command and draws
#   ⠹ label (12s) · latest line of the command's output
# It stops by itself when the script that started it exits.
_spinner() {
  local label=$1 out=$2 parent=$$ start=$SECONDS i=0 cols elapsed detail='' head room
  local frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  cols=$(tput cols 2>/dev/null || echo 80)
  while kill -0 "$parent" 2>/dev/null; do
    if ((i % 5 == 0)); then
      detail=$(tail -n 1 "$out" 2>/dev/null | tr '\r' '\n' | tail -n 1 |
        LC_ALL=C sed -e 's/\x1b\[[0-9;?]*[A-Za-z]//g' -e 's/^[[:space:]]*//' | LC_ALL=C tr -cd '[:print:]' || true)
    fi
    elapsed=$((SECONDS - start))
    head=$label
    if ((elapsed >= 2)); then head+=" ($(fmt_duration "$elapsed"))"; fi
    room=$((cols - ${#head} - 12))
    printf '\r\e[K    %s%s%s %s' "$C_ACCENT" "${frames[i % 10]}" "$C_OFF" "$head"
    if [[ -n $detail ]] && ((room > 12)); then
      if ((${#detail} > room)); then detail="${detail:0:room-1}…"; fi
      printf '  %s%s%s' "$C_DIM" "$detail" "$C_OFF"
    fi
    i=$((i + 1))
    sleep 0.1
  done
}

# run_quiet [--soft] "what" cmd args...
# Runs a chatty command with its output appended to $LOG_FILE (also kept in $LAST_OUTPUT so the
# caller can summarise it). On a terminal a spinner shows progress meanwhile. On failure, shows
# the last lines unless --soft. Returns the exit code.
run_quiet() {
  local soft=0 rc=0 spinner_pid=''
  if [[ $1 == --soft ]]; then soft=1; shift; fi
  local what=$1; shift
  [[ -n $LAST_OUTPUT ]] || LAST_OUTPUT=$(mktemp)
  : >"$LAST_OUTPUT"
  if spinner_enabled; then
    printf '\e[?25l'
    _spinner "$what" "$LAST_OUTPUT" &
    spinner_pid=$!
  fi
  # The command stays in the foreground, so Ctrl-C reaches it as usual.
  "$@" >"$LAST_OUTPUT" 2>&1 || rc=$?
  if [[ -n $spinner_pid ]]; then
    kill "$spinner_pid" 2>/dev/null || true
    wait "$spinner_pid" 2>/dev/null || true
    printf '\r\e[K\e[?25h'
  fi
  { printf '\n### %s: %s (exit %s)\n' "$what" "$*" "$rc"; cat "$LAST_OUTPUT"; } >>"$LOG_FILE"
  if [[ $rc -ne 0 && $soft -eq 0 ]]; then
    fail "$what failed. Last lines (full log: $(tilde "$LOG_FILE")):"
    tail -n 20 "$LAST_OUTPUT" | sed 's/^/      /' >&2
  fi
  return "$rc"
}

load_brew() {
  if [[ -x $BREW_BIN ]]; then eval "$("$BREW_BIN" shellenv)"; fi
}

asyncapi_tracking_off() { grep -q '"analyticsEnabled": *"false"' "${ASYNCAPI_METRICS_CONFIG_PATH:-$HOME/.asyncapi-analytics}" 2>/dev/null; }

# Prints the tools whose own tracking setting is still on (empty: all off).
tracking_on() {
  if have brew && ! brew analytics state 2>/dev/null | grep -q disabled; then echo Homebrew; fi
  if have gh && [[ $(gh config get telemetry 2>/dev/null) != disabled ]]; then echo "GitHub CLI"; fi
  if have az && ! grep -qiE '^[[:space:]]*collect_telemetry[[:space:]]*=[[:space:]]*(false|no|off|0)' "$HOME/.azure/config" 2>/dev/null; then echo "Azure CLI"; fi
  if have go && [[ $(go telemetry 2>/dev/null) != off ]]; then echo Go; fi
  if have asyncapi && ! asyncapi_tracking_off; then echo AsyncAPI; fi
  if have claude && ! jq -e '.env.DISABLE_TELEMETRY' "$HOME/.claude/settings.json" >/dev/null 2>&1; then echo "Claude Code"; fi
  return 0
}

# Windows %USERPROFILE% as a Linux path, empty when not on WSL.
windows_home() {
  is_wsl && have cmd.exe || return 0
  local p
  p=$(cd /mnt/c 2>/dev/null && cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r')
  if [[ -n $p ]]; then wslpath "$p"; fi
}

# A Windows known folder (Desktop, MyDocuments, Downloads) as a Linux path; empty outside WSL.
windows_folder() {
  is_wsl && have powershell.exe || return 0
  local cmd="[Environment]::GetFolderPath('$1')" p
  [[ $1 == Downloads ]] && cmd="(New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path"
  p=$(cd /mnt/c 2>/dev/null && powershell.exe -NoProfile -Command "$cmd" 2>/dev/null | tr -d '\r')
  if [[ -n $p ]]; then wslpath "$p"; fi
}

# A path as the user knows it: C:\Users\... for Windows folders, ~/... otherwise.
display_path() {
  if is_wsl && [[ $1 == /mnt/* ]]; then wslpath -w "$1"; else tilde "$1"; fi
}

# Copies windows/*.ps1 to %LOCALAPPDATA%\dataden (Windows won't run scripts from \\wsl$) and runs one.
# run_windows_script NAME.ps1 [ARGS...]
run_windows_script() {
  is_wsl || die "This only works inside WSL."
  have powershell.exe || die "powershell.exe not reachable from WSL (is Windows interop disabled?)."
  local win dir
  win=$(cd /mnt/c && cmd.exe /c 'echo %LOCALAPPDATA%' 2>/dev/null | tr -d '\r')
  [[ -n $win ]] || die "Could not find the Windows app data folder."
  dir="$(wslpath "$win")/dataden"
  mkdir -p "$dir" && cp "$DATADEN_HOME"/windows/* "$dir/"
  (cd /mnt/c && powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$dir/$1")" "${@:2}")
}

# Company root certificates added by `dataden certs` (lib/env.sh points the tools at them).
CERT_DIR=/usr/local/share/ca-certificates/dataden
