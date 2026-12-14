# shellcheck shell=bash
# dataden login | jira | convert | share: sign-ins, Jira, documents and getting files to Windows.
# Each one wraps the official tool (gh, az, acli, MarkItDown); dataden only adds the guidance.

# --- login ------------------------------------------------------------------------

LOGIN_SERVICES=(github azure atlassian pulsar)

login_title() {
  case $1 in
    github)    echo "GitHub (also Copilot CLI)" ;;
    azure)     echo "Azure" ;;
    atlassian) echo "Jira and Confluence" ;;
    pulsar)    echo "Pulsar" ;;
  esac
}

# login_status SERVICE -> prints who you are, returns 1 when not signed in
login_status() {
  case $1 in
    github)
      have gh || return 1
      gh auth status --active 2>&1 | sed -n 's/.*Logged in to \([^ ]*\) account \([^ ]*\).*/\2 on \1/p' | head -n 1 | grep . ;;
    azure)
      have az || return 1
      az account show --query user.name -o tsv 2>/dev/null | grep . ;;
    atlassian)
      have acli || return 1
      acli jira auth status 2>/dev/null | sed -n 's/^[^A-Za-z]*\(Site\|Email\): *//p' | paste -sd ' ' - | grep . ||
        acli jira auth status >/dev/null 2>&1 ;;
    pulsar)
      [[ -f $PULSAR_CONF || -n ${PULSAR_ADMIN_URL:-} ]] || return 1
      if [[ -n ${PULSAR_ADMIN_URL:-} ]]; then echo "$PULSAR_ADMIN_URL"; else sed -n "s/^PULSAR_ADMIN_URL=//p" "$PULSAR_CONF" | tr -d "'\""; fi ;;
  esac
}

