# shellcheck shell=bash
# dataden org: see, start, choose and change company settings (see docs/org-example).
# The settings come from a folder or git repo (the "source"); every `dataden update` copies the
# source to $ORG_DIR and applies it. Edit the source, never the copy.

ORG_KEYS=(NAME ATLASSIAN_SITE GITHUB_HOST PULSAR_ADMIN_URL WSL_MEMORY WSL_NETWORKING NET_CHECKS)

org_usage() {
  cat <<EOF
dataden org: company settings (Jira site, Pulsar URL, extra tools and extensions, certificates)

  dataden org                  what your team set up, and where to change it
  dataden org new [FOLDER]     start settings for your team (default: ~/dataden-org)
  dataden org use SOURCE       use your team's settings: a folder, a git URL, or one folder in a
                               git repo with settings for several companies (URL#folder)
  dataden org remove           stop using company settings (what they installed stays)

To change them: edit the files in the folder, then run dataden update.
EOF
}

cmd_org() {
  local sub=${1:-show}
  shift || true
  case $sub in
    show)   org_show ;;
    new)    org_new "$@" ;;
    use)    [[ -n ${1:-} ]] || die "Usage: dataden org use FOLDER-or-GIT-URL"
            cmd_update --org "$1" ;;
    remove) org_remove ;;
    help|-h|--help) org_usage ;;
    *) org_usage; die "Unknown org command: $sub" ;;
  esac
}

org_source() { if [[ -s $ORG_SOURCE_FILE ]]; then head -n 1 "$ORG_SOURCE_FILE"; fi; }

# org_list FILE: the entries of a list file (no comments or blank lines), comma separated.
org_list() { [[ -f $1 ]] && read_list "$1" | paste -sd, - | sed 's/,/, /g'; }

