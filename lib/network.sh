# shellcheck shell=bash
# Connections (part of dataden doctor; `dataden net` alone) and dataden certs: check the connections
# analysts need, and trust company root certificates
# (TLS-inspecting proxies such as Zscaler or Netskope) in Ubuntu and the tools that bring their own.

NET_CHECKS=(
  "GitHub|https://github.com"
  "GitHub API (gh, Copilot CLI)|https://api.github.com"
  "GitHub Copilot|https://api.githubcopilot.com"
  "dataden updates|https://raw.githubusercontent.com"
  "Homebrew packages|https://ghcr.io/v2/"
  "Python packages (uv)|https://pypi.org/simple/"
  "npm packages|https://registry.npmjs.org"
  "Maven Central|https://repo.maven.apache.org/maven2/"
  "Microsoft sign-in (az)|https://login.microsoftonline.com"
  "Atlassian (Jira, Confluence)|https://api.atlassian.com"
  "Atlassian MCP server|https://mcp.atlassian.com"
  "Claude Code|https://api.anthropic.com"
)

# net_probe URL -> "CURL_EXIT HTTP_CODE SECONDS"
net_probe() {
  local out rc=0
  out=$(curl -sS -o /dev/null --connect-timeout 5 --max-time 12 -w '%{http_code} %{time_total}' "$1" 2>/dev/null) || rc=$?
  printf '%s %s\n' "$rc" "${out:-000 0}"
}

net_problem() {   # plain words for a curl exit code
  case $1 in
    6)  echo "can't find the server name (DNS)" ;;
    7)  echo "connection refused or blocked" ;;
    28) echo "no answer (firewall or VPN?)" ;;
    35) echo "secure connection failed (proxy?)" ;;
    51|60) echo "certificate not trusted" ;;
    *)  echo "failed (curl error $1)" ;;
  esac
}

cmd_net() {
  step "Network check"
  net_report || { echo; return 1; }
  ok "All $NET_OK connections work"
  echo
}

