# shellcheck shell=sh
# Environment for every dataden shell: read by ~/.zshrc (dotfiles/zshrc) and by dataden's own
# scripts (lib/common.sh), so the terminal and `dataden update` behave the same. Plain sh: zsh and bash.

# No usage tracking. install.sh (setup_privacy) also writes each tool's own setting, so it holds
# outside the terminal too (VS Code tasks, scripts).
export DO_NOT_TRACK=1 HOMEBREW_NO_ANALYTICS=1 GH_TELEMETRY=false COPILOT_TELEMETRY_DISABLED=true AZURE_CORE_COLLECT_TELEMETRY=false

# Company root certificates (dataden certs): tools with their own certificate list (Node, Python/uv,
# Azure CLI, Homebrew's curl) use Ubuntu's list too. The folder only exists while there are some.
if [ -d /usr/local/share/ca-certificates/dataden ]; then
  export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
  export NODE_EXTRA_CA_CERTS=$SSL_CERT_FILE REQUESTS_CA_BUNDLE=$SSL_CERT_FILE CURL_CA_BUNDLE=$SSL_CERT_FILE
fi

# On WSL, links (sign-ins and such) open in the Windows browser.
if [ -z "${BROWSER:-}" ] && [ -n "${WSL_DISTRO_NAME:-}" ] && command -v wslview >/dev/null 2>&1; then
  export BROWSER=wslview
fi
