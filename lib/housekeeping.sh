# shellcheck shell=bash
# dataden clean | memory | backup | report: keep Ubuntu on WSL tidy, and get help when something's off.

human_bytes() { numfmt --to=iec --suffix=B --format='%.1f' "$1" 2>/dev/null || printf '%s B' "$1"; }
disk_used() { df -B1 --output=used / | tail -n 1 | tr -d ' '; }

# --- clean ----------------------------------------------------------------------

cmd_clean() {
  local compact=0
  case ${1:-} in
    "") ;;
    --compact) compact=1 ;;
    *) die "Usage: dataden clean [--compact]" ;;
  esac
  step "Cleaning up Ubuntu"
  sudo -v || die "Cleaning needs your Linux password."
  local before after freed
  before=$(disk_used)
  if have brew; then
    run_quiet --soft "Removing old Homebrew versions and downloads" brew cleanup --prune=all -s || true
    run_quiet --soft "Removing Homebrew packages nothing needs" brew autoremove || true
  fi
  run_quiet --soft "Removing Ubuntu packages nothing needs" sudo DEBIAN_FRONTEND=noninteractive apt-get autoremove -y || true
  run_quiet --soft "Emptying Ubuntu's download cache" sudo apt-get clean || true
  if have uv; then run_quiet --soft "Pruning the Python (uv) cache" uv cache prune || true; fi
  if have npm; then run_quiet --soft "Emptying the npm cache" npm cache clean --force || true; fi
  if have pnpm; then run_quiet --soft "Pruning the pnpm store" pnpm store prune || true; fi
  if have go; then run_quiet --soft "Emptying the Go build cache" go clean -cache || true; fi
  if [[ -d /run/systemd/system ]]; then
    run_quiet --soft "Trimming system logs to the last 7 days" sudo journalctl --vacuum-time=7d || true
  fi
  rm -rf "$HOME/.local/share/Trash"
  after=$(disk_used)
  freed=$((before > after ? before - after : 0))
  ok "Freed $(human_bytes "$freed") inside Ubuntu ($(df -h --output=avail / | tail -n 1 | tr -d ' ') free)"
  if ((compact)); then
    clean_compact
  elif is_wsl; then
    info "Windows only gets space back after Ubuntu's disk is compacted: dataden clean --compact"
  fi
}

clean_compact() {
  local answer
  is_wsl || die "Compacting is only for WSL."
  run_quiet --soft "Marking free space for Windows (fstrim)" sudo fstrim -a || true
  cat <<INFO

    Next, Windows asks for administrator rights to compact Ubuntu's disk (diskpart).
    ${C_BOLD}All Ubuntu windows close while it runs${C_OFF}; a window shows the result. Then open Ubuntu again.
INFO
  read -rp "    Continue? [y/N] " answer
  [[ $answer == [yY]* ]] || { info "Cancelled."; return 0; }
  run_windows_script compact-disk.ps1 -Distro "$WSL_DISTRO_NAME" ||
    warn "Couldn't start the compaction. No administrator rights? Ask IT to run it, or use: wsl --manage $WSL_DISTRO_NAME --set-sparse true"
}

# --- memory -----------------------------------------------------------------------

wslconfig_path() {
  if [[ -n ${DATADEN_WSLCONFIG:-} ]]; then printf '%s' "$DATADEN_WSLCONFIG"; return; fi
  local w
  w=$(windows_home)
  if [[ -n $w ]]; then printf '%s/.wslconfig' "$w"; fi
}

