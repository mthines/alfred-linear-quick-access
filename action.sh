#!/bin/bash

# Handles actions before opening URLs.
# Default action (no `action` variable set, or action=open_app): open in the
# Linear desktop app via `open -a Linear <url>` — this is the whole point of
# the workflow.

action="${action:-open_app}"
query="$1"

JQ_BIN=$(command -v jq 2>/dev/null || echo "/opt/homebrew/bin/jq")
CACHE_DIR="${alfred_workflow_cache:-${HOME}/Library/Caches/com.runningwithcrayons.Alfred/Workflow Data/com.linear.quick-access}"

case "$action" in
    refresh)
        rm -f "$CACHE_DIR/teams.json" \
              "$CACHE_DIR/viewer.json" \
              "$CACHE_DIR/recent_issues.json" \
              "$CACHE_DIR/workspace"
        ;;
    copy)
        printf '%s' "$query" | pbcopy
        ;;
    open_log)
        log_path="$CACHE_DIR/debug.log"
        if [ "$query" != "DEBUG_LOG" ] && [ -n "$query" ]; then
            log_path="$query"
        fi
        if [ ! -f "$log_path" ]; then
            mkdir -p "$(dirname "$log_path")"
            printf '[%s] Debug log will be written here on the next API call.\n' "$(date '+%Y-%m-%d %H:%M:%S')" > "$log_path"
        fi
        open -t "$log_path" 2>/dev/null || open "$log_path" 2>/dev/null
        ;;
    open_browser)
        # Bypass the Linear app and open in the default browser
        open "$query"
        ;;
    open_app|*)
        # Default: open Linear URL in the Linear desktop app.
        # If Linear.app is installed, `open -a Linear <https-url>` brings the
        # URL into the app via Linear's universal-link handler.
        # Falls back to the default handler (usually the browser) if Linear
        # isn't installed.
        if [ -d "/Applications/Linear.app" ] \
           || [ -d "$HOME/Applications/Linear.app" ] \
           || mdfind "kMDItemCFBundleIdentifier == 'com.linear'" 2>/dev/null | grep -q .; then
            open -a Linear "$query" 2>/dev/null || open "$query"
        else
            open "$query"
        fi
        ;;
esac
