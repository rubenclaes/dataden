# shellcheck shell=bash
# The dataden logo. `show_logo` animates it (about a second) on a real terminal: a diagonal
# colour wipe, a light sweep across the letters, a growing sparkline and a typed tagline.
# Any key skips to the end (the key isn't swallowed, so typeahead still reaches your shell).
# DATADEN_LOGO=static draws the finished logo without animation. Plain text for NO_COLOR,
# TERM=dumb or narrow terminals; nothing at all when not on a terminal.
# `show_welcome` adds a greeting and a tip of the day (first terminal of the day, see zshrc).

# shellcheck disable=SC1003  # the backslashes are part of the drawing
LOGO_LINES=(
  ' ___       _        ___'
  '|   \ __ _| |_ __ _|   \ ___ _ _'
  '| |) / _` |  _/ _` | |) / -_) '"'"' \'
  '|___/\__,_|\__\__,_|___/\___|_||_|'
)
LOGO_PALETTE=(51 45 39 33 63 99 135 171 207 213)          # cyan -> blue -> purple -> pink (256-colour)
LOGO_BARS=(▁ ▂ ▃ ▄ ▅ ▆ ▇ █)
LOGO_SPARK=(2 3 5 4 6 7 5 7 8 6)                           # bar heights (1-8) of the little chart
LOGO_SPARK_COLORS=(45 39 33 63 99 135 141 177 213 219)
LOGO_TAGLINE='the toolkit for technical analysts'
LOGO_WIDTH=0
for _l in "${LOGO_LINES[@]}"; do if ((${#_l} > LOGO_WIDTH)); then LOGO_WIDTH=${#_l}; fi; done
unset _l
LOGO_SPAN=$((LOGO_WIDTH + 2 * ${#LOGO_LINES[@]}))          # number of diagonals: col + 2*row

# "command|what it does": one is shown under the welcome logo.
LOGO_TIPS=(
  'dataden desk|your open service desk requests; dataden desk new creates one'
  'dataden log ABC-123 ...|note what you work on; dataden log week adds up the hours'
  'csv sales.csv|scroll through a big CSV, with the header row kept in view'
  'duckdb -c "FROM '"'"'sales.csv'"'"'"|SQL straight on a CSV, Parquet or JSON file'
  'gh pr list|pull requests of this repo (gh auth login first)'
  'lazygit|stage, commit and branch with a friendly git screen'
  'Ctrl-R|fuzzy-search everything you typed before'
  'Ctrl-T|fuzzy-find a file and paste its path'
  'rg customer_id|search every file in this folder, fast'
  'jq . file.json|pretty-print JSON (yq does the same for YAML)'
  'http GET example.com/items|friendly HTTP requests, with colours'
  'uv venv|an isolated Python environment for this project'
  'dataden spec check|validate every AsyncAPI/OpenAPI file in this folder'
  'dataden spec diff FILE|see whether a spec change breaks consumers'
  'dataden pulsar peek TOPIC|look at the first messages of a topic, read-only'
  'open .|open this folder in Windows Explorer'
  '... | clip|copy command output to the Windows clipboard'
  'code .|open this folder in VS Code'
  'lt|show this folder as a tree'
  'tldr tar|practical examples for any command'
  'btop|see what is using CPU, memory, disk and network'
  'zellij|split the terminal into panes and tabs (keys shown at the bottom)'
  'copilot|ask GitHub Copilot to explain, fix or build something here'
)

_logo_skip=0
_logo_wait() {                            # sleep $1 seconds unless a key was pressed
  if [[ $_logo_skip -eq 1 ]]; then return 0; fi
  if read -r -t 0 2>/dev/null; then _logo_skip=1; return 0; fi
  sleep "$1"
}

# _logo_frame REVEAL SHINE: draw the logo. Characters on diagonals past REVEAL stay hidden;
# those close to SHINE light up white. Colours follow the diagonal, so the gradient slants.
_logo_frame() {
  local reveal=$1 shine=$2 row col line ch d c last out np=${#LOGO_PALETTE[@]}
  for ((row = 0; row < ${#LOGO_LINES[@]}; row++)); do
    line=${LOGO_LINES[row]} out='' last=''
    for ((col = 0; col < ${#line}; col++)); do
      d=$((col + 2 * row))
      ((d <= reveal)) || break
      ch=${line:col:1}
      if [[ $ch == ' ' ]]; then out+=' '; continue; fi
      if ((d - shine <= 1 && shine - d <= 1)); then c=231
      elif ((d - shine <= 3 && shine - d <= 3)); then c=159
      else c=${LOGO_PALETTE[d * np / LOGO_SPAN]}; fi
      if [[ $c != "$last" ]]; then out+=$'\e[38;5;'"${c}m"; last=$c; fi
      out+=$ch
    done
    printf '\r\e[K  \e[1m%s\e[0m\n' "$out"
  done
}

_logo_spark() {                           # print the sparkline with bars capped at height $1
  local cap=$1 h out='' i=0
  for h in "${LOGO_SPARK[@]}"; do
    if ((h > cap)); then h=$cap; fi
    out+="\e[38;5;${LOGO_SPARK_COLORS[i]}m${LOGO_BARS[h - 1]}"
    i=$((i + 1))
  done
  printf '%b\e[0m' "$out"
}

_logo_tagline() {                         # sparkline + the first $1 characters of the tagline
  printf '\r\e[K  '; _logo_spark "${2:-8}"
  printf '  \e[38;5;250m%s\e[0m' "${LOGO_TAGLINE:0:$1}"
}

_logo_plain() {
  local line
  for line in "${LOGO_LINES[@]}"; do printf '  %s\n' "$line"; done
  printf '  %s\n\n' "$LOGO_TAGLINE"
}

show_logo() {
  [[ -t 1 ]] || return 0
  if [[ -n ${NO_COLOR:-} || ${TERM:-dumb} == dumb || ${COLUMNS:-$(tput cols 2>/dev/null || echo 80)} -lt 40 ]]; then
    _logo_plain
    return 0
  fi
  if [[ ${DATADEN_LOGO:-} == static ]]; then
    _logo_frame "$LOGO_SPAN" -99
    _logo_tagline ${#LOGO_TAGLINE}; printf '\n\n'
    return 0
  fi

  local n=${#LOGO_LINES[@]} pos i stty_saved=''
  # Let keypresses be seen without Enter (and without echo) while animating; restore after.
  if [[ -t 0 ]]; then stty_saved=$(stty -g 2>/dev/null) && stty -icanon -echo min 0 2>/dev/null; fi
  _logo_restore() {
    printf '\e[0m\e[?25h'                              # reset colour, show cursor
    if [[ -n $stty_saved ]]; then stty "$stty_saved" 2>/dev/null; fi
  }
  trap '_logo_restore; trap - INT; kill -INT $$' INT   # Ctrl-C mid-animation leaves the terminal usable
  printf '\e[?25l'                                      # hide cursor
  _logo_skip=0

  # 1. Diagonal colour wipe.
  for ((i = 0; i < n; i++)); do printf '\n'; done
  for ((pos = 0; pos <= LOGO_SPAN; pos += 3)); do
    if [[ $_logo_skip -eq 1 ]]; then pos=$LOGO_SPAN; fi
    printf '\e[%dA' "$n"; _logo_frame "$pos" -99
    _logo_wait 0.012
  done
  # 2. A light sweeps across the letters, then they settle.
  for ((pos = -4; pos <= LOGO_SPAN + 4; pos += 2)); do
    if [[ $_logo_skip -eq 1 ]]; then break; fi
    printf '\e[%dA' "$n"; _logo_frame "$LOGO_SPAN" "$pos"
    _logo_wait 0.01
  done
  printf '\e[%dA' "$n"; _logo_frame "$LOGO_SPAN" -99

  # 3. Sparkline grows, 4. tagline types in.
  for ((i = 1; i <= 8; i++)); do
    if [[ $_logo_skip -eq 1 ]]; then i=8; fi
    _logo_tagline 0 "$i"
    _logo_wait 0.035
  done
  for ((i = 1; i <= ${#LOGO_TAGLINE}; i += 2)); do
    if [[ $_logo_skip -eq 1 ]]; then break; fi
    _logo_tagline "$i"
    _logo_wait 0.012
  done
  _logo_tagline ${#LOGO_TAGLINE}; printf '\n\n'

  _logo_restore
  trap - INT
}

# Logo, then "Good morning, Ruben · Thursday 11 December" and a tip of the day.
show_welcome() {
  [[ -t 1 ]] || return 0
  show_logo
  local hour name greeting tip
  hour=$(date +%H)
  hour=$((10#$hour))
  name=$(git config --global user.name 2>/dev/null || true)
  name=${name%% *}
  name=${name:-${USER:-}}
  if ((hour < 5)); then greeting='Burning the midnight oil'
  elif ((hour < 12)); then greeting='Good morning'
  elif ((hour < 18)); then greeting='Good afternoon'
  else greeting='Good evening'; fi
  if [[ -n $name ]]; then greeting+=", $name"; fi
  tip=${LOGO_TIPS[RANDOM % ${#LOGO_TIPS[@]}]}
  printf '  %s%s%s %s· %s%s\n' "$C_BOLD" "$greeting" "$C_OFF" "$C_DIM" "$(date '+%A %-d %B')" "$C_OFF"
  printf '  %stip%s %s%s%s  %s%s%s\n\n' "$C_PINK" "$C_OFF" "$C_ACCENT" "${tip%|*}" "$C_OFF" "$C_DIM" "${tip##*|}" "$C_OFF"
}
