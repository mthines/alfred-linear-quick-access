#!/bin/bash

# Linear Alfred Workflow
# Commands are loaded from commands.json - add new commands there
# Teams / viewer / recent issues are fetched from the Linear API (when an API key
# is configured) and cached locally so issue lookups are instant.

WORKFLOW_DIR="$(cd "$(dirname "$0")" && pwd)"
CACHE_DIR="${alfred_workflow_cache:-${HOME}/Library/Caches/com.runningwithcrayons.Alfred/Workflow Data/com.linear.quick-access}"
COMMANDS_FILE="$WORKFLOW_DIR/commands.json"
TEAMS_FILE="$CACHE_DIR/teams.json"
VIEWER_FILE="$CACHE_DIR/viewer.json"
RECENT_FILE="$CACHE_DIR/recent_issues.json"
WORKSPACE_FILE="$CACHE_DIR/workspace"
DEBUG_LOG="$CACHE_DIR/debug.log"
CACHE_TTL=604800       # 1 week for teams / viewer / workspace
RECENT_TTL=600         # 10 minutes for recent issues

mkdir -p "$CACHE_DIR"

# Find jq binary — try PATH, then common install locations
find_bin() {
    local name="$1"
    local found
    found=$(command -v "$name" 2>/dev/null) && [ -n "$found" ] && { printf '%s' "$found"; return 0; }
    for p in /opt/homebrew/bin /usr/local/bin /usr/bin /opt/local/bin "$HOME/.local/bin"; do
        if [ -x "$p/$name" ]; then
            printf '%s' "$p/$name"; return 0
        fi
    done
    printf '%s' "$name"
    return 1
}

JQ_BIN=$(find_bin jq)
CURL_BIN=$(find_bin curl)

log_debug() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$DEBUG_LOG"
}

LINEAR_API_KEY="${linear_api_key:-}"
LINEAR_WORKSPACE="${linear_workspace:-}"

# Resolve workspace slug: user config > cached > derived from API (organization.urlKey)
if [ -n "$LINEAR_WORKSPACE" ]; then
    printf '%s' "$LINEAR_WORKSPACE" > "$WORKSPACE_FILE"
elif [ -f "$WORKSPACE_FILE" ]; then
    LINEAR_WORKSPACE=$(cat "$WORKSPACE_FILE")
fi

linear_graphql() {
    local query="$1"
    if [ -z "$LINEAR_API_KEY" ]; then
        return 1
    fi
    "$CURL_BIN" -s -X POST https://api.linear.app/graphql \
        -H "Content-Type: application/json" \
        -H "Authorization: $LINEAR_API_KEY" \
        --data "$(printf '{"query": %s}' "$("$JQ_BIN" -Rs . <<<"$query")")" \
        2>>"$DEBUG_LOG"
}

needs_refresh() {
    local file="$1" ttl="$2"
    if [ ! -f "$file" ] || [ ! -s "$file" ]; then
        return 0
    fi
    local age=$(( $(date +%s) - $(stat -f %m "$file") ))
    [ "$age" -gt "$ttl" ]
}

query="$1"
export COMMANDS_FILE WORKFLOW_DIR CACHE_DIR TEAMS_FILE VIEWER_FILE RECENT_FILE WORKSPACE_FILE \
       query LINEAR_API_KEY LINEAR_WORKSPACE JQ_BIN

