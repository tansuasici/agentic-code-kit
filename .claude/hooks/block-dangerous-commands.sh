#!/usr/bin/env bash
#
# block-dangerous-commands.sh — PreToolUse hook
# Blocks destructive shell commands that are hard to reverse
#
# Reads tool input from stdin (JSON with tool_name and tool_input)
#

set -euo pipefail

INPUT=$(cat)
HOOK_LIB="$(cd "$(dirname "$0")/lib" 2>/dev/null && pwd || true)"
# Fail closed: a safety hook that can't load its library must block, not
# silently no-op. Empty HOOK_LIB → lib/ missing → exit 2 (CLA-47).
if [ -z "$HOOK_LIB" ] || [ ! -f "$HOOK_LIB/json-parse.sh" ]; then
  echo "BLOCKED: $(basename "$0") cannot load .claude/hooks/lib/ — refusing to run fail-open. Reinstall kit hooks (cck init --upgrade)." >&2
  exit 2
fi
source "$HOOK_LIB/json-parse.sh"
# An older or edited library without the matcher would make every check a miss.
if ! declare -F matches >/dev/null; then
  echo "BLOCKED: $(basename "$0") needs a newer .claude/hooks/lib/json-parse.sh. Reinstall kit hooks (cck init --upgrade)." >&2
  exit 2
fi
source "$HOOK_LIB/state-counter.sh"

ROOT="${CLAUDE_PROJECT_DIR:-$PWD}"

TOOL_NAME=$(parse_json_field "tool_name")

# Only check Bash tool
[ "$TOOL_NAME" != "Bash" ] && exit 0

COMMAND=$(parse_json_field "command")
[ -z "$COMMAND" ] && exit 0

BLOCKED=false
REASON=""

# Destructive file operations — catch rm -rf, rm -r -f, rm --recursive --force, etc.
# The optional (--\s+)? handles the POSIX end-of-options separator (e.g. rm -rf -- /)
RM_RECURSIVE='rm\s+(-[a-zA-Z]*r[a-zA-Z]*\s+(-[a-zA-Z]+\s+)*|-r\s+-f\s+|-f\s+-r\s+|--recursive\s+(-f\s+|--force\s+)?|-r\s+--force\s+)(--\s+)?'

# Absolute system directories that must never be recursively deleted. Deeper,
# project-local paths (e.g. /home/u/app/node_modules, /tmp/build) stay allowed —
# only the catastrophic roots and system trees are blocked.
RM_SYS_DIRS='etc|usr|var|bin|sbin|lib|lib64|opt|boot|dev|proc|sys|root|srv|System|Library|Applications|private|Network|Volumes|cores'

# rm -rf /   or   rm -rf /*   (whole filesystem), also with more arguments after it
if matches "$COMMAND" -E "${RM_RECURSIVE}/(\\*|[[:space:];&|]|$)"; then
  BLOCKED=true
  REASON="Recursive delete on root directory"
fi

# rm -rf /etc , /usr/local , sudo rm -rf /etc/nginx — any system path
if matches "$COMMAND" -E "${RM_RECURSIVE}/(${RM_SYS_DIRS})(/|[[:space:]]|[;&|]|$)"; then
  BLOCKED=true
  REASON="Recursive delete on a system directory"
fi

# Whole home directory: ~ , ~/Documents , \$HOME , /home/<user> , /Users/<user>.
# Deeper paths (~/proj/dist, /home/u/app/node_modules) remain allowed.
if matches "$COMMAND" -E "${RM_RECURSIVE}(~|\\\$HOME|\\\$\{HOME\})(/[^/[:space:];&|]+)?([[:space:]]|[;&|]|$)"; then
  BLOCKED=true
  REASON="Recursive delete on home directory"
fi

if matches "$COMMAND" -E "${RM_RECURSIVE}/(home|Users)(/[^/[:space:];&|]+)?([[:space:]]|[;&|]|$)"; then
  BLOCKED=true
  REASON="Recursive delete on home directory"
fi

if matches "$COMMAND" -E "${RM_RECURSIVE}\\.\s*($|[;&|])"; then
  BLOCKED=true
  REASON="Recursive delete on current directory"
fi

if matches "$COMMAND" -E "${RM_RECURSIVE}\\*"; then
  BLOCKED=true
  REASON="Recursive delete with wildcard"
fi

# --no-preserve-root exists only to defeat rm's built-in root guard
if matches "$COMMAND" -E -- '--no-preserve-root'; then
  BLOCKED=true
  REASON="rm --no-preserve-root bypasses root protection"
fi

