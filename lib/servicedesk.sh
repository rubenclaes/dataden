# shellcheck shell=bash
# dataden desk: your requests on the company's service desk portal (service_desk in the company
# settings), and new ones, via the Jira Service Management REST API. Works as a portal customer too,
# where Jira search (dataden jira) and the Atlassian MCP server can't.

# Your Atlassian account: EMAIL TOKEN on one line, readable by you only. One API token works on every
# Atlassian site your account can open.
DESK_LOGIN="$STATE_DIR/servicedesk-login"
DESK_TOKEN_URL=https://id.atlassian.com/manage-profile/security/api-tokens

desk_usage() {
  cat <<EOF
dataden desk: your requests on the service desk${ORG_SERVICE_DESK:+ ($ORG_SERVICE_DESK)}

  dataden desk              your open requests
  dataden desk all          also the ones shared with you (your organisation's)
  dataden desk new [TEXT]   create a request: pick the type, TEXT is the summary
  dataden desk ESD-123      one request: its details and the replies
  dataden desk ESD-123 comment TEXT
                            reply to it (everyone on the request sees it)
  dataden desk login        sign in again (a new API token)

The first time, it asks for an Atlassian API token (once). The portal is set in your company
settings as service_desk (dataden org).
EOF
}

cmd_desk() {
  case ${1:-} in
    help|-h|--help) desk_usage; return ;;
    login) desk_login; return ;;
  esac
  desk_ready
  case ${1:-} in
    "")  desk_list OWNED_REQUESTS ;;
    all) desk_list ALL_REQUESTS ;;
    new) shift; desk_new "$*" ;;
    [A-Za-z]*-[0-9]*)
      local key=${1^^}
      shift
      case ${1:-} in
        "")      desk_view "$key" ;;
        comment) shift; desk_comment "$key" "$*" ;;
        *)       die "Usage: dataden desk $key [comment TEXT]" ;;
      esac ;;
    *)   desk_usage; die "Unknown desk command: $1" ;;
  esac
}

