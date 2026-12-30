#!/usr/bin/env bash
# dataden installer for Ubuntu on WSL.
# Safe to re-run: every step checks first and only changes what is missing or outdated.
# `dataden update` pulls the latest repo version and runs this script again.
set -euo pipefail

DATADEN_HOME="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/common.sh
source "$DATADEN_HOME/lib/common.sh"
# shellcheck source=lib/logo.sh
source "$DATADEN_HOME/lib/logo.sh"
# shellcheck source=lib/pulsar.sh
source "$DATADEN_HOME/lib/pulsar.sh"
# shellcheck source=lib/housekeeping.sh
source "$DATADEN_HOME/lib/housekeeping.sh"

usage() {
  cat <<EOF
Usage: ./install.sh [options]

  -y, --yes            never prompt (git name/email from DATADEN_GIT_NAME / DATADEN_GIT_EMAIL)
      --dry-run        run the checks and questions, show the plan, change nothing
      --skip-vscode    don't install VS Code extensions or settings
      --no-windows     don't run the Windows-side setup (font, VS Code WSL extension)
      --org SOURCE     company settings: a .yml file, a git URL, or URL#name for name.yml
                       in a repo (see docs/org-example.yml). Remembered for later updates.
  -h, --help           show this help
EOF
}

ASSUME_YES=0
DRY_RUN=0
SKIP_VSCODE=0
NO_WINDOWS=0
NEW_ORG=${DATADEN_ORG:-}
while [[ $# -gt 0 ]]; do
  case "$1" in
    -y|--yes)     ASSUME_YES=1; shift ;;
    --dry-run)    DRY_RUN=1; shift ;;
    --skip-vscode) SKIP_VSCODE=1; shift ;;
    --no-windows) NO_WINDOWS=1; shift ;;
    --org)        NEW_ORG=${2:?--org needs a git URL or folder}; shift 2 ;;
    --org=*)      NEW_ORG=${1#*=}; shift ;;
    -h|--help)    usage; exit 0 ;;
    *) usage; die "Unknown option: $1" ;;
  esac
done
[[ -t 0 ]] || ASSUME_YES=1

[[ -n ${DATADEN_LOGO_SHOWN:-} ]] || show_logo

START_SECONDS=$SECONDS
FIRST_RUN=0
[[ -f $STATE_DIR/installed ]] || FIRST_RUN=1
mkdir -p "$(dirname "$LOG_FILE")"
printf 'dataden install, %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" >"$LOG_FILE"
LAST_OUTPUT=$(mktemp)
SUDO_KEEPALIVE_PID=""
cleanup() {
  rm -f "$LAST_OUTPUT"
  if [[ -n $SUDO_KEEPALIVE_PID ]]; then kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true; fi
  if spinner_enabled; then printf '\e[?25h'; fi   # never leave the cursor hidden (e.g. after Ctrl-C)
}
trap cleanup EXIT

# A failed step ends with a calm explanation instead of a wall of text.
CURRENT_STAGE="getting started"
on_error() {   # on_error LINE COMMAND
  [[ $BASH_SUBSHELL -eq 0 ]] || return 0
  trap - ERR
  # Not every step runs through run_quiet: note where it stopped, so the log always has the cause.
  printf '\n### Stopped during "%s" at install.sh line %s: %s\n' "$CURRENT_STAGE" "$1" "$2" >>"$LOG_FILE"
  printf '\n%s  Something went wrong during: %s%s\n' "$C_BOLD$C_RED" "$CURRENT_STAGE" "$C_OFF"
  cat <<HELP
  Nothing is broken: every step is safe to repeat. Run the same command again and it
  continues where it stopped. If it fails again, the details are in:
    $(tilde "$LOG_FILE")
HELP
}
set -E
trap 'on_error "$LINENO" "$BASH_COMMAND"' ERR

declare -A STAGE_TITLE=(
  [step_apt]="Ubuntu packages and updates"
  [step_org]="Company settings"
  [step_azure]="Azure CLI and Atlassian CLI"
  [step_brew]="Command-line tools (Homebrew)"
  [step_dotfiles]="Shell, git, Pulsar and MCP settings"
  [step_ohmyzsh]="zsh and prompt"
  [step_windows]="Windows side: font and VS Code WSL extension"
  [step_vscode]="VS Code extensions"
)
STAGE_NO=0
STAGE_TOTAL=0
stage() {   # prints "▰▰▱▱  [n/N] title" for the calling step function
  STAGE_NO=$((STAGE_NO + 1))
  CURRENT_STAGE=${STAGE_TITLE[${FUNCNAME[1]}]}
  local bar='' i
  for ((i = 1; i <= STAGE_TOTAL; i++)); do
    if ((i <= STAGE_NO)); then bar+='▰'; else bar+='▱'; fi
  done
  printf '\n  %s%s%s  %s[%d/%d]%s %s%s%s\n' "$C_ACCENT" "$bar" "$C_OFF" "$C_DIM" "$STAGE_NO" "$STAGE_TOTAL" "$C_OFF" \
    "$C_BOLD" "$CURRENT_STAGE" "$C_OFF"
}