# Git history destruction and commands that discard uncommitted work.
#
# These checks read UNQ. When the command starts with one that only carries
# text (git commit, gh pr/issue create|comment|edit|review, echo, printf, grep,
# rg), UNQ is the command with quoted text emptied, so a commit message or
# echo that only mentions a command (git commit -m "stop using git restore")
# isn't mistaken for running it. Anything else (bash -c "…", eval, ssh host
# "…") is read as is. A double-quoted string holding $( or a backtick is kept:
# the shell runs that. The scanner follows quotes across lines and escapes.
# It takes the text in pieces: awk's substr() gets slower with the string's length,
# and a hook that times out doesn't block.
strip_inert_quotes() {
  printf '%s' "$1" | LC_ALL=C awk -v q="'" '
    function flush_quoted(end,  k) {
      if (live) { printf "\""; for (k = 1; k <= nb; k++) printf "%s", b[k]; printf "%s", buf end }
      else if (end != "") printf "\"\""
      else printf "\""
      nb = 0; buf = ""; live = 0
    }
    BEGIN { RS = "\001"; ORS = ""; size = 1000 } {
    total = length($0)
    for (at = 1; at <= total; at += size) {
      s = substr($0, at, size + 1); n = length(s); if (n > size) n = size
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (esc) { esc = 0; if (st == 2) buf = buf c; else printf "%s", c; continue }
        if (st == 0) {
          if (c == "\\") { esc = 1; printf "%s", c; continue }
          if (c == q) { st = 1; continue }
          if (c == "\"") { st = 2; continue }
          printf "%s", c
        } else if (st == 1) {
          if (c == q) { st = 0; printf "%s", q q }
        } else {
          if (c == "\\") { esc = 1; buf = buf c; continue }
          if (c == "\"") { st = 0; flush_quoted("\""); continue }
          if (c == "`" || (c == "$" && substr(s, i + 1, 1) == "(")) live = 1
          buf = buf c
          if (length(buf) > size) { b[++nb] = buf; buf = "" }
        }
      }
    }
    if (st == 2) { live = 1; flush_quoted("") }
  }'
}
TEXT_ONLY='^[[:space:]]*(git[[:space:]]+([^;&|]*[[:space:]])?commit|gh[[:space:]]+(pr|issue)[[:space:]]+(create|comment|edit|review)|echo|printf|grep|rg)([[:space:]]|$)'
if matches "$COMMAND" -E "$TEXT_ONLY"; then
  UNQ=$(strip_inert_quotes "$COMMAND")
else
  UNQ="$COMMAND"
fi
# GIT matches git as a word plus any global options before the subcommand
# (git -C dir, git -c k=v, git -p, git --no-pager, git --work-tree dir), so
# they can't hide it.
GIT='(^|[^[:alnum:]_.-])git(\s+(-C|-c)\s+[^[:space:];&|]+|\s+-[pP]|\s+--(git-dir|work-tree|namespace)\s+[^[:space:];&|]+|\s+--[a-z-]+(=[^[:space:];&|]+)?)*\s+'
# End of a word: whitespace, a separator, a redirect, a closing ) or backtick,
# or the end of the command.
EOW='([[:space:];&|<>)`]|$)'

if matches "$UNQ" -E "${GIT}reset\s+([^;&|]*\s)?[\"']?--hard"; then
  BLOCKED=true
  REASON="git reset --hard discards all uncommitted changes"
fi

if matches "$UNQ" -E "${GIT}clean\s+(-[a-zA-Z]*f[a-zA-Z]*d|-[a-zA-Z]*d[a-zA-Z]*f|-[a-zA-Z]*f\s+-[a-zA-Z]*d|-[a-zA-Z]*d\s+-[a-zA-Z]*f)"; then
  BLOCKED=true
  REASON="git clean -fd permanently deletes untracked files"
fi

# git checkout / git switch that throw away working-tree changes: a pathspec
# after --, the whole tree (.), or force (-f, -qf, --force, --discard-changes).
# Switching branches (git checkout main, git checkout -b x) stays allowed: git
# itself refuses a switch that would lose work.
# Conflict resolution (--ours / --theirs) is skipped, segment by segment.
SEGS=$(pick "$UNQ" -oE "${GIT}(checkout|switch)${EOW}[^;&|]*")
if matches "$(pick "$SEGS" -vE "\s(--ours|--theirs)${EOW}")" -E "(checkout|switch)\s+([^;&|]*\s)?(--|-[a-zA-Z]*f[a-zA-Z]*|--force|--discard-changes|\.|\./[^[:space:];&|]*)${EOW}"; then
  BLOCKED=true
  REASON="git checkout -- <path> / git checkout . / a forced checkout discards uncommitted changes"
fi

