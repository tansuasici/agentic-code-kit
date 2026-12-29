#!/usr/bin/env bash
#
# test-skills-only.sh — `install.sh --skills-only`, plus the two exporters that
# must not replace a project's own files (convert.sh skills, gen-agents-md.sh).
#
# Usage: bash scripts/test-skills-only.sh
#
# Exit codes: 0 all assertions passed · 1 one or more failed
#
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

KIT="$PWD"
FAILS=0
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pass() { echo "  ✓ $1"; }
fail() { echo "  ✗ $1"; FAILS=$((FAILS + 1)); }
# check LABEL COMMAND… → the command succeeds
check() { local label="$1"; shift; if "$@"; then pass "$label"; else fail "$label"; fi; }
not()  { ! "$@"; }
has()  { [[ "$1" == *"$2"* ]]; }

fresh() { mktemp -d "$work/repo.XXXXXX"; }
snapshot() { (cd "$1" && { find . -type f -exec cksum {} +; find . -type l -exec ls -l {} +; } | LC_ALL=C sort); }
# snapshot of everything outside .agents/
outside() { (cd "$1" && find . -path ./.agents -prune -o -type f -exec cksum {} + | LC_ALL=C sort); }
# so_run DIR [KIT_SOURCE=…] FLAGS… — sets OUT and CODE
SOURCE="$KIT"
so_run() { local d="$1"; shift; OUT=$( (cd "$d" && bash "$SOURCE/install.sh" --local "$SOURCE" --skills-only "$@") </dev/null 2>&1); CODE=$?; }

# --- empty project -------------------------------------------------------------
echo "== empty project =="
E=$(fresh)
so_run "$E" --dry-run
check "--dry-run exits 0" [ "$CODE" -eq 0 ]
check "--dry-run writes nothing" [ -z "$(ls -A "$E")" ]
so_run "$E"
check "installs" [ "$CODE" -eq 0 ]
check "writes only .agents/" [ "$(ls -A "$E")" = ".agents" ]
check ".agents/ holds only skills/ and kits/" [ "$(ls -A "$E/.agents" | tr '\n' ' ')" = "kits skills " ]
check "kits/ holds only code-kit/" [ "$(ls -A "$E/.agents/kits")" = "code-kit" ]

total=$(find "$KIT/.claude/skills" -mindepth 1 -maxdepth 1 -type d ! -name '_*' | wc -l)
got=$(find "$E/.agents/skills" -mindepth 1 -maxdepth 1 -type d | wc -l)
excluded=$(bash -c '. scripts/lib/skills-only.sh; for e in "${SO_EXCLUDED[@]}"; do echo "${e%%|*}"; done')
n_excluded=$(printf '%s\n' "$excluded" | wc -l)
check "every other skill is installed ($((got)) + $((n_excluded)) left out)" [ $((got + n_excluded)) -eq $((total)) ]
readme=$(cat README.md)
for name in $excluded; do
  check "left out and reported: $name" eval '[ -d ".claude/skills/$name" ] && [ ! -e "$E/.agents/skills/$name" ] && has "$OUT" "- $name:"'
  check "README names it: $name" has "$readme" "\`$name\`"
done

check "retro is installed as code-retro, always" eval '[ ! -e "$E/.agents/skills/retro" ] && [ "$(sed -n 2p "$E/.agents/skills/code-retro/SKILL.md")" = "name: code-retro" ]'
check "and every mention follows" eval '! grep -rqE "/retro([^a-z/-]|$)" "$E/.agents/skills" && grep -q "/code-retro" "$E/.agents/skills/pulse/SKILL.md"'

echo "== content =="
check "open-pr defers to a team playbook" eval 'grep -q "agents/kits/code-kit/agent_docs/conventions.md → Team Playbook" "$E/.agents/skills/open-pr/SKILL.md" && grep -q "^## Team Playbook" "$E/.agents/kits/code-kit/agent_docs/conventions.md" && grep -q "playbook/process/" "$E/.agents/kits/code-kit/agent_docs/conventions.md"'
bad=""
for f in "$E"/.agents/skills/*/SKILL.md; do
  keys=$(awk '/^---$/{ n++; next } n == 1 { sub(/:.*/, ""); printf "%s ", $0 } n >= 2 { exit }' "$f")
  name=$(awk '/^name: /{ print $2; exit }' "$f")
  desc=$(awk '/^description: /{ sub(/^description: /, ""); print; exit }' "$f")
  if [ "$keys" != "name description " ] || [ "$name" != "$(basename "$(dirname "$f")")" ] || [ "${#desc}" -gt 1024 ]; then bad="$bad $f"; fi
  case "$desc" in *": "*|\"*|\'*|\[*|\`*|*" #"*) bad="$bad $f(yaml)" ;; esac
