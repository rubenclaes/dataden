#!/usr/bin/env bash
# Runs inside a clean ubuntu:24.04 container (as root) to prove a fresh install works.
# Used by .github/workflows/fresh-install.yml:  docker run --rm -v "$PWD:/src:ro" ubuntu:24.04 bash /src/tests/container-test.sh
set -euxo pipefail

apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq sudo curl ca-certificates lsb-release git >/dev/null

# A normal user with sudo, like a fresh WSL install.
useradd -m -s /bin/bash analyst
echo 'analyst ALL=(ALL) NOPASSWD:ALL' >/etc/sudoers.d/analyst

# Install exactly like the README's one-liner, but from this checkout instead of GitHub.
su - analyst -c 'git config --global --add safe.directory "*"'   # /src belongs to another user
su - analyst -c 'DATADEN_REPO=/src DATADEN_GIT_NAME="CI Test" DATADEN_GIT_EMAIL=ci@example.invalid bash /src/bootstrap.sh --yes </dev/null'

su - analyst -c 'bash ~/dataden/tests/as-user.sh'
