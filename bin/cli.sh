#!/usr/bin/env bash
#
# agentic-code-kit CLI — npm distribution entry point
#
# Usage:
#   npx @tansuasici/agentic-code-kit init                    # Fresh install in current directory
#   npx @tansuasici/agentic-code-kit init --upgrade          # Upgrade existing installation
#   npx @tansuasici/agentic-code-kit init --profile strict   # Install with strict profile
#   npx @tansuasici/agentic-code-kit init --template nextjs  # Install with stack template
#   npx @tansuasici/agentic-code-kit init --skills-only      # Only the skills, for Codex, Antigravity, ...
#   npx @tansuasici/agentic-code-kit uninstall               # Remove the kit (add --skills-only for .agents/)
#   npx @tansuasici/agentic-code-kit doctor                  # Health check
#   npx @tansuasici/agentic-code-kit convert [target]        # Export to other formats (or `import`)
#   npx @tansuasici/agentic-code-kit generate agents-md      # Generate AGENTS.md
#

set -euo pipefail

# Resolve the kit root (where package files live)
KIT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

usage() {
  cat <<'USAGE'
Agentic Code Kit — Staff-engineer discipline for AI coding agents

Usage:
  agentic-code-kit init [options]        Install kit into current directory
  agentic-code-kit uninstall [options]   Remove the kit from the current directory; your files stay
  agentic-code-kit doctor                Check installation health
  agentic-code-kit skills                List available /skill commands
  agentic-code-kit convert [target]      Export (cursor|windsurf|aider|agents-md|skills|codex|all)
  agentic-code-kit convert import        Import other tools' rules → tasks/imported-rules.md
  agentic-code-kit generate agents-md    Generate AGENTS.md from project sources

Init options:
  --upgrade              Upgrade existing installation
  --profile <name>       Installation profile (minimal|standard|strict)
  --template <name>      Stack template (nextjs|node-api|python-fastapi|go|rust|django|dotnet)
  --skills-only          Only the skills, for other agents (Codex, Antigravity): writes .agents/ and nothing else.
                         Combine with --upgrade, --dry-run or --uninstall

Uninstall options:
  --dry-run              Show what would be removed
  --force                Remove without asking
  --skills-only          Remove the --skills-only install (.agents/); goes only with --dry-run (it never asks)
  --keep-tasks, --keep-project, --keep-wiki, --keep-artifacts

Examples:
  npx @tansuasici/agentic-code-kit init
  npx @tansuasici/agentic-code-kit init --profile strict --template nextjs
  npx @tansuasici/agentic-code-kit init --upgrade
  npx @tansuasici/agentic-code-kit init --skills-only
  npx @tansuasici/agentic-code-kit uninstall --dry-run
  npx @tansuasici/agentic-code-kit doctor
USAGE
}

CMD="${1:-}"

case "$CMD" in
  init)
    shift
    # Run install.sh with the kit as the source (skip git clone)
    export CLAUDE_CODE_KIT_LOCAL="$KIT_ROOT"
    bash "$KIT_ROOT/install.sh" --local "$KIT_ROOT" "$@"
    ;;
  uninstall)
    shift
    ONLY_SKILLS=false
    ARGS=()
    for arg in "$@"; do
      if [ "$arg" = --skills-only ]; then ONLY_SKILLS=true; else ARGS+=("$arg"); fi
    done
    if [ "$ONLY_SKILLS" = true ]; then
      SKILL_ARGS=()
      for arg in ${ARGS[@]+"${ARGS[@]}"}; do
        # It never asks, so there is nothing to force.
        case "$arg" in --force|-f) ;; *) SKILL_ARGS+=("$arg") ;; esac
      done
      bash "$KIT_ROOT/install.sh" --local "$KIT_ROOT" --skills-only --uninstall ${SKILL_ARGS[@]+"${SKILL_ARGS[@]}"}
    else
      bash "$KIT_ROOT/uninstall.sh" ${ARGS[@]+"${ARGS[@]}"}
    fi
    ;;
  doctor)
    if [ -f "./scripts/doctor.sh" ]; then
      bash ./scripts/doctor.sh
    else
      echo "Error: doctor.sh not found. Run 'npx @tansuasici/agentic-code-kit init' first."
      exit 1
    fi
    ;;
  skills)
    SKILLS_DIR="./.claude/skills"
    if [ ! -d "$SKILLS_DIR" ]; then
      echo "Error: .claude/skills/ not found. Run 'npx @tansuasici/agentic-code-kit init' first."
      exit 1
    fi
    count=0
    echo "Available skills — invoke any with /<name>:"
    echo ""
    for d in "$SKILLS_DIR"/*/; do
      [ -d "$d" ] || continue
      name="$(basename "$d")"
      case "$name" in _*) continue ;; esac   # skip _shared / _templates
      [ -f "$d/SKILL.md" ] || continue
      desc="$(sed -n '/^---$/,/^---$/p' "$d/SKILL.md" | grep -m1 '^description:' | sed 's/^description:[[:space:]]*//;s/^["'\'']//;s/["'\'']$//')"
      printf '  /%-22s %s\n' "$name" "$desc"
      count=$((count + 1))
    done
    echo ""
    echo "$count skills. They also auto-load via Claude Code's semantic matching."
    ;;
  convert)
    shift
    if [ -f "./scripts/convert.sh" ]; then
      bash ./scripts/convert.sh "$@"
    else
      echo "Error: convert.sh not found. Run 'npx @tansuasici/agentic-code-kit init' first."
      exit 1
    fi
    ;;
  generate)
    shift
    TARGET="${1:-}"
    case "$TARGET" in
      agents-md)
        if [ -f "./scripts/gen-agents-md.sh" ]; then
          shift
          bash ./scripts/gen-agents-md.sh . "$@"
        else
          echo "Error: gen-agents-md.sh not found. Run 'npx @tansuasici/agentic-code-kit init' first."
          exit 1
        fi
        ;;
      *)
        echo "Unknown generate target: $TARGET"
        echo "Available: agents-md"
        exit 1
        ;;
    esac
    ;;
  help|--help|-h)
    usage
    ;;
  version|--version|-v)
    cat "$KIT_ROOT/VERSION" | tr -d '[:space:]' | sed 's/#.*//'
    echo ""
    ;;
  "")
    usage
    ;;
  *)
    echo "Unknown command: $CMD"
    echo ""
    usage
    exit 1
    ;;
esac
