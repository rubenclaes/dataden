# Company settings for dataden

An example of every file, filled in for a made-up company. To start your own, run
`dataden org new`: it creates the same files with everything commented out. Fill in what applies
(every file is optional), put the folder in a small private repo, and point dataden at it once:

```bash
dataden org use https://github.example.com/team/dataden-org.git
```

or, on a new laptop, during the install:

```bash
curl -fsSL https://raw.githubusercontent.com/rubenclaes/dataden/main/bootstrap.sh | bash -s -- --org https://github.example.com/team/dataden-org.git
```

Settings for several companies in one repo? Give each its own folder and add the folder name
after `#`: `dataden org use https://github.example.com/you/dataden-settings.git#contoso`.

`dataden update` fetches changes, so editing the repo updates everyone; `dataden org` shows what is
in use. Only use a repo your team controls: its Brewfile is run by Homebrew.

| File | What it does |
|---|---|
| `org.conf` | Company name, Atlassian site, GitHub Enterprise host, Pulsar URL, WSL defaults, extra network checks. |
| `certs/*.crt` | Company root certificates, trusted everywhere (like `dataden certs`). |
| `Brewfile` | Extra command-line tools. |
| `apt.txt` | Extra Ubuntu packages, one per line. |
| `vscode-extensions.txt` | Extra VS Code extensions, one per line. |
| `mcp-config.json` | Extra MCP servers for Copilot and Claude Code. |
| `gitleaks.toml` | Extra secret patterns (internal token formats) for the commit check. |
