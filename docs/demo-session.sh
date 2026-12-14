#!/usr/bin/env bash
# The scripted terminal sessions behind the README screenshots: real dataden commands, typed at
# human speed, in the try image (tests/try.sh) with its sample files and fake Pulsar cluster.
#   bash docs/demo-session.sh SCENE    (main, doctor, log, spec-diff, pulsar)
# make-demo.py runs a scene in a pseudo-terminal and renders the final screen.
set -euo pipefail

cd ~/demo
prompt() { printf '\e[38;5;39m%s\e[0m \e[38;5;213m❯\e[0m ' "~${PWD#"$HOME"}"; }
type_cmd() {
  prompt
  sleep 0.3
  local i
  for ((i = 0; i < ${#1}; i++)); do printf '%s' "${1:i:1}"; sleep 0.02; done
  sleep 0.2
  printf '\n'
}
run() { type_cmd "$1"; eval "${2:-$1}" || true; }   # run "shown command" ["command actually run"]
# A week of work log behind the log scene: last week, and this morning.
log_example() {
  local monday i d
  monday=$(date -d "$(date +%F) -$(($(date +%u) + 6)) days" +%F)
  mkdir -p ~/worklog
  for i in 0 1 2 3 4; do
    d=$(date -d "$monday +$i days" +%F)
    printf '%s 08:45 standup\n%s 09:00 ABC-142 payment events spec\n%s 12:00 lunch\n' "$d" "$d" "$d"
    printf '%s 12:45 ABC-139 order contract review\n%s 15:30 mail and planning\n%s 17:00 stop\n' "$d" "$d" "$d"
  done | while read -r line; do echo "$line" >>~/worklog/"${line:0:7}".txt; done
  d=$(date +%F)
  printf '%s 08:45 standup\n%s 09:00 ABC-139 order contract review\n' "$d" "$d" >>~/worklog/"${d:0:7}".txt
}

case ${1:-main} in
  main)       dataden welcome; run "dataden help" ;;
  doctor)     run "dataden doctor" ;;
  spec-diff)  cd specs; run "dataden spec diff orders-v1.asyncapi.yaml orders-v2.asyncapi.yaml" ;;
  pulsar)     run "dataden pulsar topics acme/events"; run "dataden pulsar peek acme/events/customers 1"
              run "dataden pulsar stats acme/events/customers" ;;
  log)        log_example; run "dataden log ABC-142 refund event in the payment spec"; run "dataden log week last" ;;
  *) echo "Unknown scene: $1" >&2; exit 1 ;;
esac
prompt
sleep 0.5
