#!/usr/bin/env bash
#
# conventional-commit.sh — PreToolUse hook
# Validates commit messages follow conventional commit format
#
# Format: <type>[(scope)][!]: <description>   (! marks a breaking change)
# Types: feat, fix, refactor, test, docs, chore, perf, ci, build, style, revert, release
#

set -euo pipefail

INPUT=$(cat)
HOOK_LIB="$(cd "$(dirname "$0")/lib" 2>/dev/null && pwd)"
source "$HOOK_LIB/json-parse.sh"
# An older or edited library without the matcher would make every check a miss.
if ! declare -F matches >/dev/null; then
  echo "BLOCKED: $(basename "$0") needs a newer .claude/hooks/lib/json-parse.sh. Reinstall kit hooks (cck init --upgrade)." >&2
  exit 2
fi

TOOL_NAME=$(parse_json_field "tool_name")

# Only check Bash tool
[ "$TOOL_NAME" != "Bash" ] && exit 0

COMMAND=$(parse_json_field "command")
[ -z "$COMMAND" ] && exit 0

# Only check git commit commands
if ! matches "$COMMAND" -E 'git\s+commit'; then
  exit 0
fi

# Extract commit message. Matches -m, --message, AND combined short flags that
# end in m (e.g. -am, -sm) — `git commit -am "..."` previously slipped through
# because the literal substring "-m" never appears in "-am".
MSG=$(echo "$COMMAND" | grep -oE '(-[a-zA-Z]*m|--message)[[:space:]]*"[^"]*"' | sed -E 's/^(-[a-zA-Z]*m|--message)[[:space:]]*"//;s/"$//' || echo "")

# Also try single quotes
if [ -z "$MSG" ]; then
  MSG=$(echo "$COMMAND" | grep -oE "(-[a-zA-Z]*m|--message)[[:space:]]*'[^']*'" | sed -E "s/^(-[a-zA-Z]*m|--message)[[:space:]]*'//;s/'\$//" || echo "")
fi

# If using heredoc or no -m flag, skip validation
if [ -z "$MSG" ]; then
  exit 0
fi

# Get first line of commit message
IFS= read -r FIRST_LINE < <(printf '%s\n' "$MSG")

# Validate conventional commit format
VALID_TYPES="feat|fix|refactor|test|docs|chore|perf|ci|build|style|revert|release"

if ! matches "$FIRST_LINE" -E "^($VALID_TYPES)(\(.+\))?!?: .+"; then
  {
    echo "BLOCKED: Commit message doesn't follow conventional commit format"
    echo ""
    echo "  Got:      $FIRST_LINE"
    echo "  Expected: <type>[(scope)][!]: <description>   (! marks a breaking change)"
    echo ""
    echo "  Valid types: feat, fix, refactor, test, docs, chore, perf, ci, build, style, revert, release"
    echo ""
    echo "  Examples:"
    echo "    feat: add user search endpoint"
    echo "    fix: handle null response from auth API"
    echo "    refactor(auth): simplify token validation"
    echo "    feat(api)!: drop the v1 endpoints"
  } >&2
  exit 2
fi

exit 0
