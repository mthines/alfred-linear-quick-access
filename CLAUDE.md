# Linear Quick Access - Alfred Workflow

## Overview
Alfred workflow triggered by keyword `l`. Looks up Linear issues by ID and routes the result through `open -a Linear <url>` so URLs land in the **Linear desktop app**, not the browser. Modeled on `alfred-github-quick-access`.

## Architecture

```
linear_workflow.sh - Main script filter entry point (Bash + embedded Python)
commands.json      - Static quick commands (inbox, my issues, projects, ...)
action.sh          - Action router (open_app, open_browser, copy, refresh, open_log)
info.plist         - Alfred workflow configuration
```

### Data Flow
1. Alfred triggers `linear_workflow.sh` with the user query.
2. Script resolves binary paths (`jq`, `curl`) via `find_bin` helper (PATH then common install locations).
3. If a Linear API key is configured AND the relevant cache is stale, a **background fetch** populates teams + viewer + recent assigned issues. Errors and progress go to `$CACHE_DIR/debug.log`.
4. The embedded Python parses the query in priority order:
   - **Issue ID** (`ENG-123`) — fetch via API (if key set) and return an open-in-app item.
   - **Partial ID** (`ENG-`, `ENG-12`) — show the matching team board + recent issues filtered by prefix.
   - **`search <text>`** mode — Linear GraphQL `searchIssues` if API key, otherwise web search URL.
   - **`team [filter]`** mode — list teams with active / backlog / triage modifiers.
   - **Standard mode** — fuzzy-match against `commands.json` entries, team list, and recent issues.
5. Selected item is routed through `action.sh`, which defaults to `open -a Linear <url>` (with detection of the Linear app's install location).

### Caches & Files
All under `~/Library/Caches/com.runningwithcrayons.Alfred/Workflow Data/com.linear.quick-access/`:
- `teams.json` — list of teams from `teams { nodes { id key name description } }` (7-day TTL)
- `viewer.json` — `viewer { id name email displayName }` (7-day TTL)
- `recent_issues.json` — viewer's active assigned issues (10-min TTL, refreshed in background)
- `workspace` — workspace urlKey, auto-detected from `organization { urlKey }`
- `debug.log` — diagnostic log for background fetches

## Action Variables (action.sh)

| Variable | Behaviour |
|---|---|
| (default / `open_app`) | `open -a Linear <url>` — opens the URL in the Linear desktop app |
| `open_browser` | `open <url>` — bypasses Linear, opens in default browser |
| `copy` | `pbcopy` the arg (used for "copy URL" and "copy issue ID") |
| `refresh` | Delete all caches |
| `open_log` | Open the debug log in the user's text editor |

## How to Extend

### Adding a New Quick Command
Edit `commands.json`. Each entry supports `{workspace}` placeholders that get substituted at runtime. Set `variables.action` to invoke a non-default action.

### Adding a New Subcommand
Add a top-level mode in the Python parser (see `search` and `team` blocks as templates). Modes match on `parts_lower[0]`.

### Adding a New Action
Add a `case` in `action.sh` and set `variables.action` on the relevant item.

## Linear URL conventions used

- Issue: `https://linear.app/<workspace>/issue/<TEAM>-<NUMBER>`
- Team board: `https://linear.app/<workspace>/team/<KEY>/{active|backlog|triage|all}`
- Inbox: `https://linear.app/<workspace>/inbox`
- My Issues: `https://linear.app/<workspace>/my-issues`
- Search: `https://linear.app/<workspace>/search?q=<query>`
- Projects / Views / Initiatives / Teams / Settings: `https://linear.app/<workspace>/<page>`

The Linear macOS app intercepts these as universal links, so `open -a Linear <https-url>` puts them into the app.

## Dependencies
- `curl` (system)
- `jq` (auto-detected via `command -v` or common install paths)
- `python3` (system)
- Alfred 5 + Powerpack
- Optional: Linear API key (workflow config) for search + title previews
