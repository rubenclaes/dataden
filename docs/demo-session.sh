#!/usr/bin/env bash
# The scripted terminal sessions behind the README screenshots: real dataden commands, typed at
# human speed, in the try image (tests/try.sh) with its sample files and fake Pulsar cluster.
#   bash docs/demo-session.sh SCENE    (main, doctor, org, spec-check, spec-diff, pulsar, convert, login, memory)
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
# The example company settings in use, as `dataden org use` leaves them (without installing anything).
org_example() {
  local state="${XDG_CONFIG_HOME:-$HOME/.config}/dataden"
  mkdir -p "$state" && rm -rf "$state/org" && cp -a ~/dataden/docs/org-example "$state/org"
  echo https://github.contoso.com/analysts/dataden-org.git >"$state/org-source"
}

case ${1:-main} in
  main)       dataden welcome; run "dataden help" ;;
  doctor)     run "dataden doctor" ;;
  spec-check) cd specs; run "dataden spec check" ;;
  spec-diff)  cd specs; run "dataden spec diff orders-v1.asyncapi.yaml orders-v2.asyncapi.yaml" ;;
  pulsar)     run "dataden pulsar topics acme/events"; run "dataden pulsar peek acme/events/customers 1"
              run "dataden pulsar stats acme/events/customers" ;;
  convert)    run "dataden convert sales.xlsx"; run "head -n 6 sales.md" ;;
  org)        org_example; run "dataden org" ;;
  login)      run "dataden login" "dataden login </dev/null" ;;   # status only, no sign-in questions
  memory)     run "dataden memory" ;;
  *) echo "Unknown scene: $1" >&2; exit 1 ;;
esac
prompt
sleep 0.5