# Background refresh of teams / viewer / recent issues when API key is configured
if [ -n "$LINEAR_API_KEY" ]; then
    if needs_refresh "$TEAMS_FILE" "$CACHE_TTL" \
       || needs_refresh "$VIEWER_FILE" "$CACHE_TTL" \
       || needs_refresh "$RECENT_FILE" "$RECENT_TTL"; then
        (
            log_debug "Refresh started. JQ_BIN=$JQ_BIN CURL_BIN=$CURL_BIN"

            if [ ! -x "$CURL_BIN" ] && ! command -v "$CURL_BIN" >/dev/null 2>&1; then
                log_debug "ERROR: curl not found at: $CURL_BIN"
                exit 1
            fi
            if [ ! -x "$JQ_BIN" ] && ! command -v "$JQ_BIN" >/dev/null 2>&1; then
                log_debug "ERROR: jq not found at: $JQ_BIN"
                exit 1
            fi

            # Teams
            if needs_refresh "$TEAMS_FILE" "$CACHE_TTL"; then
                response=$(linear_graphql 'query { teams(first: 250) { nodes { id key name description } } organization { urlKey name } viewer { id name email displayName } }')
                if [ -n "$response" ]; then
                    teams=$(printf '%s' "$response" | "$JQ_BIN" '.data.teams.nodes // []' 2>>"$DEBUG_LOG")
                    if [ -n "$teams" ] && [ "$teams" != "null" ]; then
                        printf '%s' "$teams" > "$TEAMS_FILE"
                        log_debug "Teams cached: $(printf '%s' "$teams" | "$JQ_BIN" 'length')"
                    else
                        log_debug "ERROR: failed to extract teams from API response"
                    fi
                    viewer=$(printf '%s' "$response" | "$JQ_BIN" '.data.viewer // null' 2>>"$DEBUG_LOG")
                    if [ -n "$viewer" ] && [ "$viewer" != "null" ]; then
                        printf '%s' "$viewer" > "$VIEWER_FILE"
                    fi
                    # Auto-detect workspace slug if not already set
                    if [ ! -f "$WORKSPACE_FILE" ] || [ ! -s "$WORKSPACE_FILE" ]; then
                        slug=$(printf '%s' "$response" | "$JQ_BIN" -r '.data.organization.urlKey // empty' 2>>"$DEBUG_LOG")
                        if [ -n "$slug" ]; then
                            printf '%s' "$slug" > "$WORKSPACE_FILE"
                            log_debug "Workspace auto-detected: $slug"
                        fi
                    fi
                else
                    log_debug "ERROR: empty response from Linear API (teams query). Check API key."
                fi
            fi

            # Recent issues — your active assigned + recently created/updated
            if needs_refresh "$RECENT_FILE" "$RECENT_TTL"; then
                recent_query='query { issues(first: 50, orderBy: updatedAt, filter: { assignee: { isMe: { eq: true } }, state: { type: { nin: ["completed","canceled"] } } }) { nodes { id identifier title url state { name type color } team { key } assignee { displayName } updatedAt } } }'
                response=$(linear_graphql "$recent_query")
                if [ -n "$response" ]; then
                    issues=$(printf '%s' "$response" | "$JQ_BIN" '.data.issues.nodes // []' 2>>"$DEBUG_LOG")
                    if [ -n "$issues" ] && [ "$issues" != "null" ]; then
                        printf '%s' "$issues" > "$RECENT_FILE"
                        log_debug "Recent issues cached: $(printf '%s' "$issues" | "$JQ_BIN" 'length')"
                    fi
                fi
            fi
        ) &
    fi
fi

# Build Alfred JSON output
python3 << 'PYTHON'
import json
import os
import re
import subprocess
import time
import urllib.parse
import urllib.request

commands_file = os.environ["COMMANDS_FILE"]
cache_dir = os.environ["CACHE_DIR"]
teams_file = os.environ["TEAMS_FILE"]
viewer_file = os.environ["VIEWER_FILE"]
recent_file = os.environ["RECENT_FILE"]
workspace_file = os.environ["WORKSPACE_FILE"]
raw_query = os.environ.get("query", "").strip()
api_key = os.environ.get("LINEAR_API_KEY", "").strip()
icon = {"path": "icon.png"}

ISSUE_ID_RE = re.compile(r'^([A-Za-z][A-Za-z0-9_]{0,9})-(\d+)$')
PARTIAL_ID_RE = re.compile(r'^([A-Za-z][A-Za-z0-9_]{0,9})-(\d*)$')


def load_json(path, default):
    try:
        with open(path, "r") as f:
            return json.load(f)
    except (FileNotFoundError, json.JSONDecodeError):
        return default


def workspace_slug():
    slug = os.environ.get("LINEAR_WORKSPACE", "").strip()
    if slug:
        return slug
    try:
        with open(workspace_file, "r") as f:
            return f.read().strip()
    except FileNotFoundError:
        return ""


def issue_url(workspace, identifier):
    if workspace:
        return f"https://linear.app/{workspace}/issue/{identifier}"
    # Fallback — Linear will resolve to the user's default workspace if logged in
    return f"https://linear.app/issue/{identifier}"