# wslconfig_get FILE KEY -> value of KEY in [wsl2], ignoring comments
wslconfig_get() {
  [[ -f $1 ]] || return 0
  tr -d '\r' <"$1" | awk -v key="$2" '
    /^[[:space:]]*\[/ { sec = ($0 ~ /^[[:space:]]*\[wsl2\]/); next }
    sec && $0 ~ "^[[:space:]]*" key "[[:space:]]*=" { sub(/^[^=]*=[[:space:]]*/, ""); sub(/[[:space:]]*(#.*)?$/, ""); print; exit }'
}

# wslconfig_set FILE KEY VALUE: sets KEY in [wsl2] (an empty VALUE comments it out). Keeps everything
# else, including comments and Windows line endings.
wslconfig_set() {
  local file=$1 key=$2 val=$3 crlf=0 new
  if [[ -f $file ]] && grep -q $'\r' "$file"; then crlf=1; fi
  new=$( { [[ -f $file ]] && tr -d '\r' <"$file"; } | awk -v key="$key" -v val="$val" '
    function put() { if (!done && val != "") { print key "=" val; done = 1 } }
    /^[[:space:]]*\[/ { if (sec) put(); sec = ($0 ~ /^[[:space:]]*\[wsl2\]/); print; next }
    sec && $0 ~ "^[[:space:]]*#?[[:space:]]*" key "[[:space:]]*=" {
      if (!done && val != "") { put() } else if ($0 !~ /^[[:space:]]*#/) { print "# " $0 } else { print }
      next
    }
    { print }
    END { if (sec) put(); else if (!done && val != "") { if (NR) print ""; print "[wsl2]"; put() } }')
  if ((crlf)); then new=$(sed 's/$/\r/' <<<"$new"); fi
  printf '%s\n' "$new" >"$file"
}

cmd_memory() {
  local conf
  conf=$(wslconfig_path)
  case ${1:-} in
    "") memory_show "$conf" ;;
    free)
      sync
      sudo sh -c 'echo 3 >/proc/sys/vm/drop_caches' || die "Needs your Linux password."
      ok "Dropped Linux file caches: WSL hands that memory back to Windows" ;;
    default|[0-9]*[GgMm][Bb]|[0-9]*[GgMm])
      [[ -n $conf ]] || die "Only in WSL: the limit lives in Windows' %USERPROFILE%\\.wslconfig."
      if [[ $1 == default ]]; then
        wslconfig_set "$conf" memory ""
        ok "Memory limit back to WSL's default (half of Windows' memory)"
      else
        local v=${1^^}
        [[ $v == *B ]] || v+=B
        wslconfig_set "$conf" memory "$v"
        ok "WSL may now use up to $v"
      fi
      info "Applies after a restart of WSL: in PowerShell run  wsl --shutdown  (closes all Ubuntu windows)." ;;
    help|-h|--help) memory_usage ;;
    *) memory_usage; die "Unknown option: $1" ;;
  esac
}

memory_usage() {
  cat <<EOF
dataden memory: how much memory Ubuntu uses, and WSL's limit

  dataden memory           show usage, the biggest programs and the limit
  dataden memory 8GB       let WSL use at most 8 GB (leaves more for Windows and Teams)
  dataden memory default   back to WSL's default (half of Windows' memory)
  dataden memory free      hand cached memory back to Windows now
EOF
}

memory_show() {
  local conf=$1 total used limit
  read -r total used < <(free -b | awk '/^Mem:/ { print $2, $3 }')
  step "Memory"
  info "Ubuntu uses $(human_bytes "$used") of $(human_bytes "$total")"
  info "${C_DIM}Biggest programs:${C_OFF}"
  ps -eo rss=,comm= --sort=-rss | head -n 5 | while read -r rss comm; do
    printf '      %10s  %s\n' "$(human_bytes $((rss * 1024)))" "$comm"
  done
  if [[ -n $conf ]]; then
    limit=$(wslconfig_get "$conf" memory)
    [[ -n $limit ]] || limit="default (half of Windows' memory)"
    info "WSL limit: $limit   ${C_DIM}($(display_path "$conf"))${C_OFF}"
  fi
  echo
  info "${C_DIM}Set a limit: dataden memory 8GB · give memory back now: dataden memory free${C_OFF}"
  echo
}

# --- backup -------------------------------------------------------------------------

# Re-downloadable or private: never in a backup.
BACKUP_EXCLUDES=(
  ./.cache ./.local/share/Trash ./.oh-my-zsh ./.vscode-server ./.npm ./.local/share/pnpm ./go/pkg
  ./.m2/repository ./.cargo/registry ./dataden ./dataden-backups ./snap
  node_modules .venv __pycache__
  ./.config/dataden/pulsar.env ./.config/gh/hosts.yml ./.azure ./.copilot ./.claude ./.claude.json ./.acli
  ./.config/acli ./.ssh ./.gnupg ./.git-credentials ./.netrc ./.docker/config.json ./.npmrc ./.pypirc .env
)

cmd_backup() {
  case ${1:-} in
    "") ;;
    --full) backup_full; return ;;
    *) die "Usage: dataden backup [--full]" ;;
  esac
  local dir file rc=0
  dir=$(windows_folder MyDocuments)
  dir=${dir:+$dir/dataden-backups}
  dir=${dir:-$HOME/dataden-backups}
  mkdir -p "$dir"
  file="$dir/dataden-backup-$(date +%Y-%m-%d-%H%M).tar.gz"
  step "Backing up your home folder"
  run_quiet --soft "Packing your projects and settings (no caches, no passwords)" \
    tar -czf "$file" --warning=no-file-changed --ignore-failed-read "${BACKUP_EXCLUDES[@]/#/--exclude=}" -C "$HOME" . || rc=$?
  if ((rc > 1)); then   # 1 = a file changed while reading: the backup is still fine
    rm -f "$file"
    fail "Backup failed. Last lines:"; tail -n 5 "$LAST_OUTPUT" | sed 's/^/      /'
    return 1
  fi
  ok "Saved $(du -h "$file" | cut -f1) to $(display_path "$file")"
  # Keep the 5 newest.
  find "$dir" -maxdepth 1 -name 'dataden-backup-*.tar.gz' -printf '%T@ %p\n' | sort -rn | tail -n +6 | cut -d' ' -f2- |
    while IFS= read -r old; do rm -f "$old"; done
  info "${C_DIM}Not included: caches, ~/dataden (comes back with the install), and passwords, tokens and SSH keys.${C_OFF}"
  info "${C_DIM}Restore on a new laptop, after installing dataden:  tar -xzf FILE -C ~   then: dataden login${C_OFF}"
}

