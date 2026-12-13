# Company settings for dataden

Copy this folder into a small private repo (or a shared folder) and fill in what applies; every
file is optional. Point dataden at it once:

```bash
curl -fsSL https://raw.githubusercontent.com/rubenclaes/dataden/main/bootstrap.sh | bash -s -- --org https://github.example.com/team/dataden-org.git
```

`dataden update` fetches changes, so editing this repo updates everyone. Only point `--org` at a
repo your team controls: its Brewfile is run by Homebrew.

| File | What it does |
|---|---|
| `org.conf` | Company name, Atlassian site, GitHub Enterprise host, Pulsar URL, WSL defaults, extra network checks. |
| `certs/*.crt` | Company root certificates, trusted everywhere (like `dataden certs`). |
| `Brewfile` | Extra command-line tools. |
| `apt.txt` | Extra Ubuntu packages, one per line. |
| `vscode-extensions.txt` | Extra VS Code extensions, one per line. |
| `mcp-config.json` | Extra MCP servers for Copilot and Claude Code. |
| `gitleaks.toml` | Extra secret patterns (internal token formats) for the commit check. |
