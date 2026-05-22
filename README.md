# Linear Quick Access for Alfred

A keyboard-driven Alfred workflow for jumping into Linear issues — opens the **Linear desktop app** (not the browser), so you stay in flow.

## Features

- **Issue ID lookup** — `l ENG-123` finds the issue and Enter opens it in the Linear desktop app
- **Title preview** — when an API key is configured, the issue title and state appear in the result
- **My issues / inbox / projects / views / cycle / new** — one-keystroke jumps to the corresponding Linear pages
- **Team boards** — `l team eng` shows active issues for the team; Cmd opens backlog, Alt opens triage
- **Search** — `l search login redirect` searches Linear (via API if configured, otherwise the web search page)
- **Recent issues** — your active assigned issues are cached and listed when you type `l`
- **Caches** — teams, viewer and your active issues are cached for fast results

## Requirements

- [Alfred 5](https://www.alfredapp.com/) with Powerpack
- [Linear desktop app](https://linear.app/download) installed (otherwise URLs open in your browser)
- `jq` and `curl` (both standard on macOS; install jq via `brew install jq` if missing)

## Installation

1. Download the latest `.alfredworkflow` from [Releases](https://github.com/mthines/alfred-linear-quick-access/releases) and double-click to install
2. Open the workflow configuration in Alfred and fill in:
   - **Linear Workspace** — your workspace slug (the `dash0` in `linear.app/dash0/...`). Required unless you also set an API key, in which case it's auto-detected.
   - **Linear API Key** — *optional*. Create one at <https://linear.app/settings/api>. Enables full-text issue search and title previews.

## Usage

### Issue lookup (the headline feature)

| Query | Action |
|---|---|
| `l ENG-123` | Open issue ENG-123 in the Linear desktop app |
| `l eng-` | Show the ENG team board + recently viewed ENG issues |
| `l eng-12` | Show ENG issues whose number starts with `12` |

### Quick commands

| Query | Action |
|---|---|
| `l` | Show all quick commands + your recent assigned issues |
| `l my` | Open "My Issues" |
| `l inbox` | Open inbox / notifications |
| `l projects` | Open projects |
| `l initiatives` | Open initiatives |
| `l views` | Open saved views |
| `l cycle` | Open the active cycle |
| `l new` | Create a new issue |
| `l settings` | Open Linear settings |
| `l refresh` | Clear caches and refetch |

### Team boards

| Query | Action |
|---|---|
| `l team` | List all teams |
| `l team eng` | Open the ENG active board |
| `l team eng` + Cmd | Open the ENG backlog |
| `l team eng` + Alt | Open the ENG triage queue |
| `l <fuzzy>` | Teams with names matching the fuzzy query also appear in the standard list |

### Search

| Query | Action |
|---|---|
| `l search login bug` | Search issues by free text (uses API if configured; otherwise opens Linear web search) |
| `l s login bug` | Same — `s` is an alias for `search` |

### Modifier keys on issue items

| Modifier | Action |
|---|---|
| **Enter** | Open in Linear desktop app |
| **Cmd+Enter** | Open in browser instead |
| **Alt+Enter** | Copy URL to clipboard |
| **Ctrl+Enter** | Copy issue ID to clipboard |

## How it works

```
Alfred → linear_workflow.sh (Script Filter) → action.sh (open via Linear app)
```

- `linear_workflow.sh` parses the query, hits the cached data, and outputs Alfred JSON.
- `action.sh` runs `open -a Linear <url>` so Linear's universal-link handler picks the URL up and opens it in the desktop app. If Linear isn't installed, it falls back to `open <url>` (browser).
- Caches live in `~/Library/Caches/com.runningwithcrayons.Alfred/Workflow Data/com.linear.quick-access/`.

## Caching

- **Teams** — 7 days
- **Viewer** (your user record) — 7 days
- **Recent issues** (your active assigned issues) — 10 minutes, refreshed in the background
- Run `l refresh` to clear everything immediately.

## Extending

Add quick commands by editing `commands.json`:

```json
{
  "uid": "linear-custom-view",
  "title": "My Custom View",
  "subtitle": "Open my favourite filter",
  "arg": "https://linear.app/{workspace}/view/abc-123",
  "match": "custom view favourite"
}
```

`{workspace}` is substituted at runtime.

## Troubleshooting

If issue IDs aren't opening in the Linear app:

1. Confirm the Linear desktop app is installed: `ls /Applications/Linear.app`
2. Confirm Linear is registered as a universal-link handler — open any `linear.app` URL in Safari; it should prompt to open in Linear (or open directly).
3. Check the debug log: type `l debug` in Alfred → "View Debug Log".
4. If results show "Set your workspace slug…" — open the workflow config in Alfred and fill in the **Linear Workspace** field.

## License

MIT — see [LICENSE](LICENSE).
