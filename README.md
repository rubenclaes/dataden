# dataden

[![ci](https://github.com/rubenclaes/dataden/actions/workflows/ci.yml/badge.svg)](https://github.com/rubenclaes/dataden/actions/workflows/ci.yml)

A cozy den for your data: one command turns Ubuntu on WSL into a ready-to-use setup for technical analysts.

![dataden: welcome screen, spec check and spec diff](docs/screenshot.png)

## Install

In **PowerShell** (skip if you already have Ubuntu on WSL):

```powershell
wsl --install -d Ubuntu-24.04
winget install --id Microsoft.VisualStudioCode --exact --scope user
```

In **Ubuntu** (takes about 10 minutes; add `-s -- --dry-run` after `bash` to preview):

```bash
curl -fsSL https://raw.githubusercontent.com/rubenclaes/dataden/main/bootstrap.sh | bash
```

For your team's settings (Jira site, certificates, extra tools), add `-s -- --org <git URL>`: see [docs/org-example](docs/org-example).

## What's installed

- **Data:** DuckDB, SQLite, Python with uv, `csvlens`, `jq`, `yq`
- **APIs:** AsyncAPI CLI, vacuum (OpenAPI), HTTPie
- **Git:** GitHub CLI, lazygit, delta, gitleaks (stops commits that contain secrets)
- **Terminal:** zsh, oh-my-posh, fzf, ripgrep, fd, bat, eza, tldr, btop, zellij, tmux
- **Cloud and dev:** Azure CLI, Atlassian CLI, Node, Java 21, Go, kubectl
- **AI:** Claude Code, Copilot CLI, MCP servers for Atlassian and MarkItDown
- **VS Code:** previews for specs, Markdown and Mermaid; Python, Java, Go, SQLite, CSV, GitHub

## Commands

| Command | What it does |
|---|---|
| `dataden spec check` | Validate the AsyncAPI/OpenAPI files in this folder. |
| `dataden spec diff FILE` | Does this AsyncAPI change break consumers? |
| `dataden pulsar topics\|peek\|stats` | Browse Pulsar, read-only. |
| `dataden convert FILE` | Word, Excel, PowerPoint or PDF to Markdown. |
| `dataden login` | Sign in to GitHub, Azure, Jira and Pulsar. |
| `dataden jira [KEY-123]` | Your open Jira work items, or one of them. |
| `dataden share FILE` | Copy a file to your Windows Downloads. |
| `dataden update` | Update everything. |
| `dataden doctor` | Check that everything works. |
| `dataden net` | Check your connections; says what to fix. |
| `dataden certs` | Trust your company's certificates (behind a proxy). |
| `dataden clean` | Free disk space (`--compact` gives it back to Windows). |
| `dataden memory [8GB]` | Memory use, and WSL's limit. |
| `dataden backup` | Back up your projects and settings to Documents. |
| `dataden report` | A zip for IT, on your Desktop. |

## In action

**`dataden doctor`**

![dataden doctor](docs/screenshots/doctor.png)

**`dataden spec check`**

![dataden spec check](docs/screenshots/spec-check.png)

**`dataden spec diff`**

![dataden spec diff](docs/screenshots/spec-diff.png)

**`dataden pulsar`**

![dataden pulsar](docs/screenshots/pulsar.png)

**`dataden convert`**

![dataden convert](docs/screenshots/convert.png)

**`dataden net`**

![dataden net](docs/screenshots/net.png)

**`dataden login`**

![dataden login](docs/screenshots/login.png)

**`dataden memory`**

![dataden memory](docs/screenshots/memory.png)

## Good to know

- Keep projects in `~/…`, not on `C:`: it's much faster.
- Your own shell settings go in `~/.zshrc.local`; updates never touch it.
- Usage tracking is off in every tool that has it: Homebrew, GitHub CLI, Copilot, Azure CLI, Go, AsyncAPI, Claude Code, VS Code.
- Something not working? `dataden doctor`, then `dataden net`.