done
check "frontmatter is name + description, valid as plain YAML$bad" [ -z "$bad" ]

# Nothing Claude-only is left: paths, hook state, commands, tool names.
left=$(cd "$E" && grep -rnE '\.claude|CLAUDE|\.hook-state|Claude Code|subagent_type|/schedule |the your|code-reviewer|qa-reviewer|dead-code-remover|\bTask\(|WebFetch|/loop|\$ARGUMENTS|_shared/|tasks/lessons/_TEMPLATE|(^|[^./a-z-])(\./)?scripts/(doctor|note|convert|validate|lesson|migrate|statusline|gen-)|@docs@' .agents --exclude=manifest)
check "no Claude-only path, command or tool name" [ -z "$left" ]
[ -z "$left" ] || printf '%s\n' "$left" | cut -c1-200

# Every .agents/ path in the text exists (a trailing slash or wildcard is a folder).
missing=$(cd "$E" && grep -rhoE '\.agents/(skills|kits)/[A-Za-z0-9_./*<>-]+' .agents --exclude=manifest | sed -E 's/[.]+$//' | LC_ALL=C sort -u | while IFS= read -r p; do
  if [[ "$p" == *'<'* || "$p" == *'*'* ]]; then continue; fi
  [ -e "$p" ] || echo "$p"
done)
# skill-generator's example output names skills it would create.
check "every .agents/ path resolves" [ -z "$missing" ]
[ -z "$missing" ] || printf '%s\n' "$missing"
# Relative markdown links and the skill-local folders.
missing=$(cd "$E" && find .agents -name '*.md' | while IFS= read -r f; do
  d=$(dirname "$f")
  grep -oE '\]\((\.\./|references/|templates/|resources/)[^)#]*' "$f" | sed 's/^](//' | while IFS= read -r l; do [ -e "$d/$l" ] || echo "$f -> $l"; done
done)
check "every relative link resolves" [ -z "$missing" ]
[ -z "$missing" ] || printf '%s\n' "$missing"
missing=$(for name in $excluded; do (cd "$E" && grep -rnE "\`/$name( |\`)|/$name([^a-z/-]|\$)" .agents); done)
check "no pointer to a skill that was left out" [ -z "$missing" ]
[ -z "$missing" ] || printf '%s\n' "$missing" | cut -c1-200

echo "== second run, upgrade =="
before=$(snapshot "$E")
so_run "$E"
check "a second run changes nothing" [ "$(snapshot "$E")" = "$before" ]
so_run "$E" --upgrade
check "--upgrade to the same version changes nothing" [ "$(snapshot "$E")" = "$before" ]

# A newer kit: one skill changed, one gone, one new.
NEW="$work/newkit"
mkdir -p "$NEW/scripts"
cp -R install.sh VERSION agent_docs .claude "$NEW/" && cp -R scripts/lib "$NEW/scripts/"
echo "New line from the kit." >> "$NEW/.claude/skills/debug/SKILL.md"
echo "New line from the kit." >> "$NEW/.claude/skills/retro/SKILL.md"
rm -rf "$NEW/.claude/skills/pulse" "$NEW/.claude/skills/web-read"
cp -R "$NEW/.claude/skills/shape-spec" "$NEW/.claude/skills/brand-new"
echo "my edit" >> "$E/.agents/skills/code-retro/SKILL.md"
echo "my edit" >> "$E/.agents/skills/web-read/SKILL.md"
echo "mine" > "$E/.agents/skills/debug/notes.md"
SOURCE="$NEW"
before=$(snapshot "$E")
so_run "$E" --upgrade --dry-run
check "--upgrade --dry-run writes nothing" [ "$(snapshot "$E")" = "$before" ]
so_run "$E"
check "without --upgrade an installed file isn't updated" not grep -q "New line from the kit" "$E/.agents/skills/debug/SKILL.md"
check "and the run says so" has "$OUT" "Run again with --upgrade"
so_run "$E" --upgrade
check "--upgrade updates an untouched file" grep -q "New line from the kit" "$E/.agents/skills/debug/SKILL.md"
check "--upgrade adds a new skill" [ -f "$E/.agents/skills/brand-new/SKILL.md" ]
check "--upgrade removes a skill the kit dropped" [ ! -e "$E/.agents/skills/pulse" ]
check "--upgrade keeps an edited file" eval 'grep -q "my edit" "$E/.agents/skills/code-retro/SKILL.md" && ! grep -q "New line from the kit" "$E/.agents/skills/code-retro/SKILL.md"'
check "and reports it" has "$OUT" "- .agents/skills/code-retro/SKILL.md"
check "--upgrade keeps an edited file of a dropped skill" grep -q "my edit" "$E/.agents/skills/web-read/SKILL.md"
before=$(snapshot "$E")
so_run "$E" --upgrade
check "a repeated --upgrade changes nothing" [ "$(snapshot "$E")" = "$before" ]
check "an edited file is still known as edited" has "$OUT" "- .agents/skills/code-retro/SKILL.md"
SOURCE="$KIT"