# Sign in to Jira and Confluence with an Atlassian API token: works when the browser sign-in can't.
atlassian_token_login() {
  local url=https://id.atlassian.com/manage-profile/security/api-tokens site email token
  info "1. Create an API token (opening $url)"
  { have wslview && wslview "$url"; } >/dev/null 2>&1 || { have xdg-open && xdg-open "$url"; } >/dev/null 2>&1 || true
  info "   Click \"Create API token\", give it a name, and copy it."
  read -rp "    2. Your Atlassian site${ORG_ATLASSIAN_SITE:+ [$ORG_ATLASSIAN_SITE]} (e.g. yourcompany.atlassian.net): " site
  site=${site:-$ORG_ATLASSIAN_SITE}
  site=${site#*://}
  site=${site%%/*}
  if [[ $site != *.atlassian.net ]]; then
    fail "acli works with Atlassian Cloud (*.atlassian.net) only. A self-hosted Jira ($site) isn't supported."
    return 1
  fi
  read -rp "    3. Your work email: " email
  read -rsp "    4. Paste the API token (hidden): " token
  echo
  printf '%s' "$token" | acli jira auth login --site "$site" --email "$email" --token ||
    { fail "Jira didn't accept that. Check the site, email and token, then: dataden login jira --token"; return 1; }
  printf '%s' "$token" | acli confluence auth login --site "$site" --email "$email" --token >/dev/null 2>&1 ||
    warn "Confluence: not signed in (Jira works)"
  ok "Signed in to $site"
}

login_run() {
  case $1 in
    github)
      have gh || die "The GitHub CLI is missing. Run: dataden update"
      if [[ -n $ORG_GITHUB_HOST ]]; then
        gh auth login --hostname "$ORG_GITHUB_HOST" --git-protocol https --web
      else
        gh auth login --git-protocol https   # asks github.com or GitHub Enterprise, then opens the browser
      fi
      gh auth setup-git >/dev/null 2>&1 || true ;;
    azure)
      have az || die "The Azure CLI is missing. Run: dataden update"
      az login || az login --use-device-code ;;
    atlassian)
      have acli || die "The Atlassian CLI (acli) is missing. Run: dataden update"
      [[ ${2:-} == --token ]] || have xdg-open || warn "xdg-open is missing, so no browser can open. Run: dataden update"
      if [[ ${2:-} != --token ]] && acli jira auth login --web; then
        acli confluence auth login --web || warn "Confluence: not signed in (Jira works). Later: dataden login jira --token"
      else
        [[ ${2:-} == --token ]] || warn "Browser sign-in didn't work. Let's use an API token instead."
        atlassian_token_login
      fi ;;
    pulsar) cmd_pulsar_setup ;;
  esac
}

cmd_login() {
  local svc who missing=() answer
  if [[ -n ${1:-} ]]; then
    case $1 in
      github|gh|copilot) login_run github ;;
      azure|az) login_run azure ;;
      atlassian|jira|confluence) login_run atlassian "${2:-}" ;;
      pulsar) login_run pulsar ;;
      desk|servicedesk) desk_login ;;
      *) die "Usage: dataden login [github | azure | jira [--token] | pulsar | desk]" ;;
    esac
    return
  fi
  step "Sign-ins"
  for svc in "${LOGIN_SERVICES[@]}"; do
    if who=$(login_status "$svc"); then
      ok "$(printf '%-26s' "$(login_title "$svc")") ${C_DIM}${who}${C_OFF}"
    else
      warn "$(printf '%-26s' "$(login_title "$svc")") not signed in   ${C_DIM}dataden login ${svc/atlassian/jira}${C_OFF}"
      missing+=("$svc")
    fi
  done
  info "${C_DIM}Claude Code: run claude, then /login. AI chats ask for Atlassian sign-in on first use.${C_OFF}"
  echo
  [[ -t 0 && ${#missing[@]} -gt 0 ]] || return 0
  for svc in "${missing[@]}"; do
    read -rp "    Sign in to $(login_title "$svc") now? [y/N] " answer
    if [[ $answer == [yY]* ]]; then login_run "$svc" || warn "$(login_title "$svc"): not signed in. Try again: dataden login $svc"; fi
  done
}

# --- jira -----------------------------------------------------------------------------

jira_usage() {
  cat <<EOF
dataden jira: your Jira work items, via Atlassian's CLI (acli)

  dataden jira               your open work items, recently updated first
  dataden jira KEY-123       details of one work item (--web opens it in the browser)
  dataden jira TEXT          search all work items for TEXT
  dataden jira workitem ...  acli's own commands (workitem, project, board, sprint, filter, ...)

First sign in once: dataden login jira
EOF
}

cmd_jira() {
  case ${1:-} in help|-h|--help) jira_usage; return ;; esac
  have acli || die "The Atlassian CLI (acli) isn't installed yet. Run: dataden update"
  acli jira auth status >/dev/null 2>&1 || die "Not signed in to Jira yet. Run: dataden login jira"
  if [[ $# -eq 0 ]]; then
    acli jira workitem search --jql 'assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC' --limit 25
  elif [[ $1 =~ ^[A-Za-z][A-Za-z0-9_]*-[0-9]+$ ]]; then
    local key=${1^^}
    shift
    acli jira workitem view "$key" "$@"
  elif [[ $1 =~ ^(auth|board|dashboard|field|filter|project|sprint|workitem)$ ]]; then
    acli jira "$@"
  else
    local text=$*
    acli jira workitem search --jql "text ~ \"${text//\"/\\\"}\" ORDER BY updated DESC" --limit 25
  fi
}

# --- convert ------------------------------------------------------------------------

cmd_convert() {
  [[ $# -gt 0 && $1 != -h && $1 != --help ]] ||
    { echo "Usage: dataden convert FILE...   Word, Excel, PowerPoint, PDF, HTML, CSV or JSON to Markdown (MarkItDown)"; return 0; }
  have uvx || die "uv isn't installed yet. Run: dataden update"
  local f out failed=0
  for f in "$@"; do
    if [[ ! -f $f ]]; then fail "$f: file not found"; failed=$((failed + 1)); continue; fi
    out="${f%.*}.md"
    [[ $out != "$f" ]] || out="$f.converted.md"
    [[ ! -e $out ]] || out="${out%.md} (converted).md"
    if run_quiet --soft "Converting $f" uvx --python 3.12 --from 'markitdown[all]' markitdown "$f" -o "$out" && [[ -s $out ]]; then
      ok "$f -> $out"
    else
      fail "$f: couldn't convert"
      grep -v '^[[:space:]]*$' "$LAST_OUTPUT" | tail -n 3 | sed 's/^/      /'
      rm -f "$out"
      failed=$((failed + 1))
    fi
  done
  ((failed == 0))
}

# --- share ------------------------------------------------------------------------------

cmd_share() {
  [[ $# -gt 0 ]] || die "Usage: dataden share FILE...   (copies to your Windows Downloads folder)"
  local dir f last=""
  dir=$(windows_folder Downloads)
  dir=${dir:-$HOME/Downloads}
  mkdir -p "$dir"
  for f in "$@"; do
    [[ -e $f ]] || die "$f: not found"
    cp -R -- "$f" "$dir/"
    last="$dir/$(basename -- "$f")"
    ok "$(basename -- "$f") -> $(display_path "$dir")"
  done
  if is_wsl && have explorer.exe; then
    explorer.exe "/select,$(wslpath -w "$last")" >/dev/null 2>&1 || true   # Explorer returns 1 even when it works
  fi
}
