# Turns work log lines ("2026-12-14 09:30 ABC-123 review the order contract") into one row per entry:
#   date <TAB> start <TAB> minutes <TAB> running <TAB> task <TAB> text
# An entry lasts until the next one on the same day. The last one of today runs until now; the last
# one of an earlier day has no end (minutes -1). Stop words (stop, pause, break, lunch, done) end the
# entry before them and count for nothing (minutes -2). The task is the first Jira key in the text,
# else the text itself. Input: sorted lines; variables today (YYYY-MM-DD) and now (minutes since 0:00).
$1 ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && $2 ~ /^[0-9][0-9]?:[0-9][0-9]$/ {
  split($2, hm, ":")
  text = $0
  sub(/^[^ \t]+[ \t]+[^ \t]+[ \t]*/, "", text)
  n++; day[n] = $1; at[n] = sprintf("%02d:%02d", hm[1], hm[2]); min[n] = hm[1] * 60 + hm[2]; what[n] = text
}
END {
  for (i = 1; i <= n; i++) {
    running = 0
    if (i < n && day[i + 1] == day[i]) minutes = min[i + 1] - min[i]
    else if (day[i] == today) { minutes = now - min[i]; running = 1 }
    else minutes = "none"
    if (minutes == "none") minutes = -1
    else if (minutes < 0) minutes = 0   # logged ahead of the clock
    if (tolower(what[i]) ~ /^(stop|pause|break|lunch|done)$/) { minutes = -2; running = 0 }
    task = what[i]
    if (match(what[i], /[A-Z][A-Z0-9]+-[0-9]+/)) task = substr(what[i], RSTART, RLENGTH)
    printf "%s\t%s\t%d\t%d\t%s\t%s\n", day[i], at[i], minutes, running, task, what[i]
  }
}