org_show() {
  local src key val f n
  src=$(org_source)
  if [[ -z $src ]]; then
    step "Company settings: none"
    info "Your team has some? Use them:   dataden org use <git URL or folder>"
    info "Start your own for the team:    dataden org new"
    echo
    return 0
  fi
  local label=${src%%#*}
  label=${label##*/}
  label=${label%.git}
  if [[ $src == *'#'* ]]; then label=${src#*#}; fi
  step "Company settings: ${ORG_NAME:-$label}"
  if [[ -d $src ]]; then
    info "Change:  edit the files in ${C_ACCENT}$(tilde "$src")${C_OFF}, then run ${C_ACCENT}dataden update${C_OFF}"
  else
    info "From:    ${src%%#*}$([[ $src == *'#'* ]] && printf ', folder %s' "${src#*#}")"
    info "Change:  in that repo (edit, commit, push); everyone gets it with ${C_ACCENT}dataden update${C_OFF}"
  fi
  if [[ ! -d $ORG_DIR ]]; then
    warn "Not downloaded yet. Private repo? Sign in first (dataden login github), then: dataden update"
    echo
    return 0
  fi
  if [[ -d $src ]] && ! diff -rq --exclude=.git "$src" "$ORG_DIR" >/dev/null 2>&1; then
    warn "The folder changed since the last update. Apply it: dataden update"
  fi

  printf '\n  %sorg.conf%s\n' "$C_BOLD" "$C_OFF"
  for key in "${ORG_KEYS[@]}"; do
    val=ORG_$key
    val=${!val}
    # NET_CHECKS: just the names ("Name|url;Name|url" -> "Name, Name").
    [[ $key != NET_CHECKS || -z $val ]] || val=$(tr ';' '\n' <<<"$val" | cut -d'|' -f1 | paste -sd, - | sed 's/,/, /g')
    if [[ -n $val ]]; then
      printf '    %-18s %s\n' "$key" "$val"
    else
      printf '    %s%-18s not set%s\n' "$C_DIM" "$key" "$C_OFF"
    fi
  done

  printf '\n  %sExtras%s\n' "$C_BOLD" "$C_OFF"
  org_extra "VS Code extensions" "$(org_list "$ORG_DIR/vscode-extensions.txt")"
  org_extra "Command-line tools" "$(grep -oE '^(brew|cask) "[^"]+"' "$ORG_DIR/Brewfile" 2>/dev/null | cut -d'"' -f2 | paste -sd, - | sed 's/,/, /g')"
  org_extra "Ubuntu packages" "$(org_list "$ORG_DIR/apt.txt")"
  org_extra "MCP servers" "$(jq -r '.mcpServers // {} | keys | join(", ")' "$ORG_DIR/mcp-config.json" 2>/dev/null)"
  n=0
  for f in "$ORG_DIR"/certs/*.crt "$ORG_DIR"/certs/*.pem; do [[ -f $f ]] && n=$((n + 1)); done
  org_extra "Certificates" "$( ((n)) && echo "$n file(s)")"
  n=$(grep -cE '^\[\[rules\]\]' "$ORG_DIR/gitleaks.toml" 2>/dev/null || true)
  org_extra "Secret patterns" "$( ((${n:-0})) && echo "$n rule(s)")"
  echo
}

org_extra() {   # org_extra "what" "value or empty"
  if [[ -n $2 ]]; then
    printf '    %s✓%s %-20s %s\n' "$C_GREEN" "$C_OFF" "$1" "$2"
  else
    printf '    %s- %-20s none%s\n' "$C_DIM" "$1" "$C_OFF"
  fi
}

# org_new [FOLDER [NAME]]: a folder with every file, all values commented out, ready to fill in.
# With no company settings in use yet, it's used right away; the next `dataden update` applies it.
org_new() {
  local dir=${1:-$HOME/dataden-org} name=${2:-} src
  src=$(org_source)
  [[ ! -e $dir ]] || die "$(tilde "$dir") already exists. Pick another folder: dataden org new FOLDER"
  dir=$(mkdir -p "$dir" && cd "$dir" && pwd)
  if [[ -z $name && -t 0 ]]; then read -rp "    Company or team name: " name; fi
  mkdir -p "$dir/certs"
  {
    echo "# Company settings for dataden. KEY=value lines; read as plain text, never run."
    echo "# Remove the # in front of a line and fill it in. Then: dataden update"
    printf 'NAME="%s"\n' "${name:-My team}"
    sed -n '/^NAME=/!p' "$DATADEN_HOME/docs/org-example/org.conf" | sed '1d' |
      sed -E 's/^([A-Z_]+=)/# \1/'
  } >"$dir/org.conf"
  printf '# Extra VS Code extensions, one per line (the id from the Marketplace page).\n# hediet.vscode-drawio\n' >"$dir/vscode-extensions.txt"
  printf '# Extra command-line tools from Homebrew, one per line.\n# brew "kcat"\n' >"$dir/Brewfile"
  printf '# Extra Ubuntu packages, one per line.\n' >"$dir/apt.txt"
  printf '{\n  "mcpServers": {}\n}\n' >"$dir/mcp-config.json"
  cp "$DATADEN_HOME/docs/org-example/certs/README.txt" "$dir/certs/"
  cat >"$dir/README.md" <<EOF
# ${name:-My team} settings for dataden

Change a file here, then run \`dataden update\`. See what is in use: \`dataden org\`.
Examples of every file: docs/org-example in the dataden repo.

| File | What it does |
|---|---|
| \`org.conf\` | Name, Atlassian site, GitHub Enterprise host, Pulsar URL, WSL defaults, extra network checks. |
| \`vscode-extensions.txt\` | Extra VS Code extensions. |
| \`Brewfile\` | Extra command-line tools. |
| \`apt.txt\` | Extra Ubuntu packages. |
| \`mcp-config.json\` | Extra MCP servers for Copilot and Claude Code. |
| \`certs/\` | Company root certificates (.crt or .pem). |

To share with colleagues, put this folder in a private git repo; they run
\`dataden org use <git URL>\`. Its Brewfile is run by Homebrew, so only your team should be able to change it.
EOF
  if [[ -n $src ]]; then   # already using some (another client?): don't switch
    ok "Company settings started in $(tilde "$dir")"
    info "Fill in what applies. To switch to them: ${C_ACCENT}dataden org use $(tilde "$dir")${C_OFF}"
    return 0
  fi
  mkdir -p "$STATE_DIR"
  printf '%s\n' "$dir" >"$ORG_SOURCE_FILE"
  rm -rf "$ORG_DIR" && cp -a "$dir" "$ORG_DIR"
  ok "Company settings started in $(tilde "$dir"), and in use"
  info "Fill in what applies (every file explains itself), then run: ${C_ACCENT}dataden update${C_OFF}"
}

org_remove() {
  [[ -s $ORG_SOURCE_FILE ]] || { ok "No company settings in use"; return 0; }
  rm -rf "$ORG_SOURCE_FILE" "$ORG_DIR" "$STATE_DIR/org-repo"
  ok "Company settings no longer used. What they installed (tools, extensions, certificates) stays."
}