def team_url(workspace, team_key, page="active"):
    """Build a team-scoped URL. Page can be 'active', 'backlog', 'triage', 'all'."""
    if workspace:
        return f"https://linear.app/{workspace}/team/{team_key}/{page}"
    return f"https://linear.app/team/{team_key}/{page}"


def fuzzy_match(query_words, text):
    text_lower = text.lower()
    return all(w in text_lower for w in query_words)


def search_url(workspace, query):
    encoded = urllib.parse.quote(query)
    if workspace:
        return f"https://linear.app/{workspace}/search?q={encoded}"
    return f"https://linear.app/search?q={encoded}"


def fetch_issue(identifier):
    """Fetch one issue by identifier via Linear GraphQL. Returns None on failure."""
    if not api_key:
        return None
    query = """
    query($id: String!) {
      issue(id: $id) {
        id identifier title url
        state { name type color }
        team { key name }
        assignee { displayName }
        priority priorityLabel
        updatedAt
      }
    }
    """
    payload = json.dumps({"query": query, "variables": {"id": identifier}}).encode()
    req = urllib.request.Request(
        "https://api.linear.app/graphql",
        data=payload,
        headers={"Content-Type": "application/json", "Authorization": api_key},
    )
    try:
        with urllib.request.urlopen(req, timeout=4) as resp:
            data = json.loads(resp.read().decode())
            return data.get("data", {}).get("issue")
    except Exception:
        return None


def search_issues(query_text, limit=15):
    """Search Linear issues by free text. Requires API key."""
    if not api_key or not query_text:
        return []
    gql = """
    query($q: String!, $limit: Int!) {
      searchIssues(term: $q, first: $limit) {
        nodes {
          id identifier title url
          state { name type color }
          team { key }
          assignee { displayName }
        }
      }
    }
    """
    payload = json.dumps({"query": gql, "variables": {"q": query_text, "limit": limit}}).encode()
    req = urllib.request.Request(
        "https://api.linear.app/graphql",
        data=payload,
        headers={"Content-Type": "application/json", "Authorization": api_key},
    )
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            data = json.loads(resp.read().decode())
            return data.get("data", {}).get("searchIssues", {}).get("nodes", []) or []
    except Exception:
        return []


def build_issue_item(workspace, issue, *, prefix=""):
    identifier = issue.get("identifier", "")
    title = issue.get("title", "")
    url = issue.get("url") or issue_url(workspace, identifier)
    state = (issue.get("state") or {}).get("name", "")
    assignee = (issue.get("assignee") or {}).get("displayName", "")
    bits = [b for b in [state, assignee] if b]
    subtitle = f"{identifier} — {' · '.join(bits)}" if bits else identifier

    return {
        "uid": f"linear-issue-{identifier}",
        "title": f"{prefix}{title or identifier}",
        "subtitle": subtitle,
        "arg": url,
        "icon": icon,
        "text": {"copy": url, "largetype": f"{identifier} {title}".strip()},
        "mods": {
            "cmd": {"subtitle": f"Open {identifier} in browser", "arg": url, "variables": {"action": "open_browser"}},
            "alt": {"subtitle": f"Copy URL: {url}", "arg": url, "variables": {"action": "copy"}},
            "ctrl": {"subtitle": f"Copy issue ID: {identifier}", "arg": identifier, "variables": {"action": "copy"}},
        },
    }


def build_commands(workspace):
    """Load commands.json and resolve {workspace} placeholders."""
    try:
        with open(commands_file, "r") as f:
            commands = json.load(f)
    except (FileNotFoundError, json.JSONDecodeError):
        return []
    for cmd in commands:
        for key in ("arg", "subtitle"):
            if key in cmd and "{workspace}" in cmd[key]:
                cmd[key] = cmd[key].replace("{workspace}", workspace or "")
        cmd.setdefault("icon", icon)
    return commands


# ---------------------------------------------------------------------------
# Query parsing
# ---------------------------------------------------------------------------

workspace = workspace_slug()
teams = load_json(teams_file, [])
viewer = load_json(viewer_file, {})
recent_issues = load_json(recent_file, [])

parts = raw_query.split()
parts_lower = [p.lower() for p in parts]
items = []


