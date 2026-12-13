# shellcheck shell=bash
# `dataden pulsar`: read-only browsing of a Pulsar cluster through its admin REST API (curl + jq).
# Nothing here creates subscriptions, consumes, acknowledges or produces messages.
#
# Connection: ~/.config/dataden/pulsar.env (written by `dataden pulsar setup`, readable only by you),
# or the environment variables PULSAR_ADMIN_URL, PULSAR_TOKEN and optionally PULSAR_CA_FILE.

PULSAR_CONF="$STATE_DIR/pulsar.env"

pulsar_usage() {
  cat <<EOF
dataden pulsar: look at Pulsar topics and messages (read-only)

  dataden pulsar setup                     save the admin URL and token (asked once)
  dataden pulsar topics TENANT/NAMESPACE   list topics
  dataden pulsar peek TOPIC [N] [--latest] show the first N messages (default 5), or the newest with --latest
  dataden pulsar stats TOPIC               message count, storage and backlog per subscription

TOPIC is tenant/namespace/topic or persistent://tenant/namespace/topic.
Partitioned topics: peek shows partition 0; pick another with --partition P.
EOF
}

pulsar_load() {
  if [[ -z ${PULSAR_ADMIN_URL:-} && -f $PULSAR_CONF ]]; then
    # shellcheck disable=SC1090
    source "$PULSAR_CONF"
  fi
  PULSAR_ADMIN_URL=${PULSAR_ADMIN_URL:-$ORG_PULSAR_ADMIN_URL}   # the company default, until you set your own
  [[ -n ${PULSAR_ADMIN_URL:-} ]] || die "No Pulsar connection yet. Run: dataden pulsar setup"
  PULSAR_ADMIN_URL=${PULSAR_ADMIN_URL%/}
}

# curl against the admin API. The token goes through a private header file, never the command line.
# Usage: pulsar_curl PATH OUTFILE [HEADERFILE] -> prints the HTTP status code.
pulsar_curl() {
  local path=$1 out=$2 headers=${3:-/dev/null} auth status
  local args=(-sS -o "$out" -D "$headers" -w '%{http_code}' --connect-timeout 10 --max-time 60)
  [[ -n ${PULSAR_CA_FILE:-} ]] && args+=(--cacert "$PULSAR_CA_FILE")
  auth=$(mktemp)
  chmod 600 "$auth"
  if [[ -n ${PULSAR_TOKEN:-} ]]; then printf 'Authorization: Bearer %s\n' "$PULSAR_TOKEN" >"$auth"; fi
  status=$(curl "${args[@]}" -H @"$auth" "$PULSAR_ADMIN_URL/admin/v2/$path") || status=000
  rm -f "$auth"
  printf '%s' "$status"
}

pulsar_fail() {   # explain an HTTP status in plain words
  local status=$1 what=$2 body=${3:-}
  local detail=""
  [[ -n $body && -s $body ]] && detail=$(jq -r '.reason // empty' "$body" 2>/dev/null || true)
  case $status in
    000) die "Can't reach $PULSAR_ADMIN_URL. On the VPN? Check the URL with: dataden pulsar setup" ;;
    401|403) die "Not allowed to read $what ($status). Check your token: dataden pulsar setup" ;;
    404) die "$what not found.${detail:+ $detail}" ;;
    *) die "Pulsar said $status for $what.${detail:+ $detail}" ;;
  esac
}

