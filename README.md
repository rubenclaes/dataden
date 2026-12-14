# dataden

[![ci](https://github.com/rubenclaes/dataden/actions/workflows/ci.yml/badge.svg)](https://github.com/rubenclaes/dataden/actions/workflows/ci.yml)

One command turns Ubuntu on WSL into a ready-to-use workstation for technical analysts: API contracts
(AsyncAPI, OpenAPI), Pulsar, Jira and the service desk, data tools, the languages behind the
services, and AI assistants.

```bash
dataden desk                  # your open service desk requests, with their status
dataden desk ESD-123          # one request with the replies; reply: dataden desk ESD-123 comment "..."
dataden desk new "summary"    # create one, without opening the portal
dataden jira                  # your open Jira work items
dataden log ABC-123 review    # note what you work on; dataden log week adds up the hours
```

![dataden: welcome screen and dataden help](docs/screenshot.png)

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

Your team already has dataden settings? Add `-s -- --org <git URL>` after `bash`. See [Settings](#settings).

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
| `dataden desk` | Your open service desk requests; `desk all` adds your team's. |
| `dataden desk ESD-123` | One request with its replies; add `comment "..."` to reply. |
| `dataden desk new` | Create a service desk request: pick the type, write the summary. |
| `dataden jira [KEY-123/TEXT]` | Your open Jira work items, one of them, or a search. |
| `dataden log TEXT` | Note what you work on; `log week` adds up the hours. |
| `dataden login` | Sign in to GitHub, Azure, Jira, Pulsar and the service desk. |
| `dataden spec check` | Validate the AsyncAPI/OpenAPI files in this folder. |
| `dataden spec diff FILE` | Does this AsyncAPI change break consumers? |
| `dataden pulsar topics\|peek\|stats` | Browse Pulsar, read-only. |
| `dataden convert FILE` | Word, Excel, PowerPoint or PDF to Markdown. |
| `dataden share FILE` | Copy a file to your Windows Downloads. |
| `dataden update` | Update everything. |
| `dataden doctor` | Check that everything works, connections included; says what to fix. |
| `dataden certs` | Trust your company's certificates (behind a proxy). |
| `dataden clean` | Free disk space (`--compact` gives it back to Windows). |
| `dataden memory [8GB]` | Memory use, and WSL's limit. |
| `dataden backup` | Back up your projects and settings to Documents. |
| `dataden report` | A zip for IT, on your Desktop. |
| `dataden org` | Your team's settings: see them, start them, use them. |

`dataden help` lists everything; Tab completes commands.

## Time registration

```bash
dataden log ABC-123 review the order contract   # starts now, lasts until your next entry
dataden log 9:15 standup                        # forgot? give the start time
dataden log lunch                               # a break (also: stop)
dataden log week last                           # hours per task per day, rounded to 15 minutes
```

A Jira key in the text groups entries into one task; in a repo on a branch like
`feature/ABC-123-refund`, it's added for you. Entries are plain lines in
`~/worklog/2026-12.txt` (one file per month): edit them to fix a mistake. `--csv` gives the week
for Excel.

## Settings

**Just for you:** your shell aliases go in `~/.zshrc.local` (updates never touch it). Sign-ins and
the Pulsar connection: `dataden login`. WSL's memory limit: `dataden memory 8GB`.

**For your team:** the Jira site, Pulsar URL, extra tools and VS Code extensions, AI (MCP) servers
and company certificates, set once for everyone in one small file per company:

```yaml
name: Contoso
atlassian_site: contoso.atlassian.net
service_desk: https://contoso.atlassian.net/servicedesk/customer/portal/1
pulsar_url: https://pulsar.contoso.com:8443
brew: [kcat]
vscode_extensions: [hediet.vscode-drawio]
```

```bash
dataden org use <git URL>    # your team has settings: use them
dataden org new              # or start them, in ~/dataden-settings
dataden org                  # see what is set, and where to change it
```

To change something, edit the file: dataden picks it up right away, and `dataden update` installs
new tools and extensions. Shared through a private git repo, a change reaches everyone with their
next update. Working for several clients? Keep one file per
client in that repo (`acme.yml`, `contoso.yml`) and pick one with `#`:
`dataden org use https://github.com/you/dataden-settings.git#acme`.
Every setting, explained: [docs/org-example.yml](docs/org-example.yml).

## In action

**`dataden doctor`**: everything checked, connections included, with what to fix

![dataden doctor](docs/screenshots/doctor.png)

**`dataden log`**: what you worked on, as hours per task for your time registration

![dataden log](docs/screenshots/log.png)

**`dataden spec diff`**: does this AsyncAPI change break consumers?

![dataden spec diff](docs/screenshots/spec-diff.png)

**`dataden pulsar`**: topics, messages and backlog, read-only

![dataden pulsar](docs/screenshots/pulsar.png)

## Good to know

- Keep projects in `~/…`, not on `C:`: it's much faster.
- Usage tracking is off in every tool that has it: Homebrew, GitHub CLI, Copilot, Azure CLI, Go, AsyncAPI, Claude Code, VS Code.
- Something not working? `dataden doctor` says what to fix; `dataden report` makes a zip for IT.