def emit(items_list):
    output = {"items": items_list}
    print(json.dumps(output))


def setup_hint_items():
    """Shown when there's no useful data yet (no API key, no workspace)."""
    hints = []
    if not workspace:
        hints.append({
            "title": "Set your Linear workspace slug",
            "subtitle": "Workflow config → 'Linear Workspace' (the part after linear.app/ in your URL)",
            "arg": "https://linear.app",
            "icon": icon,
            "valid": True,
        })
    if not api_key:
        hints.append({
            "title": "Add a Linear API key (optional, enables search and title preview)",
            "subtitle": "Workflow config → 'Linear API Key'. Create at linear.app/settings/api",
            "arg": "https://linear.app/settings/api",
            "icon": icon,
        })
    return hints


# ---------------------------------------------------------------------------
# Direct issue ID detection — top priority
# ---------------------------------------------------------------------------
# Match full IDs (ENG-123) and partial IDs typed-so-far (ENG-, ENG-12)

if len(parts) == 1:
    token = parts[0]
    m_full = ISSUE_ID_RE.match(token)
    m_partial = PARTIAL_ID_RE.match(token)
    if m_full:
        team_key, number = m_full.groups()
        identifier = f"{team_key.upper()}-{number}"

        # Validate team key against cached teams when available
        known_team_keys = {t.get("key", "").upper() for t in teams}
        team_known = (not teams) or (team_key.upper() in known_team_keys)

        issue = fetch_issue(identifier)
        if issue:
            items.append(build_issue_item(workspace, issue))
        else:
            url = issue_url(workspace, identifier)
            warn = "" if team_known else " (unknown team prefix)"
            items.append({
                "uid": f"linear-issue-{identifier}",
                "title": f"Open {identifier}",
                "subtitle": (f"in Linear desktop app{warn}" if workspace
                             else "Set your workspace slug in workflow config first"),
                "arg": url,
                "icon": icon,
                "text": {"copy": url, "largetype": identifier},
                "mods": {
                    "cmd": {"subtitle": f"Open {identifier} in browser", "arg": url, "variables": {"action": "open_browser"}},
                    "alt": {"subtitle": f"Copy URL: {url}", "arg": url, "variables": {"action": "copy"}},
                    "ctrl": {"subtitle": f"Copy issue ID: {identifier}", "arg": identifier, "variables": {"action": "copy"}},
                },
            })
        emit(items)
        raise SystemExit(0)
    elif m_partial and "-" in token and teams:
        team_key = m_partial.group(1).upper()
        partial_num = m_partial.group(2)
        # Suggest the team-scoped board, plus any matching recent issues
        match_team = next((t for t in teams if t.get("key", "").upper() == team_key), None)
        if match_team:
            tk = match_team["key"]
            items.append({
                "uid": f"linear-team-{tk}",
                "title": f"{match_team.get('name', tk)} — Active issues",
                "subtitle": f"Browse {tk} active board",
                "arg": team_url(workspace, tk, "active"),
                "icon": icon,
                "autocomplete": f"{tk} ",
            })
            if partial_num:
                # Recent issues whose identifier starts with the typed prefix
                prefix = f"{tk}-{partial_num}"
                for it in recent_issues:
                    if it.get("identifier", "").startswith(prefix):
                        items.append(build_issue_item(workspace, it))
            else:
                for it in recent_issues:
                    if it.get("team", {}).get("key") == tk:
                        items.append(build_issue_item(workspace, it))

# ---------------------------------------------------------------------------
# 'search <query>' explicit mode
# ---------------------------------------------------------------------------

if not items and parts_lower and parts_lower[0] in ("s", "search", "find"):
    text = " ".join(parts[1:]).strip()
    if not text:
        items.append({
            "title": "Type a search query",
            "subtitle": "e.g. 'l search login redirect bug'",
            "valid": False,
            "icon": icon,
        })
    else:
        results = search_issues(text)
        if results:
            for issue in results:
                items.append(build_issue_item(workspace, issue))
        else:
            items.append({
                "title": f"Search Linear for '{text}'",
                "subtitle": ("No matches in API (or no API key) — open Linear search"
                             if api_key else "API key not configured — opens Linear web search"),
                "arg": search_url(workspace, text),
                "icon": icon,
            })
    emit(items)
    raise SystemExit(0)