# tenant/ns/topic or persistent://tenant/ns/topic -> URL path persistent/tenant/ns/topic
pulsar_topic_path() {
  local t=${1#persistent://}
  [[ $t == */*/* ]] || die "Topic must look like tenant/namespace/topic (got: $1)"
  local tenant=${t%%/*} rest=${t#*/}
  local ns=${rest%%/*} name=${rest#*/}
  printf 'persistent/%s/%s/%s' "$(jq -rn --arg s "$tenant" '$s|@uri')" \
    "$(jq -rn --arg s "$ns" '$s|@uri')" "$(jq -rn --arg s "$name" '$s|@uri')"
}

pulsar_header() {   # value of header $2 in header dump $1 (case-insensitive)
  tr -d '\r' <"$1" | sed -n "s/^$2: //Ip" | head -n 1
}

pulsar_partitions() {   # number of partitions, 0 when not partitioned
  local body status n
  body=$(mktemp)
  status=$(pulsar_curl "$1/partitions" "$body")
  n=0
  if [[ $status == 200 ]]; then n=$(jq -r '.partitions // 0' "$body" 2>/dev/null || echo 0); fi
  rm -f "$body"
  printf '%s' "${n:-0}"
}

# Ask for the connection details; sets PULSAR_NEW_URL and PULSAR_NEW_TOKEN (nothing is saved).
pulsar_prompt() {
  local current=$ORG_PULSAR_ADMIN_URL
  if [[ -f $PULSAR_CONF ]]; then current=$(sed -n 's/^PULSAR_ADMIN_URL=//p' "$PULSAR_CONF" | tr -d "'\""); fi
  while true; do
    read -rp "    Pulsar admin URL (e.g. https://pulsar.example.com:8443)${current:+ [$current]}: " PULSAR_NEW_URL
    PULSAR_NEW_URL=${PULSAR_NEW_URL:-$current}
    PULSAR_NEW_URL=${PULSAR_NEW_URL%/}
    [[ $PULSAR_NEW_URL == http://* || $PULSAR_NEW_URL == https://* ]] && break
    warn "The URL must start with http:// or https://"
  done
  read -rsp "    Pulsar token (input hidden; leave empty if none): " PULSAR_NEW_TOKEN
  echo
}

pulsar_save() {   # pulsar_save URL TOKEN -> private config file
  mkdir -p "$STATE_DIR"
  (umask 077 && printf 'PULSAR_ADMIN_URL=%q\nPULSAR_TOKEN=%q\n' "$1" "$2" >"$PULSAR_CONF")
}

cmd_pulsar_setup() {
  step "Pulsar connection"
  info "Saved in $PULSAR_CONF (only readable by you, never in the repo)."
  pulsar_prompt
  pulsar_save "$PULSAR_NEW_URL" "$PULSAR_NEW_TOKEN"
  ok "Saved. Try: dataden pulsar topics TENANT/NAMESPACE"
}

cmd_pulsar_topics() {
  local ns=${1:-}
  [[ $ns == */* && $ns != */*/* ]] || die "Usage: dataden pulsar topics TENANT/NAMESPACE"
  pulsar_load
  local tenant=${ns%%/*} name=${ns#*/} plain parted status
  plain=$(mktemp); parted=$(mktemp)
  status=$(pulsar_curl "persistent/$tenant/$name" "$plain")
  [[ $status == 200 ]] || pulsar_fail "$status" "namespace $ns" "$plain"
  status=$(pulsar_curl "persistent/$tenant/$name/partitioned" "$parted")
  [[ $status == 200 ]] || echo '[]' >"$parted"
  # Partitioned topics once (marked), plain topics without their -partition-N children.
  local list line
  list=$(jq -rn --slurpfile p "$parted" --slurpfile t "$plain" '
    ($p[0] | map(sub("^persistent://"; "")) ) as $parts
    | ($parts | map(. + "  (partitioned)")) +
      ($t[0] | map(sub("^persistent://"; "")) | map(select(test("-partition-[0-9]+$") | not)))
    | sort | .[]')
  rm -f "$plain" "$parted"
  if [[ ! -t 1 ]]; then
    [[ -z $list ]] || printf '%s\n' "$list"   # plain list for scripts and pipes
    return 0
  fi
  step "Topics in $ns ($(grep -c . <<<"$list" || true))"
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    if [[ $line == *'  (partitioned)' ]]; then
      printf '    %s•%s %s  %s(partitioned)%s\n' "$C_ACCENT" "$C_OFF" "${line%  (partitioned)}" "$C_DIM" "$C_OFF"
    else
      printf '    %s•%s %s\n' "$C_ACCENT" "$C_OFF" "$line"
    fi
  done <<<"$list"
  echo
}

cmd_pulsar_peek() {
  local topic="" count=5 initial=earliest partition=0
  while [[ $# -gt 0 ]]; do
    case $1 in
      --latest) initial=latest; shift ;;
      --partition) partition=${2:?--partition needs a number}; shift 2 ;;
      [0-9]*) count=$1; shift ;;
      *) topic=$1; shift ;;
    esac
  done
  [[ -n $topic ]] || die "Usage: dataden pulsar peek TOPIC [N] [--latest] [--partition P]"
  pulsar_load
  local path parts
  path=$(pulsar_topic_path "$topic")
  parts=$(pulsar_partitions "$path")
  if [[ $parts -gt 0 ]]; then
    info "Partitioned topic ($parts partitions): showing partition $partition. Others: --partition P"
    path="$path-partition-$partition"
  fi

  local i status body headers published key props id shown=0
  local jq_color=(-M)
  [[ -t 1 ]] && jq_color=(-C)   # colours only on a terminal, plain text when saved to a file
  body=$(mktemp); headers=$(mktemp)
  for ((i = 1; i <= count; i++)); do
    status=$(pulsar_curl "$path/examinemessage?initialPosition=$initial&messagePosition=$i" "$body" "$headers")
    if [[ $status == 412 ]]; then
      [[ $shown -gt 0 ]] || info "The topic is empty."
      break
    fi
    [[ $status == 200 ]] || pulsar_fail "$status" "topic $topic" "$body"
    published=$(pulsar_header "$headers" X-Pulsar-publish-time)
    key=$(pulsar_header "$headers" X-Pulsar-partition-key)
    props=$(pulsar_header "$headers" X-Pulsar-PROPERTY)
    id=$(pulsar_header "$headers" X-Pulsar-Message-ID)
    printf '\n%s#%d%s  %s  key: %s  id: %s\n' "$C_BOLD$C_CYAN" "$i" "$C_OFF" "${published:-?}" "${key:--}" "${id:-?}"
    if [[ -n $props && $props != '{}' ]]; then printf '    properties: %s\n' "$props"; fi
    if jq -e . "$body" >/dev/null 2>&1; then
      jq "${jq_color[@]}" . "$body" | sed 's/^/    /'
    elif grep -qI . "$body" 2>/dev/null || [[ ! -s $body ]]; then
      sed 's/^/    /' "$body"; echo
    else
      printf '    (binary payload, %s bytes)\n' "$(wc -c <"$body")"
    fi
    shown=$((shown + 1))
  done
  rm -f "$body" "$headers"
  echo
}

cmd_pulsar_stats() {
  local topic=${1:-}
  [[ -n $topic ]] || die "Usage: dataden pulsar stats TOPIC"
  pulsar_load
  local path parts body status endpoint
  path=$(pulsar_topic_path "$topic")
  parts=$(pulsar_partitions "$path")
  endpoint=stats
  [[ $parts -gt 0 ]] && endpoint="partitioned-stats?perPartition=false"
  body=$(mktemp)
  status=$(pulsar_curl "$path/$endpoint" "$body")
  [[ $status == 200 ]] || pulsar_fail "$status" "topic $topic" "$body"
  local indent=''
  if [[ -t 1 ]]; then step "Stats for $topic"; indent='    '; fi
  jq -r --arg parts "$parts" --arg indent "$indent" '
    def human: if . >= 1073741824 then "\(. / 1073741824 * 10 | floor / 10) GB"
               elif . >= 1048576 then "\(. / 1048576 * 10 | floor / 10) MB"
               elif . >= 1024 then "\(. / 1024 * 10 | floor / 10) KB" else "\(.) B" end;
    ( "Messages published: \(.msgInCounter // 0)",
      "Storage:            \((.storageSize // 0) | human)",
      (if $parts != "0" then "Partitions:         \($parts)" else empty end),
      "Subscriptions:      \(.subscriptions | length)",
      (.subscriptions // {} | to_entries[] |
        "  - \(.key): backlog \(.value.msgBacklog // 0), \(.value.type // "?"), \(.value.consumers // [] | length) consumer(s)")
    ) | $indent + .
  ' "$body"
  rm -f "$body"
  if [[ -t 1 ]]; then echo; fi
}

cmd_pulsar() {
  local sub=${1:-help}
  shift || true
  case $sub in
    setup)  cmd_pulsar_setup ;;
    topics) cmd_pulsar_topics "$@" ;;
    peek)   cmd_pulsar_peek "$@" ;;
    stats)  cmd_pulsar_stats "$@" ;;
    help|-h|--help) pulsar_usage ;;
    *) pulsar_usage; die "Unknown pulsar command: $sub" ;;
  esac
}