echo "== uninstall =="
before=$(snapshot "$E")
so_run "$E" --uninstall --dry-run
check "--uninstall --dry-run removes nothing" [ "$(snapshot "$E")" = "$before" ]
so_run "$E" --uninstall
check "--uninstall keeps only the user's files" [ "$(cd "$E" && find . -type f | LC_ALL=C sort | tr '\n' ' ')" = "./.agents/skills/code-retro/SKILL.md ./.agents/skills/debug/notes.md ./.agents/skills/web-read/SKILL.md " ]
so_run "$E" --uninstall
check "--uninstall without an install fails" [ "$CODE" -ne 0 ]
D=$(fresh); so_run "$D"; so_run "$D" --uninstall
check "--uninstall of an untouched install leaves an empty folder" [ -z "$(ls -A "$D")" ]

# --- a project with its own files ------------------------------------------------
echo "== project with its own AGENTS.md =="
P=$(fresh)
mkdir -p "$P/.claude" "$P/tasks" "$P/.agents/skills/debug" "$P/.agents/skills/mine"
printf '# Our rules\nno newline at the end' > "$P/AGENTS.md"
echo "claude" > "$P/CLAUDE.md"; echo "gemini" > "$P/GEMINI.md"
echo "{}" > "$P/.claude/settings.json"; echo "todo" > "$P/tasks/todo.md"
echo "my debug skill" > "$P/.agents/skills/debug/SKILL.md"; echo "mine" > "$P/.agents/skills/mine/SKILL.md"
cp "$P/AGENTS.md" "$work/agents.orig"
before=$(outside "$P")
so_run "$P"
check "installs" [ "$CODE" -eq 0 ]
check "AGENTS.md is byte-for-byte the same" cmp -s "$P/AGENTS.md" "$work/agents.orig"
check "nothing outside .agents/ changed" [ "$(outside "$P")" = "$before" ]
check "a user skill with a kit name is left alone" [ "$(cat "$P/.agents/skills/debug/SKILL.md")" = "my debug skill" ]
check "nothing was added to its folder" [ "$(ls -A "$P/.agents/skills/debug")" = "SKILL.md" ]
check "the clash is reported" has "$OUT" "- debug (not installed by this kit)"
check "the other skills are installed" [ -f "$P/.agents/skills/open-pr/SKILL.md" ]
all=$(snapshot "$P")
so_run "$P" --upgrade
check "a second run changes nothing" [ "$(snapshot "$P")" = "$all" ]
so_run "$P" --uninstall
check "--uninstall leaves the user's files" [ "$(outside "$P")" = "$before" ]
check "--uninstall leaves the user's skills" [ "$(cd "$P/.agents" && find . -type f | LC_ALL=C sort | tr '\n' ' ')" = "./skills/debug/SKILL.md ./skills/mine/SKILL.md " ]

# --- next to other kits ------------------------------------------------------------
echo "== next to other kits =="
K=$(fresh)
mkdir -p "$K/.claude/hooks" "$K/.agents/skills/design-review" "$K/.agents/kits/design-kit" "$K/.agents/kits/playbook-kit"
printf 'x\n' | tee "$K/DESIGN_MAP.md" "$K/CLAUDE.md" > "$K/.claude/hooks/motion-gate.sh"
echo "design kit's" > "$K/.agents/skills/design-review/SKILL.md"
printf 'abc\t.agents/skills/design-review/SKILL.md\n' > "$K/.agents/kits/design-kit/manifest"
echo "p" > "$K/.agents/kits/playbook-kit/manifest"
for name in note retro scorecard research-retro; do mkdir -p "$K/.agents/skills/$name"; echo "research" > "$K/.agents/skills/$name/SKILL.md"; done
before=$(snapshot "$K")
so_run "$K"
check "installs next to design-kit" [ "$CODE" -eq 0 ]
check "the other kit's skill is left alone" [ "$(cat "$K/.agents/skills/design-review/SKILL.md")" = "design kit's" ]
check "the clash names the owner" has "$OUT" "- design-review (installed by design-kit)"
check "research-kit's skills don't clash" eval 'has "$OUT" "29 skills" && [ -f "$K/.agents/skills/code-retro/SKILL.md" ] && [ "$(cat "$K/.agents/skills/retro/SKILL.md")" = research ]'
all=$(snapshot "$K")
so_run "$K"
check "a second run changes nothing" [ "$(snapshot "$K")" = "$all" ]
so_run "$K" --uninstall
check "--uninstall restores the folder exactly" [ "$(snapshot "$K")" = "$before" ]