ask_yn() {   # ask_yn "Question" Y|N -> 0 for yes
  local answer hint="[Y/n]"
  [[ $2 == N ]] && hint="[y/N]"
  read -rp "    $1 $hint " answer
  answer=${answer:-$2}
  [[ $answer == [yY]* ]]
}

# ---------------------------------------------------------------------------
check_system() {
  step "Checking your system"
  if [[ -n ${DATADEN_FETCHED:-} ]]; then ok "$DATADEN_FETCHED"; fi
  # shellcheck disable=SC1091
  . /etc/os-release
  [[ ${ID:-} == ubuntu ]] || die "dataden needs Ubuntu (this is ${PRETTY_NAME:-unknown})."
  if [[ ${VERSION_ID:-} == 24.04 ]]; then ok "Ubuntu $VERSION_ID"; else warn "Made for Ubuntu 24.04; you have ${VERSION_ID:-?}. Continuing anyway."; fi
  if is_wsl; then ok "Running in WSL"; else warn "Not running in WSL: the Windows-side setup is skipped."; NO_WINDOWS=1; fi
  [[ $EUID -ne 0 ]] || die "Run this as your normal user, not root."
  if curl -fsS --max-time 10 -o /dev/null https://github.com 2>/dev/null; then
    ok "Internet connection"
  else
    die "Can't reach github.com. On a VPN? In Windows, edit %USERPROFILE%\\.wslconfig: set networkingMode=mirrored under [wsl2], run 'wsl --shutdown' in PowerShell, reopen Ubuntu and try again."
  fi
  local free_gb
  free_gb=$(df -Pk "$HOME" | awk 'NR == 2 {print int($4 / 1048576)}')
  if [[ ${free_gb:-0} -ge 8 ]]; then ok "${free_gb} GB free disk space"; else warn "Only ${free_gb} GB free; about 8 GB is needed."; fi
}

# Every question is asked here, before any work starts, so the rest runs unattended.
interview() {
  GIT_NAME=$(git config --global user.name 2>/dev/null || true)
  GIT_EMAIL=$(git config --global user.email 2>/dev/null || true)
  DO_PULSAR=0
  DO_WINDOWS=0
  if [[ $NO_WINDOWS -eq 0 && $FIRST_RUN -eq 1 ]]; then DO_WINDOWS=1; fi

  if [[ $ASSUME_YES -eq 1 ]]; then
    GIT_NAME=${GIT_NAME:-${DATADEN_GIT_NAME:-}}
    GIT_EMAIL=${GIT_EMAIL:-${DATADEN_GIT_EMAIL:-}}
    return 0
  fi

  if [[ $FIRST_RUN -eq 1 ]]; then
    step "What dataden will set up"
    cat <<PLAN
    - Ubuntu updates and the basics (git, zsh, curl)
    - AsyncAPI and OpenAPI tools: dataden spec check / diff, VS Code previews
    - A read-only Pulsar browser: dataden pulsar topics / peek / stats
    - Data: DuckDB (SQL on CSV/Parquet), SQLite, Python and uv
    - Git: GitHub CLI (gh), lazygit and readable diffs
    - Cloud and development: Azure CLI, Atlassian CLI (Jira), Node, Java 21, Go and kubectl
    - AI: Claude Code and GitHub Copilot CLI, with MCP servers for Atlassian and MarkItDown
    - A friendly terminal: zsh, a clean prompt, fuzzy history search (Ctrl-R)
    - VS Code extensions for specs, Python, SQLite, Markdown and Git$([[ $NO_WINDOWS -eq 0 ]] && printf '\n    - On Windows: the terminal font and the VS Code WSL extension')

    Takes about 5-10 minutes. Your Linux password is asked once.
PLAN
    step "A few questions first (then it runs by itself)"
  fi
  if [[ -z $GIT_NAME ]]; then
    while [[ -z $GIT_NAME ]]; do read -rp "    Your full name (for git): " GIT_NAME; done
  fi
  if [[ -z $GIT_EMAIL ]]; then
    while [[ $GIT_EMAIL != *@* ]]; do read -rp "    Your work email (for git): " GIT_EMAIL; done
  fi
  if [[ $FIRST_RUN -eq 1 && ! -f $PULSAR_CONF ]] && ask_yn "Connect to a Pulsar cluster now? (needs the admin URL and a token; can be done later)" N; then
    pulsar_prompt
    DO_PULSAR=1
  fi
  if [[ $DO_WINDOWS -eq 1 ]] && ! ask_yn "Also set up the Windows side (terminal font + VS Code WSL extension)?" Y; then
    DO_WINDOWS=0
  fi
  if [[ $FIRST_RUN -eq 1 && $DRY_RUN -eq 0 ]]; then
    ask_yn "Ready to start?" Y || { info "Nothing was changed. Run the same command again when you're ready."; exit 0; }
  fi
}