# git checkout <path> without -- (git checkout src/app.ts, git checkout HEAD x):
# a regex can't tell a path from a branch, so look at the disk. An argument
# that names an existing file or directory, a glob or a :/ pathspec is a path.
# Creating a branch (-b, -B, --orphan) and conflict resolution (--ours,
# --theirs) are skipped; redirects and a trailing # comment aren't arguments.
# Known limit: a branch named like an existing file is treated as a path, and
# the path resolves from the session's cwd (not after cd, not git -C <dir>).
CWD=$(parse_json_field "cwd")
{ [ -n "$CWD" ] && [ -d "$CWD" ]; } || CWD="$PWD"
CHECKOUTS=$(pick "$UNQ" -oE "${GIT}checkout${EOW}[^;&|]*")
CHECKOUTS=$(pick "$CHECKOUTS" -vE "\s(-[a-zA-Z]*[bB]|--orphan|--ours|--theirs)${EOW}")
while IFS= read -r ARGS; do
  set -f
  for ARG in $ARGS; do
    ARG=${ARG#[\"\']}
    ARG=${ARG%[\"\']}
    case "$ARG" in
      -*|'') continue ;;
      :*|*'*'*|*'?'*) IS_PATH=true ;;
      /*) [ -e "$ARG" ] && IS_PATH=true || IS_PATH=false ;;
      *) [ -e "$CWD/$ARG" ] && IS_PATH=true || IS_PATH=false ;;
    esac
    if [ "$IS_PATH" = true ]; then
      BLOCKED=true
      REASON="git checkout $ARG overwrites that path with the committed version, discarding uncommitted changes (if $ARG is a branch, use git switch $ARG)"
      break
    fi
  done
  set +f
done < <(printf '%s\n' "$CHECKOUTS" | LC_ALL=C awk '{
  s = substr($0, index($0, "checkout") + 8)
  if (match(s, /[<>)`]/)) s = substr(s, 1, RSTART - 1)
  if (match(s, /[[:space:]]#/)) s = substr(s, 1, RSTART - 1)
  print s
}')

# git restore overwrites working-tree files unless it only unstages
# (--staged/-S without --worktree/-W). Judge each restore on its own arguments.
RESTORES=$(pick "$UNQ" -oE "${GIT}restore${EOW}[^;&|]*")
if matches "$RESTORES" -E "\s(--worktree|-[a-zA-Z]*W[a-zA-Z]*)${EOW}" \
  || matches "$(pick "$RESTORES" -vE "\s(--staged|-[a-zA-Z]*S[a-zA-Z]*)${EOW}")" .; then
  BLOCKED=true
  REASON="git restore discards uncommitted changes (git restore --staged only unstages and is allowed)"
fi

if matches "$UNQ" -E "${GIT}stash\s+(drop|clear)${EOW}"; then
  BLOCKED=true
  REASON="git stash drop/clear deletes stashed work"
fi

# Merging a pull request is outward-facing and the user's call: gh pr merge
# (with or without -R owner/repo) and a PUT to the REST merge endpoint via gh api.
GH_REPO='(\s+(-R|--repo)\s+[^[:space:];&|]+)?'
if matches "$UNQ" -E "(^|[^[:alnum:]_.-])gh${GH_REPO}\s+pr${GH_REPO}\s+merge${EOW}" \
  || { matches "$UNQ" -E "(^|[^[:alnum:]_.-])gh\s+api\s[^;&|]*pulls/[0-9]+/merge" \
       && matches "$UNQ" -E "(^|[^[:alnum:]_.-])gh\s+api\s[^;&|]*(-X|--method)[[:space:]=]*[\"']?PUT"; }; then
  BLOCKED=true
  REASON="gh pr merge merges a pull request — leave merging to the user"
fi

# Database destruction
if matches "$COMMAND" -iE 'DROP\s+(TABLE|DATABASE|SCHEMA)\b'; then
  BLOCKED=true
  REASON="SQL DROP statement — destructive database operation"
fi

if matches "$COMMAND" -iE 'TRUNCATE\s+TABLE\b'; then
  BLOCKED=true
  REASON="SQL TRUNCATE — deletes all rows permanently"
fi

# Docker destruction
if matches "$COMMAND" -E 'docker\s+system\s+prune\s+-a'; then
  BLOCKED=true
  REASON="Docker system prune -a removes all unused images and containers"
fi

# chmod/chown -R on the filesystem root or a system directory. Recursive perms
# on app/home paths (/srv/app, /var/www, /home/u/app) stay allowed — those are
# routine for deploys and were false-positives under the old `.*\s+/` matcher.
if matches "$COMMAND" -E '(chmod|chown)\s+-R\s+([^;&|]*\s)?/((etc|usr|bin|sbin|lib|lib64|boot|dev|proc|sys|root|System|Library)(/|[[:space:]]|[;&|]|$)|[[:space:]]*($|[;&|]))'; then
  BLOCKED=true
  REASON="Recursive permission change on a system directory"
fi

if [ "$BLOCKED" = true ]; then
  bump_counter "$ROOT/.hook-state/hook-firings.json" "block-dangerous-commands"
  # stderr: on exit 2 Claude Code shows only stderr to the model.
  {
    echo "BLOCKED: $REASON"
    echo ""
    echo "Command: $COMMAND"
    echo ""
    echo "This command is potentially destructive and hard to reverse, and this"
    echo "hook has no bypass. If it is really needed, ask the user to run it"
    echo "themselves. If the command only mentions it in text read from a heredoc"
    echo "(a commit message), write the text to a file and pass it with -F."
  } >&2
  exit 2
fi

exit 0