backup_full() {
  is_wsl || die "A full backup exports the whole WSL distribution, so it's only for WSL."
  local dir
  dir=$(windows_folder MyDocuments)
  dir=${dir:+$(wslpath -w "$dir")\\dataden-backups}
  step "Full backup: all of Ubuntu as one file"
  info "Ubuntu has to be stopped for this, so run it in PowerShell (closes all Ubuntu windows):"
  echo
  printf '      %swsl --shutdown%s\n' "$C_ACCENT" "$C_OFF"
  printf '      %smkdir "%s" -Force; wsl --export %s "%s\\%s-%s.tar"%s\n' "$C_ACCENT" "$dir" "$WSL_DISTRO_NAME" "$dir" \
    "$WSL_DISTRO_NAME" "$(date +%Y-%m-%d)" "$C_OFF"
  echo
  info "${C_DIM}Restore on any Windows machine:  wsl --import $WSL_DISTRO_NAME C:\\WSL\\$WSL_DISTRO_NAME FILE.tar${C_OFF}"
}

# --- report ---------------------------------------------------------------------------

# Masks things that look like secrets in a log.
scrub() {
  sed -E -e 's/((token|password|passwd|secret|bearer|authorization|api[_-]?key)[^=: ]*[=: ]+)[^ "]+/\1***/Ig' \
         -e 's/(gh[opsu]_|github_pat_)[A-Za-z0-9_]+/\1***/g'
}

cmd_report() {
  have zip || die "zip is missing. Run: dataden update"
  local dir tmp file self=$DATADEN_HOME/bin/dataden
  dir=$(windows_folder Desktop)
  dir=${dir:-$PWD}
  file="$dir/dataden-report-$(date +%Y-%m-%d-%H%M).zip"
  tmp=$(mktemp -d)
  step "Collecting a support report"
  run_quiet --soft "Running the health check, connections included" "$self" doctor || true
  cp "$LAST_OUTPUT" "$tmp/doctor.txt"
  {
    echo "== dataden";  "$self" version; git -C "$DATADEN_HOME" log --format='%h %as %s' -5
    echo; echo "== system"; date; uname -a; grep PRETTY_NAME /etc/os-release
    if is_wsl; then echo "WSL distro: ${WSL_DISTRO_NAME:-?}"; WSL_UTF8=1 wsl.exe --version 2>/dev/null | tr -d '\r\0'; fi
    echo; echo "== disk and memory"; df -h / "$HOME"; free -h
    echo; echo "== Homebrew"; brew list --versions 2>/dev/null
    if have code; then echo; echo "== VS Code extensions"; code --list-extensions --show-versions 2>/dev/null; fi
  } >"$tmp/versions.txt" 2>&1
  if [[ -f $LOG_FILE ]]; then scrub <"$LOG_FILE" >"$tmp/last-install.log"; fi
  local conf
  conf=$(wslconfig_path)
  if [[ -n $conf && -f $conf ]]; then tr -d '\r' <"$conf" >"$tmp/wslconfig.txt"; fi
  (cd "$tmp" && zip -qr "$file" .)
  rm -rf "$tmp"
  ok "Saved $(display_path "$file")"
  info "${C_DIM}Attach it when you ask IT or a colleague for help. It holds the health and network checks,${C_OFF}"
  info "${C_DIM}versions and the last install log (passwords and tokens masked); nothing from your projects.${C_OFF}"
}
