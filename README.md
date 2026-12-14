# dataden

[![ci](https://github.com/rubenclaes/dataden/actions/workflows/ci.yml/badge.svg)](https://github.com/rubenclaes/dataden/actions/workflows/ci.yml)

**A ready-to-use workstation for technical analysts, on Ubuntu in WSL.**
One install gives you the tools for API contracts, Pulsar, Jira, data and AI, plus one command,
`dataden`, for the everyday work.

![dataden: welcome screen and dataden help](docs/screenshot.png)

## Install

**1. In PowerShell** (skip if you already have Ubuntu on WSL):

```powershell
wsl --install -d Ubuntu-24.04
winget install --id Microsoft.VisualStudioCode --exact --scope user
```

**2. In Ubuntu:**

```bash
curl -fsSL https://raw.githubusercontent.com/rubenclaes/dataden/main/bootstrap.sh | bash
```

It takes about 10 minutes. Then open a new terminal and type `dataden`.

## Your day

### Service desk

```bash
dataden desk                         # your open requests
dataden desk ESD-123                 # one request, with the replies
dataden desk ESD-123 comment "..."   # reply
dataden desk new "summary"           # create a request
```

### Jira

```bash
dataden jira                         # your open work items
dataden jira ABC-123                 # one work item
dataden jira "refund"                # search
```

### Hours, for your time registration

```bash
dataden log ABC-123 review contract  # what you work on now, until your next entry
dataden log 9:15 standup             # forgot? give the start time
dataden log lunch                    # a break
dataden log week                     # hours per task per day (last week: log week last)
```

![dataden log](docs/screenshots/log.png)

### API contracts and Pulsar

```bash
dataden spec check                   # validate the AsyncAPI/OpenAPI files in this folder
dataden spec diff orders.yaml        # does this change break consumers?
dataden pulsar topics acme/orders    # browse Pulsar, read-only
dataden pulsar peek TOPIC 5          # the first 5 messages
```

![dataden spec diff](docs/screenshots/spec-diff.png)

### Documents

```bash
dataden convert spec.docx            # Word, Excel, PowerPoint or PDF to Markdown
dataden share report.csv             # copy to your Windows Downloads
```

The first time, a command asks you to sign in. `dataden login` shows where you're signed in.
`dataden help` lists every command, and Tab completes them.

## When something's wrong

```bash
dataden doctor        # checks everything, connections included, and says what to fix
dataden update        # the latest tools and fixes
dataden report        # a zip for IT, on your Desktop
```

Also: `dataden certs` (company certificates), `dataden clean` (disk space),
`dataden memory` (WSL's memory), `dataden backup` (projects and settings to Documents).

![dataden doctor](docs/screenshots/doctor.png)

## Team settings

Your company's Jira site, service desk, Pulsar URL and extra tools go in one small file,
shared with your team:

```yaml
name: Contoso
atlassian_site: contoso.atlassian.net
service_desk: https://contoso.atlassian.net/servicedesk/customer/portal/1
pulsar_url: https://pulsar.contoso.com:8443
brew: [kcat]
```

```bash
dataden org use <git URL>    # use your team's settings
dataden org new              # or start them
dataden org                  # see what's set
```

- Edit the file and dataden picks it up. New tools install with `dataden update`.
- Several clients? One file per client in one repo, and pick one with `#`:
  `dataden org use https://github.com/you/dataden-settings.git#acme`
- Every setting, explained: [docs/org-example.yml](docs/org-example.yml)
- No passwords or tokens in it: those stay on your laptop (`dataden login`).

## Good to know

- Keep your projects in `~/…`, not on `C:`. It's much faster.
- Your own shell aliases go in `~/.zshrc.local`. Updates never touch it.
- Usage tracking is off in every tool that has it.

<details>
<summary><b>Everything that's installed</b></summary>

- **Data:** DuckDB, SQLite, Python with uv, csvlens, jq, yq
- **APIs:** AsyncAPI CLI, vacuum (OpenAPI), HTTPie
- **Git:** GitHub CLI, lazygit, delta, gitleaks (stops commits that contain secrets)
- **Terminal:** zsh, oh-my-posh, fzf, ripgrep, fd, bat, eza, tldr, btop, zellij, tmux
- **Cloud and development:** Azure CLI, Atlassian CLI, Node, Java 21, Go, kubectl
- **AI:** Claude Code, Copilot CLI, MCP servers for Atlassian and MarkItDown
- **VS Code:** previews for specs, Markdown and Mermaid; Python, Java, Go, SQLite, CSV, GitHub

</details>
