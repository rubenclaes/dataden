# shellcheck shell=bash
# dataden log: a quick work log for time registration. Each entry starts when you log it and lasts
# until the next one. Plain text files, one per month (~/worklog/2026-12.txt), one line per entry:
#   2026-12-14 09:30 ABC-123 review the order contract
# Fix a mistake by editing the file. Entries with the same Jira key count as one task.

WORKLOG_DIR=${DATADEN_WORKLOG:-$HOME/worklog}

log_usage() {
  cat <<EOF
dataden log: note what you work on; the times add up for your time registration

  dataden log ABC-123 order contract   start working on something (now)
  dataden log 9:15 standup             ... or since 9:15 today, if you forgot
  dataden log lunch                    a break (also: stop, pause, break, done)
  dataden log                          today, with durations
  dataden log yesterday                yesterday
  dataden log week [last]              hours per task per day, this week or last week
  dataden log week [last] --csv        the same as CSV (date, task, hours, notes) for Excel

A Jira key in the text (ABC-123) groups entries into one task; in a git repo whose branch name has
one (feature/ABC-123-refund), it's added for you. Hours are rounded to 15 minutes.
Files: $(tilde "$WORKLOG_DIR")/YYYY-MM.txt, one line per entry; edit them to fix a mistake.
EOF
}

cmd_log() {
  case ${1:-} in
    "")        log_day "$(date +%F)" ;;
    yesterday) log_day "$(date -d yesterday +%F)" ;;
    week)      shift; log_week "$@" ;;
    help|-h|--help) log_usage ;;
    *)         log_add "$@" ;;
  esac
}

log_file() { printf '%s/%s.txt' "$WORKLOG_DIR" "${1:0:7}"; }   # log_file YYYY-MM-DD

