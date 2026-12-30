#!/usr/bin/env bash
# Extensions that VS Code refuses in WSL are installed on Windows instead, and only those count when
# they're there. With stand-ins for `code`, PowerShell and the Windows home folder.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export XDG_CONFIG_HOME=$tmp/config XDG_CACHE_HOME=$tmp/cache FAKE=$tmp
mkdir -p "$tmp/bin" "$tmp/cache/dataden" "$tmp/win/.vscode/extensions"
echo '[]' >"$tmp/win/.vscode/extensions/extensions.json"

cat >"$tmp/bin/code" <<'SH'
#!/usr/bin/env bash
touch "$FAKE/wsl"
if [[ $1 == --list-extensions ]]; then cat "$FAKE/wsl"; exit; fi
if [[ $2 == acme.preview ]]; then   # like the real one: refuses, and still exits with 0
  echo "Cannot install the '$2' extension because it is declared to not run in this setup."
else
  echo "$2" >>"$FAKE/wsl"
fi
SH
cat >"$tmp/bin/powershell.exe" <<'SH'
#!/usr/bin/env bash
echo call >>"$FAKE/powershell-calls"
[[ $* == *"--install-extension acme.preview "* && ! -e $FAKE/windows-fails ]] || exit 1
ext=$FAKE/win/.vscode/extensions
mkdir -p "$ext/acme.preview-1.0.0"
echo '{"browser": "./dist/extension.js"}' >"$ext/acme.preview-1.0.0/package.json"
echo '[{"identifier": {"id": "Acme.Preview"}, "relativeLocation": "acme.preview-1.0.0"}]' >"$ext/extensions.json"
SH
chmod +x "$tmp"/bin/*
export PATH="$tmp/bin:$PATH"

DATADEN_HOME="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/common.sh
source "$DATADEN_HOME/lib/common.sh"
windows_home() { echo "$tmp/win"; }
wanted_extensions() { printf '%s\n' acme.linter acme.preview; }
expect() { [[ $2 == "$3" ]] || { echo "$1: expected '$2', got '$3'"; exit 1; }; }

expect 'nothing installed yet' 'acme.linter acme.preview' "$(missing_extensions | paste -sd' ' -)"
install_extension acme.linter
[[ ! -e $tmp/powershell-calls ]] || { echo 'went to Windows for an extension that runs in WSL'; exit 1; }
touch "$tmp/windows-fails"
if install_extension acme.preview; then echo 'a failed Windows install counted as installed'; exit 1; fi
rm "$tmp/windows-fails"
install_extension acme.preview
expect 'both installed' '' "$(missing_extensions)"

# An extension that can run in WSL has to be there, also when Windows has it.
echo '{"main": "./out/extension.js", "browser": "./dist/extension.js"}' >"$tmp/win/.vscode/extensions/acme.preview-1.0.0/package.json"
expect 'runs in WSL too' 'acme.preview' "$(missing_extensions)"
echo 'vscode extensions ok'