# --- unsafe folders and bad flags -----------------------------------------------------
echo "== safety =="
L=$(fresh); mkdir -p "$L/.claude/skills" "$L/.agents"; echo "x" > "$L/.claude/skills/x"
ln -s ../.claude/skills "$L/.agents/skills"
L2=$(fresh); mkdir -p "$L2/.claude/skills"; echo "x" > "$L2/.claude/skills/x"; ln -s .claude "$L2/.agents"
for d in "$L" "$L2"; do
  before=$(snapshot "$d")
  so_run "$d"
  check "stops when $([ "$d" = "$L" ] && echo .agents/skills || echo .agents) links into .claude/" [ "$CODE" -ne 0 ]
  check "and changes nothing" eval '[ "$(snapshot "$d")" = "$before" ] && [ "$(ls "$d/.claude/skills")" = x ]'
done

S=$(fresh); mkdir -p "$S/.agents/skills" "$S/elsewhere"; ln -s ../../elsewhere "$S/.agents/skills/debug"
so_run "$S"
check "skips a skill folder that is a symlink" [ -z "$(ls -A "$S/elsewhere")" ]

M=$(fresh); so_run "$M"; echo "precious" > "$M/keep.txt"
h=$( (sha256sum "$M/keep.txt" 2>/dev/null || shasum -a 256 "$M/keep.txt") | cut -d' ' -f1)
mkdir -p "$M/.agents/skills/mine"; echo mine > "$M/.agents/skills/mine/SKILL.md"   # keeps .agents/skills/.. resolvable
printf '%s\t.agents/skills/../../keep.txt\n%s\tkeep.txt\n' "$h" "$h" >> "$M/.agents/kits/code-kit/manifest"
so_run "$M" --uninstall
check "a manifest path outside .agents/ is ignored" [ -f "$M/keep.txt" ]

Y=$(fresh); so_run "$Y"; mv "$Y/.agents/skills/debug/references" "$Y/shared"; ln -s ../../../shared "$Y/.agents/skills/debug/references"
before=$(ls "$Y/shared")
so_run "$Y" --uninstall
check "doesn't delete through a linked subfolder" eval '[ -n "$before" ] && [ "$(ls "$Y/shared")" = "$before" ]'

I=$(fresh); so_run "$I"; touch "$I/.agents/kits/code-kit/.tmp.4242"; rm "$I/.agents/kits/code-kit/manifest" "$I/.agents/skills/code-retro/SKILL.md"
so_run "$I"
check "picks up a run that stopped before the manifest" not has "$OUT" "Skipped"
check "and completes it" eval '[ -f "$I/.agents/skills/code-retro/SKILL.md" ] && [ -z "$(find "$I" -name ".tmp.*")" ]'

U=$(fresh); (cd "$U" && bash "$KIT/install.sh" --local "$KIT" && bash scripts/convert.sh skills) </dev/null >/dev/null 2>&1
before=$(outside "$U"); all=$(snapshot "$U")
so_run "$U"; so_run "$U" --upgrade
check "next to a full install: nothing outside .agents/ changes" eval '[ "$CODE" -eq 0 ] && [ "$(outside "$U")" = "$before" ]'
check "and convert.sh's skills are left alone" has "$OUT" "- debug (exported earlier by scripts/convert.sh"
so_run "$U" --uninstall
check "and --uninstall restores the folder exactly" [ "$(snapshot "$U")" = "$all" ]

F=$(fresh)
for flags in "--profile strict" "--wiki" "--diff" "--template go" "--upgrade --uninstall"; do
  # shellcheck disable=SC2086
  so_run "$F" $flags
  check "--skills-only $flags is refused" eval '[ "$CODE" -ne 0 ] && [ -z "$(ls -A "$F")" ]'
done
for flag in --dry-run --uninstall; do
  (cd "$F" && bash "$KIT/install.sh" --local "$KIT" $flag) </dev/null >/dev/null 2>&1; CODE=$?
  check "$flag without --skills-only is refused" eval '[ "$CODE" -ne 0 ] && [ -z "$(ls -A "$F")" ]'