log_add() {
  local at today file
  today=$(date +%F)
  at=$(date +%H:%M)
  if [[ $1 =~ ^([01]?[0-9]|2[0-3])[:.]([0-5][0-9])$ ]]; then
    at=$(printf '%02d:%s' "$((10#${BASH_REMATCH[1]}))" "${BASH_REMATCH[2]}")
    shift
  elif [[ $1 =~ ^[0-9]{1,2}[:.][0-9]{2}$ ]]; then
    die "$1 isn't a time of day. For example: dataden log 9:15 standup"
  fi
  [[ $# -gt 0 ]] || die "What are you working on? For example: dataden log ABC-123 review the order contract"
  local text=$* key=""
  # In a repo on a branch like feature/ABC-123-refund, the entry gets that Jira key.
  if [[ ! $text =~ [A-Z][A-Z0-9]+-[0-9]+ && ! ${text,,} =~ ^(stop|pause|break|lunch|done)$ ]]; then
    key=$(log_branch_key)
    if [[ -n $key ]]; then text="$key $text"; fi
  fi
  file=$(log_file "$today")
  mkdir -p "$WORKLOG_DIR"
  printf '%s %s %s\n' "$today" "$at" "$text" >>"$file"
  sort -s -k1,1 -k2,2 -o "$file" "$file"   # an entry for earlier today goes in its place
  ok "$at  $text${key:+  ${C_DIM}(Jira key from your git branch)${C_OFF}}"
  info "${C_DIM}Today so far: $(log_rows "$today" "$today" | log_total) · see the day: dataden log${C_OFF}"
}

# The Jira key in the current git branch name (feature/ABC-123-refund -> ABC-123), if any.
log_branch_key() {
  local branch
  branch=$(git branch --show-current 2>/dev/null) || return 0
  if [[ $branch =~ (^|[^A-Za-z0-9])([A-Z][A-Z0-9]+-[0-9]+) ]]; then printf '%s' "${BASH_REMATCH[2]}"; fi
}

# log_rows FROM TO: one row per entry between two dates (see lib/worklog.awk).
log_rows() {
  local from=$1 to=$2 files=() month
  month=${from:0:7}
  while [[ ! $month > ${to:0:7} ]]; do
    [[ -f $WORKLOG_DIR/$month.txt ]] && files+=("$WORKLOG_DIR/$month.txt")
    month=$(date -d "$month-01 +1 month" +%Y-%m)
  done
  ((${#files[@]})) || return 0
  awk -v from="$from" -v to="$to" '$1 >= from && $1 <= to' "${files[@]}" | sort -s -k1,1 -k2,2 |
    awk -v today="$(date +%F)" -v now="$(( $(date +%-H) * 60 + $(date +%-M) ))" -f "$DATADEN_HOME/lib/worklog.awk"
}

log_total() { awk -F'\t' '$3 > 0 { m += $3 } END { printf "%d:%02d", m / 60, m % 60 }'; }

log_day() {
  local day=$1 rows
  rows=$(log_rows "$day" "$day")
  step "$(date -d "$day" '+%A %-d %B')"
  if [[ -z $rows ]]; then
    info "Nothing logged. Start with: dataden log ABC-123 what you work on"
    echo
    return 0
  fi
  awk -F'\t' -v dim="$C_DIM" -v off="$C_OFF" -v acc="$C_ACCENT" '
    function hm(m) { return sprintf("%d:%02d", m / 60, m % 60) }
    { d = $3 >= 0 ? hm($3) : ($3 == -1 ? "?" : "")
      printf "    %s%s%s  %5s  %s%s\n", dim, $2, off, d, $6, ($4 ? "  " acc "(now)" off : "")
      if ($3 > 0) { total += $3; if (!($5 in sum)) order[++n] = $5; sum[$5] += $3 }
      if ($3 == -1) open = 1 }
    END {
      printf "\n    %-5s  %5s\n", "Total", hm(total)
      for (i = 1; i <= n; i++) printf "    %s%-5s  %5s  %s%s\n", dim, "", hm(sum[order[i]]), order[i], off
      if (open) printf "\n    %s? = no end time: add a line \"HH:MM stop\" for that day in the file%s\n", dim, off
    }' <<<"$rows"
  info "${C_DIM}File: $(tilde "$(log_file "$day")")${C_OFF}"
  echo
}

log_week() {
  local last=0 csv=0 arg monday sunday rows
  for arg in "$@"; do
    case $arg in
      last) last=1 ;;
      --csv) csv=1 ;;
      *) die "Usage: dataden log week [last] [--csv]" ;;
    esac
  done
  monday=$(date -d "$(date +%F) -$(($(date +%u) - 1 + last * 7)) days" +%F)
  sunday=$(date -d "$monday +6 days" +%F)
  rows=$(log_rows "$monday" "$sunday")
  if ((csv)); then
    echo "date,task,hours,notes"
    [[ -z $rows ]] || awk -F'\t' '
      function q(s) { gsub(/"/, "\"\"", s); return "\"" s "\"" }
      $3 > 0 { k = $1 SUBSEP $5; if (!(k in m)) { order[++n] = k }
               m[k] += $3; if (index("; " notes[k] "; ", "; " $6 "; ") == 0) notes[k] = notes[k] (notes[k] ? "; " : "") $6 }
      END { for (i = 1; i <= n; i++) { split(order[i], p, SUBSEP)
              printf "%s,%s,%.2f,%s\n", p[1], q(p[2]), int((m[order[i]] + 7) / 15) * 15 / 60, q(notes[order[i]]) } }' <<<"$rows"
    return 0
  fi
  step "Week $(date -d "$monday" +%V): $(date -d "$monday" '+%-d %b') to $(date -d "$sunday" '+%-d %b')  ${C_DIM}(hours, rounded to 15 minutes)${C_OFF}"
  if [[ -z $rows ]]; then
    info "Nothing logged that week."
    echo
    return 0
  fi
  awk -F'\t' -v monday="$monday" -v dim="$C_DIM" -v off="$C_OFF" -v bold="$C_BOLD" '
    function h(m) { return m ? sprintf("%.2f", int((m + 7) / 15) * 15 / 60) : "" }
    function dayno(d,   c, r) { if (d in dn_of) return dn_of[d]; c = "date -d " d " +%u"; c | getline r; close(c); return dn_of[d] = r }
    $3 > 0 { dn = dayno($1); if (!($5 in seen)) { seen[$5] = 1; order[++n] = $5 }
             m[$5, dn] += $3; tot[$5] += $3; col[dn] += $3; all += $3; if (dn > 5) weekend = 1 }
    $3 == -1 { open = 1 }
    END {
      last = weekend ? 7 : 5; split("Mon Tue Wed Thu Fri Sat Sun", name, " ")
      w = 4; for (i = 1; i <= n; i++) if (length(order[i]) > w) w = length(order[i]); if (w > 40) w = 40
      printf "    %s%-*s", bold, w, "Task"; for (d = 1; d <= last; d++) printf " %6s", name[d]; printf " %7s%s\n", "Total", off
      for (i = 1; i <= n; i++) { t = order[i]
        printf "    %-*s", w, substr(t, 1, w); for (d = 1; d <= last; d++) printf " %6s", h(m[t, d]); printf " %7s\n", h(tot[t]) }
      printf "    %s%-*s", bold, w, "Total"; for (d = 1; d <= last; d++) printf " %6s", h(col[d]); printf " %7s%s\n", h(all), off
      if (open) printf "\n    %sSome entries have no end time (see: dataden log yesterday); add a \"HH:MM stop\" line in the file.%s\n", dim, off
    }' <<<"$rows"
  info "${C_DIM}As CSV for Excel: dataden log week$( ((last)) && printf ' last') --csv > week.csv${C_OFF}"
  echo
}