# net_report: one line per connection, then what to do about failures. Sets NET_OK and NET_FAILED;
# returns 1 when something can't be reached.
NET_OK=0 NET_FAILED=0
net_report() {
  local checks=("${NET_CHECKS[@]}") i tmp name url rc secs failed=0 untrusted=0 unreachable=0
  if [[ -z ${PULSAR_ADMIN_URL:-} && -f $PULSAR_CONF ]]; then
    # shellcheck disable=SC1090
    PULSAR_ADMIN_URL=$(source "$PULSAR_CONF"; printf '%s' "${PULSAR_ADMIN_URL:-}")
  fi
  PULSAR_ADMIN_URL=${PULSAR_ADMIN_URL:-$ORG_PULSAR_ADMIN_URL}
  [[ -z ${PULSAR_ADMIN_URL:-} ]] || checks+=("Pulsar admin API|${PULSAR_ADMIN_URL%/}/admin/v2/clusters")
  # Company hosts and checks from org.conf (NET_CHECKS: "Name|https://url;Name|https://url").
  [[ -z $ORG_GITHUB_HOST ]] || checks+=("GitHub Enterprise|https://$ORG_GITHUB_HOST")
  [[ -z $ORG_ATLASSIAN_SITE ]] || checks+=("Your Atlassian site|https://$ORG_ATLASSIAN_SITE")
  local extra
  if [[ -n $ORG_NET_CHECKS ]]; then
    IFS=';' read -ra extra <<<"$ORG_NET_CHECKS"
    for i in "${extra[@]}"; do [[ $i == *'|http'* ]] && checks+=("$i"); done
  fi

  tmp=$(mktemp -d)
  for i in "${!checks[@]}"; do net_probe "${checks[i]#*|}" >"$tmp/$i" & done   # all at once: ~5s, not a minute
  wait
  for i in "${!checks[@]}"; do
    name=${checks[i]%%|*} url=${checks[i]#*|}
    read -r rc _ secs <"$tmp/$i"
    url=${url#https://}; url=${url#http://}; url=${url%%/*}
    if [[ $rc -eq 0 ]]; then
      printf '    %s✓%s %-30s %s%-28s %5d ms%s\n' "$C_GREEN" "$C_OFF" "$name" "$C_DIM" "$url" "$(awk -v s="$secs" 'BEGIN { print int(s * 1000) }')" "$C_OFF"
    else
      printf '    %s✗%s %-30s %-28s %s\n' "$C_RED" "$C_OFF" "$name" "$url" "$(net_problem "$rc")"
      failed=$((failed + 1))
      [[ $rc != 51 && $rc != 60 ]] || untrusted=$((untrusted + 1))
      [[ $rc != 6 && $rc != 7 && $rc != 28 ]] || unreachable=$((unreachable + 1))
    fi
  done
  rm -rf "$tmp"

  local proxy=${HTTPS_PROXY:-${https_proxy:-}} mode="NAT (default)" conf
  conf=$(wslconfig_path)
  if [[ -n $conf ]] && grep -qiE '^[[:space:]]*networkingMode[[:space:]]*=[[:space:]]*mirrored' "$conf" 2>/dev/null; then mode=mirrored; fi
  # shellcheck disable=SC2034  # read by cmd_doctor
  NET_OK=$((${#checks[@]} - failed)) NET_FAILED=$failed
  info "${C_DIM}DNS server: $(awk '/^nameserver/ { print $2; exit }' /etc/resolv.conf)   Proxy: ${proxy:-none}$(is_wsl && printf '   WSL networking: %s' "$mode")${C_OFF}"
  ((failed)) || return 0
  if ((untrusted)); then
    warn "A company proxy is probably inspecting secure connections. Fix: dataden certs"
  fi
  if ((unreachable)) && is_wsl && [[ $mode != mirrored ]]; then
    warn "On a VPN? In %USERPROFILE%\\.wslconfig set networkingMode=mirrored under [wsl2], then run wsl --shutdown in PowerShell"
  elif ((unreachable)); then
    warn "Some servers can't be reached: check the VPN, or ask IT whether they're blocked."
  fi
  return 1
}

# --- Certificates -------------------------------------------------------------

cert_fingerprint() { openssl x509 -noout -fingerprint -sha256 -in "$1" 2>/dev/null | sed 's/.*=//; s/://g'; }
cert_name() {
  local n
  n=$(openssl x509 -noout -subject -nameopt multiline -in "$1" 2>/dev/null | sed -n 's/^ *commonName *= *//p' | head -n 1)
  [[ -n $n ]] || n=$(openssl x509 -noout -subject -in "$1" 2>/dev/null | sed 's/^subject= *//')
  printf '%s' "$n"
}

# Splits PEM file $1 into one file per certificate in directory $2.
cert_split() { awk -v dir="$2" '/-----BEGIN CERTIFICATE-----/ { n++ } n { print > (dir "/" n ".pem") }' "$1"; }

# The JDK from Homebrew has its own trust store; dataden's certificates are added to it (and again
# after a Java upgrade, because `dataden update` refreshes them).
java_trust_sync() {
  local keytool="${HOMEBREW_PREFIX:-/home/linuxbrew/.linuxbrew}/opt/openjdk@21/bin/keytool" f alias aliases
  [[ -x $keytool ]] || return 0
  aliases=$("$keytool" -list -cacerts -storepass changeit 2>/dev/null | sed -n 's/^\(dataden-[^,]*\),.*/\1/p')
  for alias in $aliases; do
    [[ -f $CERT_DIR/$alias.crt ]] || "$keytool" -delete -cacerts -storepass changeit -alias "$alias" >/dev/null 2>&1 || true
  done
  for f in "$CERT_DIR"/*.crt; do
    [[ -f $f ]] || continue
    alias=$(basename "$f" .crt)
    grep -qxF "$alias" <<<"$aliases" ||
      "$keytool" -importcert -noprompt -cacerts -storepass changeit -alias "$alias" -file "$f" >/dev/null 2>&1 ||
      warn "Could not add $(cert_name "$f") to Java's trust store"
  done
}

certs_usage() {
  cat <<EOF
dataden certs: trust your company's root certificates in Ubuntu (fixes "certificate not trusted")

  dataden certs              copy the company roots Windows trusts into Ubuntu, Java, Node and Python
  dataden certs --from FILE  add certificates from a .pem/.crt file (for example from IT)
  dataden certs --list       show the certificates dataden added
  dataden certs --remove     remove them again
EOF
}

cmd_certs() {
  local from="" refresh=0
  case ${1:-} in
    "") ;;
    --from) from=${2:-}; [[ -f $from ]] || die "Usage: dataden certs --from FILE.pem (file not found: ${from:-none})" ;;
    --refresh) refresh=1 ;;
    --list) certs_list; return ;;
    --remove) certs_remove; return ;;
    help|-h|--help) certs_usage; return ;;
    *) certs_usage; die "Unknown option: $1" ;;
  esac
  have openssl || die "openssl is missing. Run: dataden update"
  local tmp f fp name added=() skipped=0
  tmp=$(mktemp -d)
  mkdir -p "$tmp/one" "$tmp/system"
  if [[ -n $from ]]; then
    tr -d '\r' <"$from" >"$tmp/all.pem"
  elif ((refresh)) && ! is_wsl; then
    rm -rf "$tmp"; java_trust_sync; return 0
  else
    is_wsl || die "Outside WSL there's no Windows to read from. Use a file from IT: dataden certs --from FILE.pem"
    ((refresh)) || step "Reading the company certificates Windows trusts"
    run_windows_script export-root-certs.ps1 | tr -d '\r' >"$tmp/all.pem" || die "Could not read the Windows certificate store."
  fi
  if ! grep -q 'BEGIN CERTIFICATE' "$tmp/all.pem"; then
    rm -rf "$tmp"
    ((refresh)) || ok "Nothing to add: Windows has no extra company certificates"
    java_trust_sync
    return 0
  fi

  # What Ubuntu already trusts, by fingerprint.
  cert_split /etc/ssl/certs/ca-certificates.crt "$tmp/system"
  for f in "$tmp/system"/*.pem; do cert_fingerprint "$f"; done >"$tmp/known"

  cert_split "$tmp/all.pem" "$tmp/one"
  for f in "$tmp/one"/*.pem; do
    fp=$(cert_fingerprint "$f")
    [[ -n $fp ]] || continue
    if grep -qxF "$fp" "$tmp/known" || [[ -f $CERT_DIR/dataden-${fp:0:16}.crt ]]; then skipped=$((skipped + 1)); continue; fi
    if ! openssl x509 -checkend 0 -noout -in "$f" >/dev/null 2>&1; then skipped=$((skipped + 1)); continue; fi
    if ! openssl x509 -noout -text -in "$f" 2>/dev/null | grep -q 'CA:TRUE'; then
      warn "Skipped $(cert_name "$f"): not a certificate authority (ask IT for the root certificate)"
      continue
    fi
    sudo mkdir -p "$CERT_DIR"
    sudo install -m 644 "$f" "$CERT_DIR/dataden-${fp:0:16}.crt"
    added+=("$(cert_name "$f")")
  done
  rm -rf "$tmp"

  if ((${#added[@]})); then
    run_quiet "Updating Ubuntu's trusted certificates" sudo update-ca-certificates
    java_trust_sync
    local n
    for n in "${added[@]}"; do ok "Trusted: $n"; done
    info "Ubuntu, git, curl, Java, Node, Python/uv and the Azure CLI now trust them (new terminals)."
  else
    java_trust_sync
    ((refresh)) || ok "Nothing new: Ubuntu already trusts these certificates ($skipped checked)"
  fi
}

certs_list() {
  local f found=0
  step "Certificates added by dataden"
  for f in "$CERT_DIR"/*.crt; do
    [[ -f $f ]] || continue
    found=1
    ok "$(cert_name "$f")  ${C_DIM}(valid until $(openssl x509 -noout -enddate -in "$f" | sed 's/notAfter=//'))${C_OFF}"
  done
  ((found)) || info "None. Add your company's with: dataden certs"
}

certs_remove() {
  compgen -G "$CERT_DIR/*.crt" >/dev/null || { ok "No certificates from dataden to remove"; return 0; }
  sudo rm -rf "$CERT_DIR"
  run_quiet "Updating Ubuntu's trusted certificates" sudo update-ca-certificates --fresh
  java_trust_sync
  ok "Removed the certificates dataden added (open a new terminal)"
}