# ---------------------------------------------------------------------------
# 'team <key>' explicit mode — show team boards
# ---------------------------------------------------------------------------

if not items and len(parts_lower) >= 1 and parts_lower[0] == "team":
    team_filter = " ".join(parts_lower[1:])
    matched_teams = teams
    if team_filter:
        matched_teams = [t for t in teams if fuzzy_match(team_filter.split(),
                                                        f"{t.get('key','')} {t.get('name','')} {t.get('description','') or ''}")]
    if matched_teams:
        for t in matched_teams:
            tk = t.get("key", "")
            name = t.get("name", tk)
            items.append({
                "uid": f"linear-team-active-{tk}",
                "title": f"{name} ({tk}) — Active",
                "subtitle": "Open active issues",
                "arg": team_url(workspace, tk, "active"),
                "icon": icon,
                "mods": {
                    "cmd": {"subtitle": f"Open {tk} backlog", "arg": team_url(workspace, tk, "backlog")},
                    "alt": {"subtitle": f"Open {tk} triage", "arg": team_url(workspace, tk, "triage")},
                    "ctrl": {"subtitle": f"Copy team URL", "arg": team_url(workspace, tk, "active"), "variables": {"action": "copy"}},
                },
            })
    else:
        if teams:
            items.append({"title": f"No team matching '{team_filter}'",
                         "subtitle": "Try one of: " + ", ".join(t.get("key", "") for t in teams[:10]),
                         "valid": False, "icon": icon})
        else:
            items.append({"title": "No teams cached yet",
                         "subtitle": "Add a Linear API key in workflow config to enable team listing",
                         "valid": False, "icon": icon})
    emit(items)
    raise SystemExit(0)

# ---------------------------------------------------------------------------
# Standard mode — static commands, team prefixes, recent issues
# ---------------------------------------------------------------------------

if not items:
    filter_words = parts_lower

    # Static commands
    for cmd in build_commands(workspace):
        match_text = cmd.get("match", "") + " " + cmd.get("title", "")
        if not filter_words or fuzzy_match(filter_words, match_text):
            items.append(cmd)

    # Teams listed as fuzzy matches against the filter
    for t in teams:
        tk = t.get("key", "")
        name = t.get("name", tk)
        description = t.get("description", "") or ""
        search_text = f"{tk} {name} {description}"
        if filter_words and not fuzzy_match(filter_words, search_text):
            continue
        items.append({
            "uid": f"linear-team-{tk}",
            "title": f"{name} ({tk})",
            "subtitle": f"Active issues for {tk}" + (f" — {description}" if description else ""),
            "arg": team_url(workspace, tk, "active"),
            "autocomplete": f"team {tk} ",
            "icon": icon,
            "mods": {
                "cmd": {"subtitle": f"Open {tk} backlog", "arg": team_url(workspace, tk, "backlog")},
                "alt": {"subtitle": f"Open {tk} triage", "arg": team_url(workspace, tk, "triage")},
                "ctrl": {"subtitle": "Copy team URL", "arg": team_url(workspace, tk, "active"), "variables": {"action": "copy"}},
            },
        })

    # My recent issues (cached) — only when no filter or fuzzy match
    for issue in recent_issues:
        identifier = issue.get("identifier", "")
        title = issue.get("title", "")
        search_text = f"{identifier} {title}"
        if filter_words and not fuzzy_match(filter_words, search_text):
            continue
        items.append(build_issue_item(workspace, issue))

# ---------------------------------------------------------------------------
# Fallbacks / hints when nothing matched
# ---------------------------------------------------------------------------

if not items:
    if not api_key and not workspace:
        items.extend(setup_hint_items())
    elif raw_query:
        # Offer a Linear web search as last resort
        items.append({
            "title": f"Search Linear for '{raw_query}'",
            "subtitle": "Open Linear web search with this query",
            "arg": search_url(workspace, raw_query),
            "icon": icon,
        })
    else:
        items.extend(setup_hint_items() or [{
            "title": "No results", "subtitle": "Type an issue ID like ENG-123, or a keyword",
            "valid": False, "icon": icon,
        }])

emit(items)
PYTHON
