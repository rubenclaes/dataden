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
# On WSL, links (sign-ins and such) open in the Windows browser.
if [[ -z ${BROWSER:-} ]] && is_wsl && command -v wslview >/dev/null 2>&1; then export BROWSER=wslview; fi

STATE_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/dataden"
BREW_BIN=/home/linuxbrew/.linuxbrew/bin/brew

# Company settings (dataden install --org SOURCE): a git repo or folder, copied here on every update.
ORG_DIR="$STATE_DIR/org"
ORG_SOURCE_FILE="$STATE_DIR/org-source"

# Reads $ORG_DIR/org.conf into ORG_* variables. Only known keys, values taken literally: the file is
# parsed, never run.
ORG_NAME="" ORG_ATLASSIAN_SITE="" ORG_GITHUB_HOST="" ORG_PULSAR_ADMIN_URL="" ORG_WSL_MEMORY="" ORG_WSL_NETWORKING="" ORG_NET_CHECKS=""
org_load() {
  local key val
  [[ -f $ORG_DIR/org.conf ]] || return 0
  while IFS='=' read -r key val; do
    key=${key//[[:space:]]/}
    val=${val%$'\r'}
    val=${val#"${val%%[![:space:]]*}"}
    val=${val%"${val##*[![:space:]]}"}
    [[ $val == \"*\" || $val == \'*\' ]] && val=${val:1:${#val}-2}
    case $key in
      NAME|ATLASSIAN_SITE|GITHUB_HOST|PULSAR_ADMIN_URL|WSL_MEMORY|WSL_NETWORKING|NET_CHECKS) printf -v "ORG_$key" '%s' "$val" ;;
    esac
  done < <(grep -E '^[[:space:]]*[A-Z_]+[[:space:]]*=' "$ORG_DIR/org.conf")
}
org_load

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

# No usage tracking. The same lines are in dotfiles/zshrc; setup_privacy in install.sh also writes each
# tool's own setting, so it holds outside the terminal too (VS Code tasks, scripts).
export DO_NOT_TRACK=1 HOMEBREW_NO_ANALYTICS=1 GH_TELEMETRY=false COPILOT_TELEMETRY_DISABLED=true AZURE_CORE_COLLECT_TELEMETRY=false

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

# Company root certificates added by `dataden certs`. When present, tools that bring their own
# certificate list (Node, Python/uv, Azure CLI, Homebrew's curl) are pointed at Ubuntu's list too.
CERT_DIR=/usr/local/share/ca-certificates/dataden
if compgen -G "$CERT_DIR/*.crt" >/dev/null; then
  export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
  export NODE_EXTRA_CA_CERTS=$SSL_CERT_FILE REQUESTS_CA_BUNDLE=$SSL_CERT_FILE CURL_CA_BUNDLE=$SSL_CERT_FILE
fi
