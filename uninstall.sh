#!/usr/bin/env bash
#
# Agentic Code Kit — Uninstaller
#
# Usage:
#   npx @tansuasici/agentic-code-kit uninstall [options]
#   ./uninstall.sh              # Interactive — shows what will be removed, asks for confirmation
#   ./uninstall.sh --dry-run    # Show what would be removed without deleting anything
#   ./uninstall.sh --force      # Remove without confirmation
#   ./uninstall.sh --keep-tasks # Keep tasks/ whole, also the files you never edited
#
# Removes a file only while it is still exactly what the kit wrote, going by the
# sha256 install.sh recorded in .kit-baseline. A file you wrote or edited stays
# and is listed.
#

set -euo pipefail

DEST="$(pwd)"
DRY_RUN=false
FORCE=false
KEEP_TASKS=false
KEEP_PROJECT=false
KEEP_WIKI=false
KEEP_ARTIFACTS=false

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
DIM='\033[2m'
NC='\033[0m'

info()  { echo -e "${BLUE}[info]${NC}  $*"; }
ok()    { echo -e "${GREEN}[ok]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[warn]${NC}  $*"; }
error() { echo -e "${RED}[error]${NC} $*"; exit 1; }

# Parse arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    --dry-run|-n)
      DRY_RUN=true
      shift
      ;;
    --force|-f)
      FORCE=true
      shift
      ;;
    --keep-tasks|-k)
      KEEP_TASKS=true
      shift
      ;;
    --keep-project|-p)
      KEEP_PROJECT=true
      shift
      ;;
    --keep-wiki)
      KEEP_WIKI=true
      shift
      ;;
    --keep-artifacts)
      KEEP_ARTIFACTS=true
      shift
      ;;
    --help|-h)
      echo "Usage: uninstall.sh [--dry-run] [--force] [--keep-tasks] [--keep-project] [--keep-wiki] [--keep-artifacts]"
      echo ""
      echo "Options:"
      echo "  --dry-run, -n       Show what would be removed without deleting"
      echo "  --force, -f         Remove without confirmation"
      echo "  --keep-tasks, -k    Keep tasks/ whole, also the files you never edited"
      echo "  --keep-project, -p  Keep the project overlay files too (CLAUDE.project.md, REVIEW.md, agent_docs/project/, .claude/hooks/project/)"
      echo "  --keep-wiki         Keep WIKI.md, raw-sources/ and wiki/ whole"
      echo "  --keep-artifacts    Keep ARTIFACTS.md and artifacts/ whole"
      echo "  --help, -h          Show this help"
      echo ""
      echo "Files you wrote or edited are never removed, with or without these flags."
      exit 0
      ;;
    *)
      error "Unknown option: $1. Use --help for usage."
      ;;
  esac
done

# Another Claude kit keeps its hooks, agents and skills in the same folders, and
# some files are the same in both: removing them would switch that kit's checks off.
# Each kit is two files only it ships, as in install.sh.
for pair in MARKETING_MAP.md:.claude/hooks/claim-scan.sh DESIGN_MAP.md:.claude/hooks/motion-gate.sh MANUSCRIPT_MAP.md:.claude/hooks/citation-gate.sh; do
  mark="${pair%%:*}"; hook="${pair#*:}"
  [ -e "$DEST/$mark" ] && [ -e "$DEST/$hook" ] || continue
  echo "uninstall: this folder also has another Claude kit ($mark and $hook). Nothing was removed." >&2
  echo "Some hooks and docs are the same file in both kits, so this would delete that kit's too." >&2
  echo "To remove this kit and keep the other: move $mark out of the folder, rerun this with --keep-tasks --keep-project, move $mark back, then rerun the other kit's install.sh with --force to restore its files." >&2
  exit 2
done

echo ""
echo "  Agentic Code Kit — Uninstaller"
echo "  =============================="
echo ""

# file_hash <path> — sha256 of a file; empty when no hashing tool exists.
file_hash() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | cut -d' ' -f1
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"
  fi
}

# hash_files — "<sha256><TAB><path>" for the NUL-separated paths on stdin (relative
# to $DEST), in one go: a process per file takes seconds. Unreadable ones are left out.
hash_files() {
  (
    cd "$DEST" || exit 0
    if command -v sha256sum >/dev/null 2>&1; then
      xargs -0 sha256sum
    elif command -v shasum >/dev/null 2>&1; then
      xargs -0 shasum -a 256
    else
      xargs -0 python3 -c 'import hashlib, sys
for p in sys.argv[1:]:
    print(hashlib.sha256(open(p, "rb").read()).hexdigest() + "  " + p)'
    fi 2>/dev/null
  ) | awk '{ print substr($0, 1, 64) "\t" substr($0, 67) }' || true
}

# through_link <rel> — is a folder on the way to <rel> a symlink? What's behind it
# may be shared with other projects.
through_link() {
  local dir
  dir=$(dirname "$1")
  while [ "$dir" != "." ]; do
    [ -L "$DEST/$dir" ] && return 0
    dir=$(dirname "$dir")
  done
  return 1
}

