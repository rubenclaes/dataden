# shellcheck shell=bash
# dataden org: see, start, choose and change company settings: one .yml file per company
# (see docs/org-example.yml), on disk or in a git repo. A file on this laptop is read again as soon as
# it changes; a repo with every `dataden update`, which also installs what the settings add.

# Shown as in the file: org.conf name -> settings file key.
ORG_KEYS=(NAME:name ATLASSIAN_SITE:atlassian_site SERVICE_DESK:service_desk GITHUB_HOST:github_host PULSAR_ADMIN_URL:pulsar_url
  WSL_MEMORY:wsl_memory WSL_NETWORKING:wsl_networking NET_CHECKS:network_checks)

org_usage() {
  cat <<EOF
dataden org: company settings (Jira site, Pulsar URL, extra tools and extensions, certificates),
one .yml file per company

  dataden org                what your team set up, and where to change it
  dataden org new [NAME]     start a settings file (in ~/dataden-settings)
  dataden org use SOURCE     use settings: a .yml file, a git URL, or URL#name for name.yml
                             in a repo with one file per company
  dataden org remove         stop using company settings (what they installed stays)

To change them: edit the file. New tools, extensions and certificates install with dataden update.
EOF
}

cmd_org() {
  local sub=${1:-show}
  shift || true
  case $sub in
    show)   org_show ;;
    new)    org_new "$@" ;;
    use)    org_use "$@" ;;
    remove) org_remove ;;
    help|-h|--help) org_usage ;;
    *) org_usage; die "Unknown org command: $sub" ;;
  esac
}

org_source() { if [[ -s $ORG_SOURCE_FILE ]]; then head -n 1 "$ORG_SOURCE_FILE"; fi; }

org_use() {
  local src=${1:-}
  [[ -n $src ]] || die "Usage: dataden org use FILE.yml, GIT-URL or GIT-URL#name"
  if [[ -f $src ]]; then   # a file on disk: check it first, so a mistake shows right away
    org_convert "$src" "$(mktemp -d)/check" || die "Fix the file, then try again"
  elif [[ -d $src && ! -d $src/.git ]]; then
    die "$(tilde "$src") is a folder. Settings are one .yml file: see docs/org-example.yml"
  fi
  cmd_update --org "$src"
}

# org_list FILE: the entries of a list file, comma separated.
org_list() { [[ -f $1 ]] && read_list "$1" | paste -sd, - | sed 's/,/, /g'; }