get_sudo() {
  if ! sudo -n true 2>/dev/null; then
    info "Enter your Linux password (needed for system packages, asked once):"
  fi
  sudo -v || die "Can't continue without sudo."
  # Keep sudo alive until this script exits (Homebrew and apt can take a while).
  # Its output is detached so it never holds a pipe (e.g. `dataden update | tee`) open.
  ( while kill -0 "$$" 2>/dev/null; do sudo -n true 2>/dev/null; sleep 50; done ) >/dev/null 2>&1 &
  SUDO_KEEPALIVE_PID=$!
}

# fetch URL: download to stdout. On failure, says what couldn't be downloaded and how to find out why
# (the usual cause is a company proxy or VPN), instead of only "Something went wrong".
fetch() {
  curl -fsSL --connect-timeout 15 --retry 2 "$1" && return 0
  fail "Could not download $1"
  info "To see which connections work: $(tilde "$DATADEN_HOME")/bin/dataden doctor   (company proxy? dataden certs)" >&2
  return 1
}

apt_install() {
  # No "recommended" extras: xdg-utils alone would otherwise pull in a desktop's worth of packages.
  run_quiet "Installing Ubuntu packages" sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@"
}

step_apt() {
  stage
  local pkgs=()
  mapfile -t pkgs < <(read_list "$DATADEN_HOME/packages/apt.txt")
  run_quiet "Refreshing the Ubuntu package list" sudo apt-get update
  apt_install "${pkgs[@]}"
  run_quiet "Applying Ubuntu security and bug-fix updates" sudo DEBIAN_FRONTEND=noninteractive apt-get upgrade -y
  local n
  n=$(grep -oE '^[0-9]+ upgraded' "$LAST_OUTPUT" | cut -d' ' -f1 || true)
  if [[ ${n:-0} -gt 0 ]]; then ok "Ubuntu: $n package(s) updated"; else ok "Ubuntu packages up to date"; fi
}