done
C=$(fresh); (cd "$C" && bash "$KIT/bin/cli.sh" init --skills-only) </dev/null >/dev/null 2>&1
check "works through the npx entry point" [ -f "$C/.agents/skills/debug/SKILL.md" ]

# --- convert.sh and gen-agents-md.sh -----------------------------------------------------
echo "== exporters keep the project's own files =="
X=$(fresh); (cd "$X" && bash "$KIT/install.sh" --local "$KIT") </dev/null >/dev/null 2>&1
mkdir -p "$X/.agents/skills/debug" "$X/elsewhere"; echo "mine" > "$X/.agents/skills/debug/SKILL.md"
touch "$X/elsewhere/.cck-generated" "$X/elsewhere/file"; ln -s ../../elsewhere "$X/.agents/skills/linked"
for run in first second; do
  OUT=$(cd "$X" && bash scripts/convert.sh skills 2>&1)
  check "convert skills, $run run: the user's skill survives" eval '[ "$(cat "$X/.agents/skills/debug/SKILL.md")" = mine ] && [ ! -e "$X/.agents/skills/debug/.cck-generated" ]'
  check "convert skills, $run run: warns" has "$OUT" "didn't create them: debug"
done
check "convert skills doesn't delete through a symlink" [ -f "$X/elsewhere/file" ]
check "convert skills still exports the rest" [ -f "$X/.agents/skills/retro/.cck-generated" ]

(cd "$X" && bash scripts/gen-agents-md.sh) >/dev/null 2>&1
check "gen-agents-md creates AGENTS.md" grep -q "GENERATED FILE" "$X/AGENTS.md"
(cd "$X" && bash scripts/gen-agents-md.sh) >/dev/null 2>&1
check "gen-agents-md refreshes its own file" [ $? -eq 0 ]
mkdir -p "$X/src/api" "$X/src/web"; echo "api" > "$X/src/api/CLAUDE.md"; echo "web" > "$X/src/web/CLAUDE.md"; echo "own" > "$X/src/api/AGENTS.md"
(cd "$X" && bash scripts/gen-agents-md.sh) >/dev/null 2>&1
check "a nested AGENTS.md of the project is kept" [ "$(cat "$X/src/api/AGENTS.md")" = "own" ]
check "the other nested one is generated" grep -q "GENERATED from" "$X/src/web/AGENTS.md"
echo "# Our rules" > "$X/AGENTS.md"; before=$(snapshot "$X")
for cmd in "gen-agents-md.sh" "convert.sh agents-md" "convert.sh codex"; do
  # shellcheck disable=SC2086
  OUT=$(cd "$X" && bash scripts/$cmd 2>&1); CODE=$?
  check "$cmd stops at the project's AGENTS.md" eval '[ "$CODE" -ne 0 ] && has "$OUT" "--force"'
  check "$cmd changed nothing" [ "$(snapshot "$X")" = "$before" ]
done
OUT=$(cd "$X" && bash scripts/convert.sh all 2>&1); CODE=$?
check "convert.sh all exports the rest and leaves AGENTS.md alone" eval '[ "$CODE" -eq 0 ] && grep -q "Protected" "$X/.cursor/rules/agentic-code-kit.mdc" && [ "$(cat "$X/AGENTS.md")" = "# Our rules" ] && has "$OUT" "AGENTS.md: left alone"'
mkdir -p "$X/.agents/skills/interrupted"; touch "$X/.agents/skills/interrupted/.cck-generated"
(cd "$X" && bash scripts/convert.sh skills) >/dev/null 2>&1
check "a half-finished export is swept" [ ! -e "$X/.agents/skills/interrupted" ]
(cd "$X" && bash "$KIT/bin/cli.sh" generate agents-md --force) >/dev/null 2>&1
check "--force replaces it" grep -q "GENERATED FILE" "$X/AGENTS.md"
rm "$X/AGENTS.md"; ln -s CLAUDE.md "$X/AGENTS.md"; cp "$X/CLAUDE.md" "$work/claude.orig"
(cd "$X" && bash scripts/gen-agents-md.sh) >/dev/null 2>&1
check "an AGENTS.md linked to CLAUDE.md stops it" [ $? -ne 0 ]
(cd "$X" && bash scripts/convert.sh agents-md --force) >/dev/null 2>&1
check "--force doesn't write through the link" eval 'cmp -s "$X/CLAUDE.md" "$work/claude.orig" && [ ! -L "$X/AGENTS.md" ]'

echo ""
if [ "$FAILS" -gt 0 ]; then echo "test-skills-only: $FAILS failed"; exit 1; fi
echo "test-skills-only: all passed"