# kept_by_flag <rel> — does a --keep-* flag cover it?
kept_by_flag() {
  case "$1" in
    tasks/*) [ "$KEEP_TASKS" = true ] ;;
    CLAUDE.project.md|REVIEW.md|agent_docs/project|agent_docs/project/*|.claude/hooks/project|.claude/hooks/project/*) [ "$KEEP_PROJECT" = true ] ;;
    WIKI.md|wiki|wiki/*|raw-sources|raw-sources/*) [ "$KEEP_WIKI" = true ] ;;
    ARTIFACTS.md|artifacts|artifacts/*) [ "$KEEP_ARTIFACTS" = true ] ;;
    *) return 1 ;;
  esac
}

# print_list <items…> — one per line, long lists cut short.
print_list() {
  local item n=0
  for item in "$@"; do
    n=$((n + 1))
    if [ "$n" -gt 40 ]; then
      echo "      … and $(($# - 40)) more"
      return 0
    fi
    echo "      $item"
  done
}

# prune_dirs <rel> — remove the folders above <rel> that are now empty.
prune_dirs() {
  local dir
  dir=$(dirname "$1")
  while [ "$dir" != "." ]; do
    if [ "$(ls -A "$DEST/$dir" 2>/dev/null)" = ".DS_Store" ]; then
      rm -f "${DEST:?}/${dir:?}/.DS_Store"
    fi
    rmdir "${DEST:?}/${dir:?}" 2>/dev/null || return 0
    dir=$(dirname "$dir")
  done
}

# --- What did the kit write? ---

BASELINE="$DEST/.kit-baseline"
if [ ! -f "$BASELINE" ]; then
  if [ ! -f "$DEST/.kit-manifest" ]; then
    info "No Agentic Code Kit files found in $(pwd)"
    echo "  Nothing to remove."
    echo ""
    exit 0
  fi
  error "This install has no .kit-baseline, so the kit's files can't be told from yours. Nothing was removed.
       Run install.sh --upgrade once (it writes that record and keeps your files), then run this again."
fi
if [ -z "$(file_hash "$BASELINE")" ]; then
  error "No sha256 tool found (sha256sum, shasum or python3), so the kit's files can't be told from yours. Nothing was removed."
fi

# Kits up to v1.33.1 recorded less than they wrote. Run from a copy of the kit, this
# recognises the rest too; run alone (curl), it lists them under "Stays".
KNOWN=""
# Through a pipe BASH_SOURCE is empty; a guess would be the project's own scripts/.
KIT_LIB=""
if [ -n "${BASH_SOURCE[0]:-}" ]; then KIT_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/scripts/lib"; fi
if [ -n "$KIT_LIB" ] && [ -f "$KIT_LIB/known-files.sh" ] && [ -f "$KIT_LIB/shipped-hashes.txt" ]; then
  . "$KIT_LIB/known-files.sh"
  KNOWN=$(known_files "$KIT_LIB/shipped-hashes.txt" "$BASELINE")
fi

# The record sits in the project, where anyone can edit it: only a path the kit
# installs to counts, and none that leads out of the project. Git may have checked
# it out with CRLF line ends.
KIT_ROOT_FILES="VERSION CLAUDE.md CODEBASE_MAP.md CLAUDE.project.md REVIEW.md WIKI.md ARTIFACTS.md"
KIT_DIRS="agent_docs tasks scripts wiki raw-sources artifacts .claude/hooks .claude/agents .claude/skills .claude/extensions"
KIT_CLAUDE_FILES=".claude/settings.json .claude/mcp-allowlist.txt.example .claude/commands.json.example"
RECORD=$(awk -F'\t' -v files="$KIT_ROOT_FILES $KIT_CLAUDE_FILES" -v dirs="$KIT_DIRS" '
  BEGIN { n = split(files, f, " "); for (i = 1; i <= n; i++) ours[f[i]] = 1; m = split(dirs, d, " ") }
  { sub(/\r$/, "") }
  /^#/ || NF != 2 || $2 ~ /(^|\/)\.\.(\/|$)/ { next }
  { p = $2; sub(/\.kit-new(\.[0-9]+)?$/, "", p); ok = p in ours
    for (i = 1; i <= m && !ok; i++) ok = index($2, d[i] "/") == 1 }
  ok' "$BASELINE" <(printf '%s\n' "$KNOWN"))
PRESENT=()
while IFS=$'\t' read -r _ rel; do
  if [ -n "$rel" ] && [ -f "$DEST/$rel" ] && [ ! -L "$DEST/$rel" ] && ! through_link "$rel"; then PRESENT+=("$rel"); fi
done <<<"$RECORD"
HASHES=""
if [ "${#PRESENT[@]}" -gt 0 ]; then HASHES=$(printf '%s\0' "${PRESENT[@]}" | hash_files); fi

REMOVE=()
EDITED=()
FLAGGED=false
while IFS=$'\t' read -r hash rel; do
  if [ -z "$rel" ] || { [ ! -e "$DEST/$rel" ] && [ ! -L "$DEST/$rel" ]; }; then continue; fi
  if kept_by_flag "$rel"; then
    FLAGGED=true
  elif [[ $'\n'"$HASHES"$'\n' == *$'\n'"$hash"$'\t'"$rel"$'\n'* ]]; then
    REMOVE+=("$rel")
  else
    EDITED+=("$rel")
  fi
done <<<"$RECORD"

# Everything else in the kit's folders: the user's, or not on record as the kit's.
OTHERS=()
while IFS= read -r rel; do
  [ -n "$rel" ] || continue
  if ! kept_by_flag "$rel"; then OTHERS+=("$rel"); fi
done < <(
  cd "$DEST" && for p in $KIT_ROOT_FILES $KIT_DIRS .claude/settings.json .kit-backup; do
    if [ -e "$p" ] || [ -L "$p" ]; then find "$p" ! -type d ! -name .DS_Store; fi
  done | awk -F'\t' 'NR == FNR { sub(/\r$/, ""); if (NF == 2) known[$2] = 1; next } !($0 in known)' <(cat "$BASELINE"; printf '\n%s\n' "$KNOWN") - | LC_ALL=C sort
)

# --- Show it ---

if [ "${#REMOVE[@]}" -gt 0 ]; then
  echo -e "  ${CYAN}Will be removed${NC} — ${#REMOVE[@]} files, exactly as the kit wrote them:"
  echo ""
  # One line per top-level file or folder; the folders under .claude/ separately.
  printf '%s\n' "${REMOVE[@]}" | awk -F/ '
    { k = NF == 1 ? $1 : ($1 == ".claude" && NF > 2 ? $1 "/" $2 "/" : ($1 == ".claude" ? $0 : $1 "/")) }
    !(k in n) { order[++c] = k }
    { n[k]++ }
    END { for (i = 1; i <= c; i++) printf "      %s%s\n", order[i], order[i] ~ /\/$/ ? " (" n[order[i]] ")" : "" }'
  echo ""
fi
if [ "${#EDITED[@]}" -gt 0 ]; then
  echo -e "  ${GREEN}Stays${NC} — not what the kit wrote there (edited, or your own):"
  echo ""
  print_list "${EDITED[@]}"
  echo ""
fi
if [ "${#OTHERS[@]}" -gt 0 ]; then
  echo -e "  ${GREEN}Stays${NC} — the kit has no record of writing these:"
  echo ""
  print_list "${OTHERS[@]}"
  echo ""
fi
if [ "$FLAGGED" = true ]; then
  info "Files covered by your --keep flags stay too"
  echo ""
fi

SETTINGS_KEPT=false
if [ -f "$DEST/.claude/settings.json" ] && [[ " ${REMOVE[*]-} " != *" .claude/settings.json "* ]]; then
  if grep -q '\.claude/hooks/' "$DEST/.claude/settings.json"; then SETTINGS_KEPT=true; fi
fi

# --- Dry run exits here ---

if [ "$DRY_RUN" = true ]; then
  info "Dry run — nothing was removed"
  echo ""
  exit 0
fi

# --- Confirm ---

if [ "$FORCE" != true ]; then
  read -p "  Remove the ${#REMOVE[@]} files the kit wrote? (y/N) " -n 1 -r < /dev/tty
  echo ""
  echo ""
  if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    info "Cancelled."
    echo ""
    exit 0
  fi
fi

# --- Remove ---

for rel in ${REMOVE[@]+"${REMOVE[@]}"}; do
  rm -f "${DEST:?}/${rel:?}"
  prune_dirs "$rel"
done
rm -f "${DEST:?}/.kit-manifest" "${DEST:?}/.kit-baseline"
# Folders install.sh creates empty; rmdir leaves them if you put something there.
for dir in agent_docs/project .claude/hooks/project raw-sources wiki/summaries wiki/entities wiki/concepts; do
  if [ -d "$DEST/$dir" ] && [ ! -L "$DEST/$dir" ] && ! through_link "$dir" && ! kept_by_flag "$dir"; then
    prune_dirs "$dir/x"
  fi
done
ok "Removed ${#REMOVE[@]} files"

echo ""
if [ $((${#EDITED[@]} + ${#OTHERS[@]})) -gt 0 ]; then
  echo "  Agentic Code Kit has been removed. The files listed under \"Stays\" are still here; delete the ones you don't need."
else
  echo "  Agentic Code Kit has been removed."
fi
if [ "$SETTINGS_KEPT" = true ]; then
  echo ""
  warn ".claude/settings.json stays, but it still runs the kit's hooks, which are gone. Remove their entries from its \"hooks\" section."
fi
echo ""
echo "  Note: Your .gitignore was not modified."
echo "  You may want to remove kit-related entries manually."
echo ""