# Company settings: fetch the file (on disk or in a git repo), then apply what has to come early: company
# certificates (so downloads work behind a TLS-inspecting proxy), extra Ubuntu packages and WSL defaults.
step_org() {
  stage
  local src file
  src=$(head -n 1 "$ORG_SOURCE_FILE")
  if [[ -f $src ]]; then
    file=$src
  elif [[ -d $src && ! -d $src/.git ]]; then
    warn "Company settings are one .yml file now, and $(tilde "$src") is a folder"
    info "Example: docs/org-example.yml. Then: dataden org use FILE"
    return 0
  else
    # A git repo with one settings file, or one per company: URL#acerta means acerta.yml.
    local url=${src%%#*} name="" repo="$STATE_DIR/org-repo"
    if [[ $src == *'#'* ]]; then name=${src#*#}; fi
    [[ $name =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ || -z $name ]] || { warn "Company settings: \"$name\" isn't a name"; return 0; }
    if [[ -d $repo/.git && $(git -C "$repo" remote get-url origin 2>/dev/null) == "$url" ]]; then
      run_quiet --soft "Updating company settings" env GIT_TERMINAL_PROMPT=0 git -C "$repo" pull --ff-only ||
        warn "Could not update the company settings; using the last ones"
    else
      rm -rf "$repo"
      if ! run_quiet --soft "Downloading company settings" env GIT_TERMINAL_PROMPT=0 git clone --depth 1 "$url" "$repo"; then
        warn "Could not download the company settings from $url"
        info "Private repo? Sign in first (dataden login github), then run: dataden update"
        return 0
      fi
    fi
    local found=()
    mapfile -t found < <(find "$repo" -maxdepth 1 -type f \( -name '*.yml' -o -name '*.yaml' \) ! -name '.*' -printf '%f\n' | sort)
    if [[ -n $name ]]; then
      file=$repo/$name.yml
      [[ -f $file ]] || file=$repo/$name.yaml
    elif ((${#found[@]} == 1)); then
      file=$repo/${found[0]}
    fi
    if [[ ! -f ${file:-} ]]; then
      if [[ -n $name ]]; then warn "No $name.yml in $url"; else warn "Which company? $url has ${#found[@]} settings files"; fi
      if ((${#found[@]})); then info "Pick one: dataden org use $url#$(sed -E 's/\.ya?ml$//' <<<"${found[0]}")   (it has: ${found[*]})"; fi
      return 0
    fi
  fi
  org_convert "$file" || { warn "Company settings not applied: fix the file, then run dataden update"; return 0; }
  org_load
  ok "Company settings: ${ORG_NAME:-$(basename "$file" .yml)}"

  if [[ -f $ORG_DIR/certs/company.crt ]]; then
    "$DATADEN_HOME/bin/dataden" certs --from "$ORG_DIR/certs/company.crt" || warn "Could not add the company certificates"
  fi
  if [[ -s $ORG_DIR/apt.txt ]]; then
    local pkgs=()
    mapfile -t pkgs < <(read_list "$ORG_DIR/apt.txt")
    if ((${#pkgs[@]})); then apt_install "${pkgs[@]}" && ok "Company packages: ${pkgs[*]}"; fi
  fi
  # WSL defaults, only where the user hasn't chosen anything.
  local conf
  conf=$(wslconfig_path)
  if [[ -n $conf ]]; then
    if [[ -n $ORG_WSL_MEMORY && -z $(wslconfig_get "$conf" memory) ]]; then
      wslconfig_set "$conf" memory "$ORG_WSL_MEMORY" && ok "WSL memory limit: $ORG_WSL_MEMORY (after: wsl --shutdown)"
    fi
    if [[ -n $ORG_WSL_NETWORKING && -z $(wslconfig_get "$conf" networkingMode) ]]; then
      wslconfig_set "$conf" networkingMode "$ORG_WSL_NETWORKING" && ok "WSL networking: $ORG_WSL_NETWORKING (after: wsl --shutdown)"
    fi
  fi
}

step_azure() {
  stage
  if [[ ! -f /etc/apt/sources.list.d/azure-cli.sources ]]; then
    sudo mkdir -p /etc/apt/keyrings
    fetch https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor | sudo tee /etc/apt/keyrings/microsoft.gpg >/dev/null
    sudo chmod go+r /etc/apt/keyrings/microsoft.gpg
    printf 'Types: deb\nURIs: https://packages.microsoft.com/repos/azure-cli/\nSuites: %s\nComponents: main\nArchitectures: %s\nSigned-by: /etc/apt/keyrings/microsoft.gpg\n' \
      "$(lsb_release -cs)" "$(dpkg --print-architecture)" | sudo tee /etc/apt/sources.list.d/azure-cli.sources >/dev/null
    run_quiet "Refreshing the Ubuntu package list" sudo apt-get update
  fi
  if [[ ! -f /etc/apt/sources.list.d/acli.list ]]; then
    sudo mkdir -p -m 755 /etc/apt/keyrings
    fetch https://acli.atlassian.com/gpg/public-key.asc | sudo gpg --dearmor --yes -o /etc/apt/keyrings/acli-archive-keyring.gpg
    sudo chmod go+r /etc/apt/keyrings/acli-archive-keyring.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/acli-archive-keyring.gpg] https://acli.atlassian.com/linux/deb stable main" |
      sudo tee /etc/apt/sources.list.d/acli.list >/dev/null
    run_quiet "Refreshing the Ubuntu package list" sudo apt-get update
  fi
  apt_install azure-cli acli
  ok "az $(az version --query '"azure-cli"' -o tsv 2>/dev/null), acli $(acli --version 2>/dev/null | awk '{print $3}')"
}

step_brew() {
  stage
  if [[ ! -x $BREW_BIN ]]; then
    local script
    script=$(fetch https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)
    run_quiet "Installing Homebrew (a few minutes, only the first time)" env NONINTERACTIVE=1 /bin/bash -c "$script"
  fi
  load_brew
  export HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_INSTALL_CLEANUP=1
  run_quiet --soft "Refreshing Homebrew" brew update || warn "Could not refresh Homebrew (offline?); using cached package info"
  brew_bundle "$DATADEN_HOME/packages/Brewfile"
  if [[ -f $ORG_DIR/Brewfile ]]; then brew_bundle "$ORG_DIR/Brewfile"; fi
  run_quiet --soft "Tidying up old versions" brew cleanup || true

  # Company certificates (dataden certs): pick up new ones from Windows, and re-add them to Java after an upgrade.
  if compgen -G "$CERT_DIR/*.crt" >/dev/null; then
    "$DATADEN_HOME/bin/dataden" certs --refresh || warn "Could not refresh company certificates. Run: dataden certs"
  fi

}

# Install/upgrade one Brewfile and report only what changed.
brew_bundle() {
  local file=$1 installed upgraded total
  total=$(grep -cE '^(brew|cask) ' "$file" || true)
  # A slow or shaky connection can break off large downloads. Try once more, gently: two downloads at a
  # time over HTTP/1.1. What was already downloaded is kept, so only the rest is fetched.
  if ! run_quiet --soft "Checking $total tools from $(basename "$file") (installs new ones, upgrades outdated ones)" \
    brew bundle --file "$file"; then
    warn "Not every tool could be installed; trying the rest again, more slowly"
    run_quiet "Installing the remaining tools" env HOMEBREW_DOWNLOAD_CONCURRENCY=2 \
      HOMEBREW_CURLRC="${HOMEBREW_CURLRC:-$DATADEN_HOME/packages/curlrc-retry}" brew bundle --file "$file"
  fi
  installed=$(sed -n 's/^Installing \([^ ]*\).*/\1/p' "$LAST_OUTPUT" | tr '\n' ' ')
  upgraded=$(sed -n 's/^Upgrading \([^ ]*\).*/\1/p' "$LAST_OUTPUT" | tr '\n' ' ')
  [[ -z $installed ]] || ok "Installed: $installed"
  [[ -z $upgraded ]] || ok "Upgraded: $upgraded"
  if [[ -z $installed && -z $upgraded ]]; then ok "All $total tools up to date"; fi
}

step_ohmyzsh() {
  stage
  if [[ ! -d $HOME/.oh-my-zsh ]]; then
    local script
    script=$(fetch https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)
    run_quiet "Installing oh-my-zsh" env RUNZSH=no CHSH=no KEEP_ZSHRC=yes sh -c "$script" "" --unattended
  else
    run_quiet --soft "Updating oh-my-zsh" git -C "$HOME/.oh-my-zsh" pull --ff-only ||
      warn "Could not update oh-my-zsh (offline, or local changes in ~/.oh-my-zsh)"
  fi
  local dir="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/plugins" repo name
  for repo in zsh-users/zsh-autosuggestions zsh-users/zsh-syntax-highlighting zsh-users/zsh-history-substring-search; do
    name=${repo#*/}
    if [[ -d $dir/$name/.git ]]; then
      run_quiet --soft "Updating $name" git -C "$dir/$name" pull --ff-only || warn "Could not update $name"
    else
      run_quiet "Installing $name" git clone --depth 1 "https://github.com/$repo" "$dir/$name"
    fi
  done
  ok "oh-my-zsh and plugins up to date"
  local zsh_path current
  zsh_path=$(command -v zsh)
  current=$(getent passwd "$USER" | cut -d: -f7)
  if [[ $current != "$zsh_path" ]]; then
    sudo chsh -s "$zsh_path" "$USER"
    ok "Default shell changed to zsh (takes effect in a new terminal)"
  else
    ok "zsh is the default shell"
  fi
}

# Symlink $2 -> $1, backing up whatever was there before.
link() {
  local src=$1 dst=$2
  if [[ -L $dst && $(readlink -f "$dst") == "$(readlink -f "$src")" ]]; then return 0; fi
  if [[ -e $dst || -L $dst ]]; then
    local backup
    backup="$dst.pre-dataden.$(date +%Y%m%d%H%M%S)"
    mv "$dst" "$backup"
    warn "Moved your existing $(basename "$dst") to $backup (copy anything you need into ~/.zshrc.local)"
  fi
  mkdir -p "$(dirname "$dst")"
  ln -s "$src" "$dst"
}

step_dotfiles() {
  stage
  link "$DATADEN_HOME/dotfiles/zshrc" "$HOME/.zshrc"
  link "$DATADEN_HOME/bin/dataden" "$HOME/.local/bin/dataden"
  if [[ ! -f $HOME/.zshrc.local ]]; then
    cp "$DATADEN_HOME/dotfiles/zshrc.local.example" "$HOME/.zshrc.local"
  fi
  ok "~/.zshrc -> repo (your own settings go in ~/.zshrc.local)"

  # Shared git defaults are included from the repo; identity stays in ~/.gitconfig.
  local inc="$DATADEN_HOME/dotfiles/gitconfig"
  if ! grep -qxF "$inc" < <(git config --global --get-all include.path 2>/dev/null || true); then
    git config --global --add include.path "$inc"
  fi
  if [[ -n $GIT_NAME && -z $(git config --global user.name || true) ]]; then git config --global user.name "$GIT_NAME"; fi
  if [[ -n $GIT_EMAIL && -z $(git config --global user.email || true) ]]; then git config --global user.email "$GIT_EMAIL"; fi
  if [[ -n $(git config --global user.name || true) && -n $(git config --global user.email || true) ]]; then
    ok "git identity set"
  else
    warn "git name/email not set. Run: git config --global user.name \"..\"; git config --global user.email \"..\""
  fi

  if [[ $DO_PULSAR -eq 1 ]]; then
    pulsar_save "$PULSAR_NEW_URL" "$PULSAR_NEW_TOKEN"
    ok "Pulsar connection saved (only readable by you)"
  fi

  # Optional: when logged in to GitHub, git uses that login for your own repos.
  if gh auth status >/dev/null 2>&1; then
    gh auth setup-git >/dev/null 2>&1 && ok "git uses your GitHub login (gh)"
  fi

  setup_git_hooks
  setup_mcp
  setup_privacy
}

# Usage tracking off in every tool that has it, in the tool's own settings. Safe to repeat.
setup_privacy() {
  if have brew; then brew analytics off >/dev/null 2>&1 || true; fi
  if have gh; then gh config set telemetry disabled >/dev/null 2>&1 || true; fi
  if have az; then az config set core.collect_telemetry=false --only-show-errors >/dev/null 2>&1 || true; fi
  if have go; then go telemetry off >/dev/null 2>&1 || true; fi
  # CI=true keeps the AsyncAPI opt-out itself from reporting.
  if have asyncapi && ! asyncapi_tracking_off; then env CI=true asyncapi config analytics --disable >/dev/null 2>&1 || true; fi
  if have claude || [[ -d $HOME/.claude ]]; then
    local f="$HOME/.claude/settings.json" merged
    mkdir -p "$HOME/.claude"
    [[ -s $f ]] || echo '{}' >"$f"
    # Telemetry, error reports and /feedback uploads off; the user's own env entries win.
    if merged=$(jq '.env = ({"DISABLE_TELEMETRY": "1", "DISABLE_ERROR_REPORTING": "1", "DISABLE_FEEDBACK_COMMAND": "1"} + (.env // {}))' "$f" 2>/dev/null); then
      printf '%s\n' "$merged" >"$f"
    else
      warn "Left $(tilde "$f") alone (not plain JSON)"
    fi
  fi
  local still
  still=$(tracking_on | paste -sd, - | sed 's/,/, /g')
  if [[ -z $still ]]; then
    ok "Usage tracking off (Homebrew, GitHub CLI, Copilot CLI, Azure CLI, Go, AsyncAPI, Claude Code)"
  else
    warn "Usage tracking still on for: $still"
  fi
}

# Every hook name git uses on a workstation. reference-transaction and fsmonitor-watchman are left
# out: they run on almost every git command, and repositories rarely bring their own.
GIT_HOOKS=(applypatch-msg pre-applypatch post-applypatch pre-commit pre-merge-commit prepare-commit-msg
  commit-msg post-commit pre-rebase post-checkout post-merge pre-push post-rewrite pre-auto-gc
  post-index-change push-to-checkout sendemail-validate)

# A global hooks folder whose pre-commit runs gitleaks; each hook then runs the repo's own hook.
setup_git_hooks() {
  local dir="$STATE_DIR/git-hooks" current name
  current=$(git config --global --get core.hooksPath || true)
  if [[ -n $current && $current != "$dir" ]]; then
    warn "You have your own global git hooks ($current), so dataden leaves them alone."
    info "To check for secrets before a commit there, add: gitleaks git --pre-commit --staged"
    return 0
  fi
  mkdir -p "$dir"
  for name in "${GIT_HOOKS[@]}"; do ln -sfn "$DATADEN_HOME/dotfiles/git-hook" "$dir/$name"; done
  [[ $current == "$dir" ]] || git config --global core.hooksPath "$dir"
  ok "Commits are checked for passwords and tokens (gitleaks)"
}

# MCP servers for AI agents in WSL (Copilot in VS Code, Copilot CLI and Claude Code), from
# vscode/mcp-config.json. Each server is added once: remove one and later updates leave it out.
setup_mcp() {
  local defaults config="${COPILOT_HOME:-$HOME/.copilot}/mcp-config.json"
  defaults=$(mcp_defaults)
  local seen="$STATE_DIR/mcp-servers-added" name new=() server=() configured
  touch "$seen"
  while IFS= read -r name; do
    grep -qxF "$name" "$seen" || new+=("$name")
  done < <(jq -r '.mcpServers | keys[]' "$defaults")

  if ((${#new[@]})); then
    local names merged
    names=$(printf '%s\n' "${new[@]}" | jq -R . | jq -s .)
    mkdir -p "$(dirname "$config")"
    if [[ ! -s $config ]]; then
      jq --argjson names "$names" '{mcpServers: (.mcpServers | with_entries(select(.key | IN($names[]))))}' "$defaults" >"$config"
    elif jq -e . "$config" >/dev/null 2>&1; then
      # Your own entries win; only servers that are new to you get added.
      merged=$(jq -s --argjson names "$names" \
        '.[1] + {mcpServers: ((.[0].mcpServers | with_entries(select(.key | IN($names[])))) + (.[1].mcpServers // {}))}' \
        "$defaults" "$config")
      printf '%s\n' "$merged" >"$config"
    else
      warn "Left $(tilde "$config") alone (not plain JSON). Servers to add are in vscode/mcp-config.json"
      return 0
    fi
    if have claude; then
      for name in "${new[@]}"; do
        claude mcp get "$name" >/dev/null 2>&1 ||
          run_quiet --soft "Adding $name to Claude Code" claude mcp add-json --scope user "$name" \
            "$(jq -c --arg n "$name" '.mcpServers[$n] | del(.tools)' "$defaults")" ||
          warn "Could not add $name to Claude Code"
      done
    fi
    printf '%s\n' "${new[@]}" >>"$seen"
    # Also what was added, so uninstall can still recognise it after the company settings change.
    local added="$STATE_DIR/mcp-servers-added.json"
    [[ -s $added ]] || echo '{"mcpServers": {}}' >"$added"
    jq -s --argjson names "$names" '{mcpServers: (.[0].mcpServers + (.[1].mcpServers | with_entries(select(.key | IN($names[])))))}' \
      "$added" "$defaults" >"$added.new" && mv "$added.new" "$added"
    ok "MCP servers added: ${new[*]} (Copilot and Claude Code; Atlassian asks you to sign in on first use)"
  fi
  [[ -s $config ]] && jq -e . "$config" >/dev/null 2>&1 || return 0

  # Atlassian retires its v1 address on 2027-03-01.
  mcp_move atlassian https://mcp.atlassian.com/v1/mcp "$config" "$defaults"

  # uvx downloads a server's packages on first start, which can outlast an AI client's start-up
  # timeout. Fetch them now (quick when cached), only for dataden's servers you still have.
  while IFS=$'\t' read -r -a server; do
    run_quiet --soft "Preparing the ${server[0]} MCP server" "${server[@]:1}" --help ||
      warn "Could not prepare the ${server[0]} MCP server; it downloads on first use instead"
  done < <(jq -r -s '(.[0].mcpServers | keys) as $ours | .[1].mcpServers // {} | to_entries[]
                     | select((.key | IN($ours[])) and (.value.command // "" | endswith("/uvx")))
                     | [.key, .value.command] + .value.args | @tsv' "$defaults" "$config")

  # The same MarkItDown that `dataden convert` uses (quick when it's already cached).
  run_quiet --soft "Preparing dataden convert (MarkItDown)" uvx --python 3.12 --from 'markitdown[all]' markitdown --help ||
    warn "Could not prepare dataden convert; it downloads on first use instead"

  if ((${#new[@]} == 0)); then
    configured=$(jq -r '.mcpServers // {} | keys | join(", ")' "$config")
    ok "MCP servers: ${configured:-none}"
  fi
}

# mcp_move NAME OLD_URL CONFIG DEFAULTS: a server still at OLD_URL, where dataden once put it, moves to
# today's address (Copilot and Claude Code). An entry you pointed elsewhere or removed is left alone.
mcp_move() {
  local name=$1 old=$2 config=$3 defaults=$4 url merged moved=()
  local at_old='.mcpServers[$n].url == $o' claude_json="$HOME/.claude.json"
  url=$(jq -r --arg n "$name" '.mcpServers[$n].url // empty' "$defaults")
  [[ -n $url && $url != "$old" ]] || return 0
  if jq -e --arg n "$name" --arg o "$old" "$at_old" "$config" >/dev/null 2>&1; then
    merged=$(jq --arg n "$name" --arg u "$url" '.mcpServers[$n].url = $u' "$config")
    printf '%s\n' "$merged" >"$config"
    moved+=(Copilot)
  fi
  if have claude && jq -e --arg n "$name" --arg o "$old" "$at_old" "$claude_json" >/dev/null 2>&1; then
    if claude mcp remove "$name" -s user >/dev/null 2>&1 &&
      claude mcp add-json --scope user "$name" "$(jq -c --arg n "$name" '.mcpServers[$n] | del(.tools)' "$defaults")" >/dev/null 2>&1; then
      moved+=("Claude Code")
    else
      warn "Could not move $name to $url in Claude Code. By hand: claude mcp remove $name -s user, then: dataden update"
    fi
  fi
  if ((${#moved[@]})); then ok "MCP server $name moved to $url ($(printf '%s\n' "${moved[@]}" | paste -sd, - | sed 's/,/ and /'); sign in again on first use)"; fi
}

step_vscode() {
  [[ $SKIP_VSCODE -eq 0 ]] || return 0
  stage
  local win_code
  win_code="$(windows_home)/AppData/Local/Programs/Microsoft VS Code/bin"
  if ! have code && [[ -x $win_code/code ]]; then PATH="$PATH:$win_code"; fi
  if ! have code; then
    warn "'code' not found. Install VS Code on Windows (see README), open a new Ubuntu terminal, then run: dataden update"
    return 0
  fi
  local installed want ext added=() failed=()
  installed=$(code --list-extensions 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)   # VS Code not answering: try them all
  want=$(wanted_extensions)
  for ext in $want; do
    if ! grep -qxF "$ext" <<<"$installed"; then
      if run_quiet --soft "Installing extension $ext" code --install-extension "$ext" --force; then
        added+=("$ext")
      else
        failed+=("$ext")
      fi
    fi
  done
  if ((${#added[@]})); then ok "Installed ${#added[@]} extension(s): ${added[*]}"; else ok "All VS Code extensions present"; fi
  if ((${#failed[@]})); then warn "Could not install: ${failed[*]} (retry with: dataden update)"; fi

  # Machine settings apply only to this WSL distro; the user's own keys win.
  local machine="$HOME/.vscode-server/data/Machine/settings.json" defaults="$DATADEN_HOME/vscode/machine-settings.json"
  mkdir -p "$(dirname "$machine")"
  if [[ ! -s $machine ]]; then
    cp "$defaults" "$machine"
    ok "VS Code settings for WSL written"
  elif have jq && jq -e . "$machine" >/dev/null 2>&1; then
    local merged
    merged=$(jq -s '.[0] * .[1]' "$defaults" "$machine")
    if [[ $merged != "$(jq . "$machine")" ]]; then
      printf '%s\n' "$merged" >"$machine"
      ok "VS Code WSL settings: added new defaults, kept your own values"
    else
      ok "VS Code WSL settings up to date"
    fi
  else
    # Comments or trailing commas, which jq can't read: add only the missing settings, as text.
    local added
    if added=$(/usr/bin/python3 -I "$DATADEN_HOME/lib/jsonc-add-missing.py" "$defaults" "$machine" 2>/dev/null); then
      if [[ -n $added ]]; then
        ok "VS Code WSL settings: added $(grep -c . <<<"$added") new default(s), kept your values and comments"
      else
        ok "VS Code WSL settings up to date"
      fi
    else
      warn "Left $(tilde "$machine") alone (couldn't read it). Defaults are in vscode/machine-settings.json"
    fi
  fi
}

step_windows() {
  stage
  if "$DATADEN_HOME/bin/dataden" windows; then
    ok "Windows side ready"
  else
    warn "Windows setup didn't finish. Run it later with: dataden windows"
  fi
}

finish() {
  local elapsed=$((SECONDS - START_SECONDS))
  touch "$STATE_DIR/installed"
  CURRENT_STAGE="final check"
  step "Health check"
  "$DATADEN_HOME/bin/dataden" doctor --quiet || true
  if [[ $FIRST_RUN -eq 1 ]]; then
    local i rule
    rule=$(printf '%*s' 52 '')
    rule=${rule// /─}
    printf '\n  %s%s%s\n' "$C_DIM" "$rule" "$C_OFF"
    for i in "${!STAGES[@]}"; do
      printf '  %s✓%s %-40s %s%9s%s\n' "$C_GREEN" "$C_OFF" "${STAGE_TITLE[${STAGES[i]}]}" "$C_DIM" "$(fmt_duration "${STAGE_SECONDS[i]:-0}")" "$C_OFF"
    done
    printf '  %s%s%s\n\n  ' "$C_DIM" "$rule" "$C_OFF"
    if [[ -n $C_OFF ]]; then _logo_spark 8; printf '  '; fi
    cat <<NEXT
${C_BOLD}${C_GREEN}dataden is ready${C_OFF} ${C_DIM}(took $(fmt_duration "$elapsed"))${C_OFF}

  Open a new Ubuntu terminal, then try:

    ${C_ACCENT}dataden spec check${C_OFF}          validate the AsyncAPI/OpenAPI files in a folder
    ${C_ACCENT}dataden pulsar topics T/NS${C_OFF}  list Pulsar topics$([[ $DO_PULSAR -eq 0 ]] && printf ' (first: dataden login pulsar)')
    ${C_ACCENT}csv data.csv${C_OFF}                scroll through a CSV file
    ${C_ACCENT}uv venv${C_OFF}                     an isolated Python environment for a project
    ${C_ACCENT}dataden help${C_OFF}                everything else

  Updates: the terminal tells you when there's something new; then run ${C_ACCENT}dataden update${C_OFF}
NEXT
  else
    ok "Up to date (took $(fmt_duration "$elapsed")). Details: $(tilde "$LOG_FILE")"
  fi
}

check_system
interview
if [[ -e $NEW_ORG ]]; then NEW_ORG=$(realpath "$NEW_ORG"); fi   # a file: remember where it is
if [[ -n $NEW_ORG && $DRY_RUN -eq 0 ]]; then mkdir -p "$STATE_DIR" && printf '%s\n' "$NEW_ORG" >"$ORG_SOURCE_FILE"; fi

STAGES=(step_apt)
if [[ -n $NEW_ORG || -s $ORG_SOURCE_FILE ]]; then STAGES+=(step_org); fi   # before Homebrew: company certificates first
STAGES+=(step_azure step_brew step_dotfiles step_ohmyzsh)   # dotfiles before oh-my-zsh, so its installer keeps our ~/.zshrc
if [[ $DO_WINDOWS -eq 1 ]]; then STAGES+=(step_windows); fi
if [[ $SKIP_VSCODE -eq 0 ]]; then STAGES+=(step_vscode); fi
STAGE_TOTAL=${#STAGES[@]}

if [[ $DRY_RUN -eq 1 ]]; then
  step "Plan (dry run: nothing was changed)"
  for i in "${!STAGES[@]}"; do info "[$((i + 1))/$STAGE_TOTAL] ${STAGE_TITLE[${STAGES[i]}]}"; done
  exit 0
fi

mkdir -p "$STATE_DIR"
get_sudo
STAGE_SECONDS=()
for fn in "${STAGES[@]}"; do
  stage_start=$SECONDS
  "$fn"
  STAGE_SECONDS+=($((SECONDS - stage_start)))
done
org_mark_installed
finish