# The portal from the settings: https://SITE/servicedesk/customer/portal/N -> DESK_SITE, DESK_PORTAL.
desk_portal() {
  [[ -n ${ORG_SERVICE_DESK:-} ]] ||
    die "No service desk in your company settings. Add a line like this to the settings file (dataden org shows where):
    service_desk: https://yourcompany.atlassian.net/servicedesk/customer/portal/1"
  [[ $ORG_SERVICE_DESK =~ ^https://([^/]+)/servicedesk/customer/portal/([0-9]+) ]] ||
    die "service_desk in your company settings isn't a portal link (…/servicedesk/customer/portal/N): $ORG_SERVICE_DESK"
  DESK_SITE=${BASH_REMATCH[1]} DESK_PORTAL=${BASH_REMATCH[2]}
}

# Settings, sign-in (asked the first time) and the service desk's id: everything the commands need.
desk_ready() {
  desk_portal
  if [[ ! -s $DESK_LOGIN ]]; then
    [[ -t 0 ]] || die "Not signed in to the service desk yet. Run: dataden desk login"
    info "First time: dataden needs an Atlassian API token to read and create your requests (once)."
    desk_login
  fi
  read -r DESK_EMAIL DESK_TOKEN <"$DESK_LOGIN"
  local body
  body=$(desk_api GET /rest/servicedeskapi/servicedesk?limit=100) || exit 1
  # The number in the portal link is the service desk's id (some sites also fill in portalId).
  DESK_ID=$(jq -r --arg p "$DESK_PORTAL" '.values[] | select(((.portalId // .id) | tostring) == $p) | .id' <<<"$body" | head -n 1)
  if [[ -z $DESK_ID ]]; then
    fail "Portal $DESK_PORTAL on $DESK_SITE isn't one you can open with $DESK_EMAIL."
    info "You can open: $(jq -r '[.values[] | "\(.projectName) (portal/\(.portalId // .id))"] | join(", ") | if . == "" then "none" else . end' <<<"$body")"
    exit 1
  fi
}

# desk_api METHOD PATH [JSON]: call the site's REST API; prints the response body. On an error it
# says what went wrong and returns 1. The credentials go to curl through stdin, never as arguments.
desk_api() {
  local response code data=() body_file=""
  if [[ -n ${3:-} ]]; then
    body_file=$(mktemp)
    printf '%s' "$3" >"$body_file"
    data=(--header 'Content-Type: application/json' --data-binary "@$body_file")
  fi
  response=$(printf 'user = "%s:%s"\n' "$DESK_EMAIL" "$DESK_TOKEN" |
    curl --silent --show-error --max-time 30 --config - --request "$1" \
      --header 'Accept: application/json' ${data[@]+"${data[@]}"} --write-out '\n%{http_code}' "https://$DESK_SITE$2") ||
    { [[ -z $body_file ]] || rm -f "$body_file"; fail "Could not reach $DESK_SITE."; return 1; }
  [[ -z $body_file ]] || rm -f "$body_file"
  code=${response##*$'\n'}
  response=${response%$'\n'*}
  case $code in
    2??) printf '%s' "$response"; return 0 ;;
    401) fail "$DESK_SITE doesn't accept your API token (expired?). Sign in again: dataden desk login" ;;
    404) fail "Not found on $DESK_SITE, or not one you can see with $DESK_EMAIL." ;;
    *)   fail "$DESK_SITE answered $code: $(jq -r '.errorMessage // ([.errors[]?.errorMessage] | join("; ")) // empty' <<<"$response" 2>/dev/null)" ;;
  esac
  return 1
}

desk_login() {
  desk_portal
  local email token default
  default=$(git config user.email 2>/dev/null || true)
  [[ $default != *noreply* ]] || default=""   # a GitHub privacy address is never the Atlassian sign-in
  info "1. Create an API token: click \"Create API token\", name it dataden, copy it."
  info "   $DESK_TOKEN_URL"
  { have open && open "$DESK_TOKEN_URL"; } >/dev/null 2>&1 ||
    { have wslview && wslview "$DESK_TOKEN_URL"; } >/dev/null 2>&1 ||
    { have xdg-open && xdg-open "$DESK_TOKEN_URL"; } >/dev/null 2>&1 || true
  read -rp "    2. Your email on $DESK_SITE${default:+ [$default]}: " email
  email=${email:-$default}
  read -rsp "    3. Paste the API token (hidden): " token
  echo
  [[ -n $email && -n $token ]] || die "Email and token are both needed. Try again: dataden desk login"
  [[ $email != *[[:space:]\"]* && $token != *[[:space:]\"]* ]] || die "That doesn't look like an email and a token."
  DESK_EMAIL=$email DESK_TOKEN=$token
  desk_api GET '/rest/servicedeskapi/servicedesk?limit=1' >/dev/null || die "Not signed in. Try again: dataden desk login"
  mkdir -p "$STATE_DIR"
  (umask 077 && printf '%s %s\n' "$email" "$token" >"$DESK_LOGIN")
  ok "Signed in to $DESK_SITE as $email"
}

desk_list() {
  local ownership=$1 start=0 page rows="" n
  while :; do
    page=$(desk_api GET "/rest/servicedeskapi/request?serviceDeskId=$DESK_ID&requestOwnership=$ownership&requestStatus=OPEN_REQUESTS&start=$start&limit=50") || exit 1
    rows+=$(jq -r '.values[] | [
        .issueKey,
        (.currentStatus.status // "?"),
        ((.requestFieldValues // [] | map(select(.fieldId == "summary"))[0].value) // "(no summary)"),
        (.reporter.displayName // "?"),
        (.createdDate.friendly // "?")
      ] | map(tostring | gsub("[\t\n]"; " ")) | @tsv' <<<"$page")$'\n'
    [[ $(jq -r '.isLastPage' <<<"$page") == false ]] || break
    start=$((start + 50))
  done
  rows=$(grep . <<<"$rows" || true)
  n=$(grep -c . <<<"$rows" || true)
  if [[ $ownership == ALL_REQUESTS ]]; then
    step "$n open request(s) on the service desk, yours and your organisation's"
  else
    step "$n open request(s) of yours on the service desk"
  fi
  [[ -n $rows ]] || { [[ $ownership == ALL_REQUESTS ]] || info "Your organisation's too: dataden desk all"; return 0; }
  local key st summary who created
  while IFS=$'\t' read -r key st summary who created; do
    printf '    %s%-10s%s %-24s %s\n' "$C_ACCENT" "$key" "$C_OFF" "$st" "$summary"
    printf '    %s%-10s %s%s · %s%s\n' "$C_DIM" "" "${who:+$who, }" "$created" "https://$DESK_SITE/servicedesk/customer/portal/$DESK_PORTAL/$key" "$C_OFF"
  done <<<"$rows"
  echo
}

# desk_pick PROMPT 3<CHOICES: shows the "id<TAB>label" lines of file descriptor 3 numbered, asks for a
# number (on stdin); prints the chosen id.
desk_pick() {
  local ids=() labels=() id label i=0 answer
  while IFS=$'\t' read -r id label <&3; do ids+=("$id"); labels+=("$label"); done
  ((${#ids[@]})) || return 1
  for label in "${labels[@]}"; do i=$((i + 1)); printf '    %s%2d%s  %s\n' "$C_ACCENT" "$i" "$C_OFF" "$label" >&2; done
  while :; do
    read -rp "    $1 [1-${#ids[@]}]: " answer || return 1
    if [[ $answer =~ ^[0-9]+$ ]] && ((answer >= 1 && answer <= ${#ids[@]})); then
      printf '%s' "${ids[answer - 1]}"
      return 0
    fi
  done
}

desk_new() {
  local summary=$1 types type_id type_name fields values description field_json answer body key
  types=$(desk_api GET "/rest/servicedeskapi/servicedesk/$DESK_ID/requesttype?limit=100") || exit 1
  step "New request on the service desk"
  type_id=$(desk_pick "Which type" 3< <(jq -r --arg dim "$C_DIM" --arg off "$C_OFF" '.values[]
      | [.id, .name + (if (.description // "") != "" then "  " + $dim + (.description | gsub("[\t\n]"; " ") | .[0:70]) + $off else "" end)]
      | @tsv' <<<"$types")) || die "No request type chosen (or none you can use)."
  type_name=$(jq -r --arg id "$type_id" '.values[] | select(.id == $id) | .name' <<<"$types")
  fields=$(desk_api GET "/rest/servicedeskapi/servicedesk/$DESK_ID/requesttype/$type_id/field") || exit 1
  # Required fields dataden can't ask for (dates, people, files): say so before any typing.
  local hard
  hard=$(jq -r '[.requestTypeFields[] | select(.required and (.fieldId | IN("summary", "description") | not)
                 and ((.validValues // []) | length == 0) and ((.jiraSchema.type // "") | IN("string", "number") | not)) | .name]
                | join(", ")' <<<"$fields")
  [[ -z $hard ]] || die "\"$type_name\" needs $hard, which dataden can't fill in. Use the portal: $ORG_SERVICE_DESK"

  [[ -n $summary ]] || read -rp "    Summary: " summary
  [[ -n $summary ]] || die "A request needs a summary."
  info "Description (end with an empty line):"
  description=""
  while IFS= read -r answer && [[ -n $answer ]]; do description+="$answer"$'\n'; done
  values=$(jq -n --arg s "$summary" --arg d "${description%$'\n'}" '{summary: $s} + (if $d != "" then {description: $d} else {} end)')

  # Other required fields: a choice from a list, or text. Anything else: the portal is the way.
  local fid fname ftype choice text
  while IFS=$'\t' read -r fid fname ftype <&4; do
    [[ -n $fid ]] || continue
    if [[ $(jq --arg f "$fid" '[.requestTypeFields[] | select(.fieldId == $f) | .validValues[]?] | length' <<<"$fields") -gt 0 ]]; then
      info "$fname:"
      choice=$(desk_pick "$fname" 3< <(jq -r --arg f "$fid" '.requestTypeFields[] | select(.fieldId == $f) | .validValues[] | [.value, .label] | @tsv' <<<"$fields")) ||
        die "No $fname chosen."
      case $ftype in
        array) field_json=$(jq -n --arg v "$choice" '[{id: $v}]') ;;
        *)     field_json=$(jq -n --arg v "$choice" '{id: $v}') ;;
      esac
    else
      read -rp "    $fname: " text
      if [[ $ftype == number ]]; then field_json=$(jq -n --arg v "$text" '$v | tonumber') || die "$fname: a number, please."
      else field_json=$(jq -n --arg v "$text" '$v'); fi
    fi
    values=$(jq --arg f "$fid" --argjson v "$field_json" '. + {($f): $v}' <<<"$values")
  done 4< <(jq -r '.requestTypeFields[] | select(.required and (.fieldId != "summary") and (.fieldId != "description"))
                  | [.fieldId, .name, (.jiraSchema.type // "")] | @tsv' <<<"$fields")

  printf '\n    %s%s%s: %s\n' "$C_BOLD" "$type_name" "$C_OFF" "$summary"
  read -rp "    Create this request on $DESK_SITE as $DESK_EMAIL? [Y/n] " answer
  [[ $answer != [nN]* ]] || { info "Not created."; return 0; }
  body=$(jq -n --arg sd "$DESK_ID" --arg rt "$type_id" --argjson v "$values" \
    '{serviceDeskId: $sd, requestTypeId: $rt, requestFieldValues: $v}')
  key=$(desk_api POST /rest/servicedeskapi/request "$body" | jq -r '.issueKey') || exit 1
  ok "Created $key: https://$DESK_SITE/servicedesk/customer/portal/$DESK_PORTAL/$key"
}

# desk_view KEY: what the portal shows for one request: status, fields, description, public replies.
desk_view() {
  local key=$1 req comments
  req=$(desk_api GET "/rest/servicedeskapi/request/$key") || exit 1
  comments=$(desk_api GET "/rest/servicedeskapi/request/$key/comment?public=true&limit=100") || exit 1
  step "$key  $(jq -r '(.requestFieldValues[] | select(.fieldId == "summary") | .value) // "(no summary)"' <<<"$req")"
  info "$(jq -r '"\(.currentStatus.status // "?") · \(.reporter.displayName // "?"), \(.createdDate.friendly // "?")"' <<<"$req")"
  info "${C_DIM}https://$DESK_SITE/servicedesk/customer/portal/$DESK_PORTAL/$key${C_OFF}"
  echo
  # The other fields, as "label: value"; objects and lists show their names.
  jq -r '
    def show: if type == "object" then (.value // .name // .displayName // .label // empty | tostring)
              elif type == "array" then (map(show) | join(", "))
              else tostring end;
    .requestFieldValues[] | select(.fieldId | IN("summary", "description") | not)
    | (.value | show) as $v | select($v != "" and $v != "null")
    | [(.label | if length > 32 then .[0:31] + "…" else . end), $v] | @tsv' <<<"$req" |
    while IFS=$'\t' read -r label value; do printf '    %s%-33s%s %s\n' "$C_DIM" "$label" "$C_OFF" "$value"; done
  jq -r '(.requestFieldValues[] | select(.fieldId == "description") | .value // empty)' <<<"$req" |
    desk_text | { echo; cat; }
  local n
  n=$(jq '[.values[] | select(.public != false)] | length' <<<"$comments")
  if ((n == 0)); then
    printf '\n    %sNo replies yet.%s Reply: dataden desk %s comment "..."\n\n' "$C_DIM" "$C_OFF" "$key"
    return 0
  fi
  printf '\n  %s%d repl%s%s\n' "$C_BOLD" "$n" "$( ((n == 1)) && echo y || echo ies)" "$C_OFF"
  # Mentions ([~accountid:…]) by name, for the people on this request.
  jq -r --arg a "$C_ACCENT" --arg d "$C_DIM" --arg o "$C_OFF" --argjson req "$req" '
    ([$req.reporter] + [.values[].author] | map(select(.accountId)) | map({key: .accountId, value: .displayName}) | from_entries) as $who
    | .values[] | select(.public != false)
    | "\n\($a)\(.author.displayName // "?")\($o) \($d)· \(.created.friendly // "")\($o)\n"
      + (.body | gsub("\\[~accountid:(?<id>[^\\]]+)\\]"; "@" + ($who[.id] // "someone")))' <<<"$comments" | desk_text
  printf '\n    %sReply: dataden desk %s comment "..."%s\n\n' "$C_DIM" "$key" "$C_OFF"
}

# Jira text markup, readable: {{code}} -> code; lines indented.
desk_text() { sed -E 's/\r$//; s/\{\{([^}]*)\}\}/\1/g; s/^[[:space:]]*$//; /./s/^/    /'; }

# desk_comment KEY TEXT: a public reply, as on the portal.
desk_comment() {
  local key=$1 text=$2
  if [[ -z $text ]]; then
    info "Your reply to $key (end with an empty line):"
    local line
    while IFS= read -r line && [[ -n $line ]]; do text+="$line"$'\n'; done
    text=${text%$'\n'}
  fi
  [[ -n $text ]] || die "Nothing to send."
  desk_api POST "/rest/servicedeskapi/request/$key/comment" "$(jq -n --arg b "$text" '{body: $b, public: true}')" >/dev/null || exit 1
  ok "Replied on $key: https://$DESK_SITE/servicedesk/customer/portal/$DESK_PORTAL/$key"
}