org_show() {
  local src key val label
  src=$(org_source)
  if [[ -z $src ]]; then
    step "Company settings: none"
    info "Your team has some? Use them:   dataden org use <git URL or .yml file>"
    info "Start your own for the team:    dataden org new"
    echo
    return 0
  fi
  label=${src%%#*}
  label=${label##*/}
  label=${label%.git}
  label=${label%.y*ml}
  if [[ $src == *'#'* ]]; then label=${src#*#}; fi
  step "Company settings: ${ORG_NAME:-$label}"
  if [[ -f $src ]]; then
    info "Change:  edit ${C_ACCENT}$(tilde "$src")${C_OFF} (new tools and extensions install with ${C_ACCENT}dataden update${C_OFF})"
  else
    info "From:    ${src%%#*}$([[ $src == *'#'* ]] && printf ', file %s.yml' "${src#*#}")"
    info "Change:  in that repo (edit, commit, push); everyone gets it with ${C_ACCENT}dataden update${C_OFF}"
  fi
  if [[ ! -d $ORG_DIR ]]; then
    warn "Not read yet. Private repo? Sign in first (dataden login github), then: dataden update"
    echo
    return 0
  fi
  if org_install_pending; then
    warn "It adds tools, extensions or certificates that aren't installed yet: run dataden update"
  fi

  echo
  for key in "${ORG_KEYS[@]}"; do
    val=ORG_${key%%:*}
    val=${!val}
    # NET_CHECKS: just the names ("Name|url;Name|url" -> "Name, Name").
    [[ $key != NET_CHECKS:* || -z $val ]] || val=$(tr ';' '\n' <<<"$val" | cut -d'|' -f1 | paste -sd, - | sed 's/,/, /g')
    if [[ -n $val ]]; then
      printf '    %-22s %s\n' "${key#*:}" "$val"
    else
      printf '    %s%-22s not set%s\n' "$C_DIM" "${key#*:}" "$C_OFF"
    fi
  done
  echo
  org_extra "VS Code extensions" "$(org_list "$ORG_DIR/vscode-extensions.txt")"
  org_extra "Command-line tools" "$(grep -oE '^brew "[^"]+"' "$ORG_DIR/Brewfile" 2>/dev/null | cut -d'"' -f2 | paste -sd, - | sed 's/,/, /g')"
  org_extra "Ubuntu packages" "$(org_list "$ORG_DIR/apt.txt")"
  org_extra "MCP servers" "$(jq -r '.mcpServers // {} | keys | join(", ")' "$ORG_DIR/mcp-config.json" 2>/dev/null)"
  org_extra "Certificates" "$(grep -c 'BEGIN CERTIFICATE' "$ORG_DIR/certs/company.crt" 2>/dev/null)"
  org_extra "Secret patterns" "$(grep -oP '^id = "\K[^"]+' "$ORG_DIR/gitleaks.toml" 2>/dev/null | paste -sd, - | sed 's/,/, /g')"
  echo
}

org_extra() {   # org_extra "what" "value or empty"
  if [[ -n $2 ]]; then
    printf '    %s✓%s %-20s %s\n' "$C_GREEN" "$C_OFF" "$1" "$2"
  else
    printf '    %s- %-20s none%s\n' "$C_DIM" "$1" "$C_OFF"
  fi
}

# org_new [NAME or FILE.yml]: a settings file with every setting commented out, ready to fill in.
# With no company settings in use yet, it's used right away.
org_new() {
  local arg=${1:-} name file src
  if [[ -z $arg && -t 0 ]]; then read -rp "    Company or team name: " arg; fi
  arg=${arg:-My team}
  if [[ $arg == *.yml || $arg == *.yaml ]]; then
    file=$arg
    name=$(basename "${arg%.*}")
  else
    name=$arg
    file=$HOME/dataden-settings/$(tr '[:upper:] ' '[:lower:]-' <<<"$name" | tr -cd 'a-z0-9._-').yml
  fi
  [[ ! -e $file ]] || die "$(tilde "$file") already exists. Edit it, or pick another name"
  mkdir -p "$(dirname "$file")"
  name=${name//[\"\\]/}
  # The example, with every setting but the name commented out.
  awk -v name="$name" '
    NR == 1     { print "# " name " settings for dataden. Remove the # in front of what applies and fill it in."; next }
    /^name:/    { print "name: \"" name "\""; next }
    /^[^#[:space:]]/ || /^  / { print "# " $0; next }
                { print }' "$DATADEN_HOME/docs/org-example.yml" >"$file"
  file=$(realpath "$file")
  src=$(org_source)
  if [[ -n $src ]]; then   # already using some (another client?): don't switch
    ok "Company settings started in $(tilde "$file")"
    info "Fill in what applies. To switch to them: ${C_ACCENT}dataden org use $(tilde "$file")${C_OFF}"
    return 0
  fi
  mkdir -p "$STATE_DIR"
  printf '%s\n' "$file" >"$ORG_SOURCE_FILE"
  org_convert "$file"
  ok "Company settings started in $(tilde "$file"), and in use"
  info "Fill in what applies. New tools and extensions install with: ${C_ACCENT}dataden update${C_OFF}"
  info "To share: put it in a private git repo; colleagues run: dataden org use <git URL>#$(basename "$file" .yml)"
}

org_remove() {
  [[ -s $ORG_SOURCE_FILE ]] || { ok "No company settings in use"; return 0; }
  rm -rf "$ORG_SOURCE_FILE" "$ORG_DIR" "$ORG_APPLIED" "$STATE_DIR/org-repo"
  ok "Company settings no longer used. What they installed (tools, extensions, certificates) stays."
}
