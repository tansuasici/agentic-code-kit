#!/usr/bin/env bash
#
# skills-only.sh — `install.sh --skills-only`: the kit's skills for agents other
# than Claude Code (Codex, Antigravity, anything that reads .agents/skills/).
#
# Sourced by install.sh, which provides DEST, CLONE_DIR, KIT_VERSION, file_hash
# and the info/ok/warn/error helpers. Entry points: skills_only_install and
# skills_only_uninstall; both honour DRY_RUN.
#
# Writes only under:
#   .agents/skills/<skill>/     the skills, reworded by skills-only.sed
#   .agents/kits/code-kit/      the docs, agent briefs and shared blocks they
#                               read, VERSION, and the manifest
#
# The manifest ("<sha256><TAB><path>") records what the kit wrote. A file whose
# hash no longer matches was edited by the user: it is never overwritten or
# removed. A skill folder the manifest doesn't list belongs to the user or to
# another kit: it is skipped, whatever its name.
#

SO_KIT_DIR=".agents/kits/code-kit"
SO_MANIFEST="$SO_KIT_DIR/manifest"

# "<skill>|<why it can't work without Claude Code or a full install>"
SO_EXCLUDED=(
  "capabilities|lists the hooks, agents and settings under .claude/"
  "lesson-refresh|maintains the tasks/lessons/ archive a full install sets up"
  "lesson-resurface|searches the tasks/lessons/ archive a full install sets up"
  "mcp-audit|audits the allowlist the mcp-gate hook enforces"
  "note|writes a journal only the session hooks read back"
  "scorecard|reads the log the SessionEnd hook writes"
  "verification-status|reads the ledger the quality-gate hook writes"
)

# "<skill>|<name here>" — skill names another Claude kit uses too. All kits share
# .agents/skills/, so these get a kit prefix whatever else is installed.
# skills-only.sed rewrites the mentions. (note and scorecard clash as well, but
# are left out above.)
SO_RENAMED=(
  "retro|code-retro"
)

# so_name <skill> — the name it is installed under.
so_name() {
  local e
  for e in "${SO_RENAMED[@]}"; do
    if [ "${e%%|*}" = "$1" ]; then echo "${e#*|}"; return 0; fi
  done
  echo "$1"
}

so_is_excluded() {
  local e
  for e in "${SO_EXCLUDED[@]}"; do
    [ "${e%%|*}" = "$1" ] && return 0
  done
  return 1
}

# so_adapt <src> <dest> — copy a text file through the rewording rules.
so_adapt() {
  mkdir -p "$(dirname "$2")"
  sed -E -f "$CLONE_DIR/scripts/lib/skills-only.sed" "$1" > "$2"
}

# so_portable_frontmatter <file> <name> — keep only name (set to <name>) and description.
so_portable_frontmatter() {
  awk -v name="$2" '
    NR == 1 && $0 == "---" { fm = 1; print; next }
    fm && $0 == "---"      { fm = 0; print; next }
    fm && /^name:/ { print "name: " name; next }
    fm && !/^description:/ { next }
    { print }
  ' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
}

# so_stage <dir> — build everything the kit would install under <dir>.
so_stage() {
  local out="$1" kit="$1/$SO_KIT_DIR" dir name as f
  mkdir -p "$kit"
  for dir in "$CLONE_DIR"/.claude/skills/*/; do
    name=$(basename "$dir")
    case "$name" in _*) continue ;; esac
    if [ ! -f "$dir/SKILL.md" ] || so_is_excluded "$name"; then continue; fi
    as=$(so_name "$name")
    while IFS= read -r f; do
      so_adapt "$f" "$out/.agents/skills/$as/${f#"$dir"}"
    done < <(find "$dir" -type f ! -name .DS_Store)
    so_portable_frontmatter "$out/.agents/skills/$as/SKILL.md" "$as"
  done

  for name in mode-detection security-fp-precedents; do
    so_adapt "$CLONE_DIR/.claude/skills/_shared/blocks/$name.md" "$kit/blocks/$name.md"
  done
  # Without the Handoff section: that file is folded and cleared by hooks.
  for name in planner security-reviewer devils-advocate; do
    so_adapt "$CLONE_DIR/.claude/agents/$name.md" "$kit/agents/$name.md"
    awk '/^## /{ skip = ($0 == "## Handoff") } !skip' "$kit/agents/$name.md" > "$kit/agents/$name.tmp"
    mv "$kit/agents/$name.tmp" "$kit/agents/$name.md"
  done
  so_adapt "$CLONE_DIR/agent_docs/architecture-language.md" "$kit/agent_docs/architecture-language.md"
  # Only the section the skills point to.
  awk '/^### /{ on = ($0 == "### Team Playbook") } /^## /{ on = 0 } on' "$CLONE_DIR/agent_docs/conventions.md" > "$kit/playbook.tmp"
  so_adapt "$kit/playbook.tmp" "$kit/playbook.adapted"
  { printf '# Code Conventions\n\n'; cat -s "$kit/playbook.adapted" | sed -e '$ { /^$/d; }' -e 's/^### /## /'; } > "$kit/agent_docs/conventions.md"
  rm -f "$kit/playbook.tmp" "$kit/playbook.adapted"
  # Only the plan template: the rest of workflow.md is about Claude Code sessions.
  awk '
    /^```/ { fence = !fence }
    !fence && /^## / { on = ($0 == "## Plan Template") }
    !fence && /^---$/ { next }
    on
  ' "$CLONE_DIR/agent_docs/workflow.md" > "$kit/plan.tmp"
  so_adapt "$kit/plan.tmp" "$kit/plan.adapted"
  {
    printf '# Workflow\n\n'
    printf 'The skills write plans to `tasks/todo.md`. If the project tracks its work somewhere else (its AGENTS.md says so), use that instead.\n\n'
    cat "$kit/plan.adapted"
  } > "$kit/agent_docs/workflow.md"
  rm -f "$kit/plan.tmp" "$kit/plan.adapted"
  printf '%s\n' "$KIT_VERSION" > "$kit/VERSION"
}

# so_manifest_hash <rel> — the hash the kit last wrote at <rel>, or nothing.
so_manifest_hash() {
  [ -f "$DEST/$SO_MANIFEST" ] || return 0
  awk -F'\t' -v p="$1" '!/^#/ && $2 == p { print $1; exit }' "$DEST/$SO_MANIFEST"
}

# so_manifest_paths — the recorded paths. The file sits in the project, so a path
# that points anywhere else is ignored: it must never lead to a delete out there.
so_manifest_paths() {
  [ -f "$DEST/$SO_MANIFEST" ] || return 0
  awk -F'\t' '!/^#/ && NF == 2 && $2 ~ /^\.agents\/(skills|kits\/code-kit)\/./ && $2 !~ /(^|\/)\.\.(\/|$)/ { print $2 }' "$DEST/$SO_MANIFEST"
}

# so_through_link <rel> — is a folder on the way to <rel> a symlink? Writing or
# deleting through it would touch files outside .agents/.
so_through_link() {
  local dir
  dir=$(dirname "$1")
  while [ "$dir" != "." ]; do
    [ -L "$DEST/$dir" ] && return 0
    dir=$(dirname "$dir")
  done
  return 1
}

# so_check_roots — stop before any change if .agents or its folders can't be used.
so_check_roots() {
  local d
  for d in .agents .agents/skills .agents/kits "$SO_KIT_DIR"; do
    if [ -L "$DEST/$d" ]; then
      error "$d is a symlink, so this would change files outside .agents/. Nothing was changed."
    elif [ -e "$DEST/$d" ] && [ ! -d "$DEST/$d" ]; then
      error "$d exists and is not a folder. Nothing was changed."
    fi
  done
  [ -n "$(hash_tool)" ] || error "No sha256 tool found (sha256sum, shasum or python3). Nothing was changed."
}

# so_skill_is_ours <staged_dir> <name> — may the kit write into this skill's folder?
# Yes if it doesn't exist, if the manifest lists it, or if everything in it is
# exactly what the kit would write (a run that stopped before the manifest).
so_skill_is_ours() {
  local dir="$DEST/.agents/skills/$2" f
  [ -L "$dir" ] && return 1
  [ -e "$dir" ] || return 0
  [ -d "$dir" ] || return 1
  if so_manifest_paths | awk -v p=".agents/skills/$2/" 'index($0, p) == 1 { found = 1 } END { exit !found }'; then
    return 0
  fi
  while IFS= read -r f; do
    cmp -s "$f" "$1/.agents/skills/$2/${f#"$dir"/}" || return 1
  done < <(find "$dir" ! -type d ! -name .DS_Store)
  return 0
}

# so_skill_owner <name> — who has the folder, as far as the manifests say.
so_skill_owner() {
  local m
  if [ -f "$DEST/.agents/skills/$1/.cck-generated" ]; then
    echo "exported earlier by scripts/convert.sh; delete the folder to install this version"
    return 0
  fi
  for m in "$DEST"/.agents/kits/*/manifest*; do
    if [ ! -f "$m" ] || [ "$m" = "$DEST/$SO_MANIFEST" ]; then continue; fi
    if awk -v p=".agents/skills/$1/" 'index($0, p) { found = 1 } END { exit !found }' "$m"; then
      echo "installed by $(basename "$(dirname "$m")")"
      return 0
    fi
  done
  echo "not installed by this kit"
}

# so_list <title> <items…>
so_list() {
  local title="$1" item
  shift
  [ $# -gt 0 ] || return 0
  echo ""
  warn "$title"
  for item in "$@"; do echo "       - $item"; done
}

# so_prune_dirs <rel> — remove the folders above <rel> that are now empty.
so_prune_dirs() {
  local dir
  dir=$(dirname "$1")
  while [ "$dir" != "." ]; do
    rmdir "$DEST/$dir" 2>/dev/null || return 0
    dir=$(dirname "$dir")
  done
}

so_print_excluded() {
  local e
  echo ""
  info "Installed under another name, because two Claude kits use it: $(printf '%s\n' "${SO_RENAMED[@]}" | sed 's/|/ → /')"
  info "Left out, because they need Claude Code or the full install:"
  for e in "${SO_EXCLUDED[@]}"; do echo "       - ${e%%|*}: ${e#*|}"; done
}

skills_only_install() {
  local stage rel src dest want have was name tmp skills=0
  local added=0 updated=0 unchanged=0 removed=0
  local entries=() clashes=() edited=() pending=() stale=()

  so_check_roots
  stage=$(mktemp -d)
  SO_STAGE="$stage"   # install.sh's cleanup removes it
  so_stage "$stage"

  for src in "$stage"/.agents/skills/*/; do
    name=$(basename "$src")
    if so_skill_is_ours "$stage" "$name"; then
      skills=$((skills + 1))
    else
      clashes+=("$name ($(so_skill_owner "$name"))")
      rm -rf "$stage/.agents/skills/$name"
    fi
  done

  while IFS= read -r rel; do
    src="$stage/$rel"; dest="$DEST/$rel"
    want=$(file_hash "$src")
    was=$(so_manifest_hash "$rel")
    if so_through_link "$rel" || [ -L "$dest" ] || { [ -e "$dest" ] && [ ! -f "$dest" ]; }; then
      edited+=("$rel")
      [ -z "$was" ] || entries+=("$was"$'\t'"$rel")
      continue
    fi
    if [ ! -e "$dest" ]; then
      added=$((added + 1))
    else
      have=$(file_hash "$dest")
      if [ "$have" = "$want" ]; then
        unchanged=$((unchanged + 1))
        entries+=("$want"$'\t'"$rel")
        continue
      elif [ "$have" != "$was" ]; then
        edited+=("$rel")
        [ -z "$was" ] || entries+=("$was"$'\t'"$rel")
        continue
      elif [ "$UPGRADE" != true ]; then
        pending+=("$rel")
        entries+=("$was"$'\t'"$rel")
        continue
      fi
      updated=$((updated + 1))
    fi
    entries+=("$want"$'\t'"$rel")
    if [ "$DRY_RUN" != true ]; then
      # Not beside the target: a leftover there would look like the user's file.
      mkdir -p "$(dirname "$dest")" "$DEST/$SO_KIT_DIR"
      tmp="$DEST/$SO_KIT_DIR/.tmp.$$"
      cp "$src" "$tmp"
      mv "$tmp" "$dest"
    fi
  done < <(cd "$stage" && find .agents -type f | LC_ALL=C sort)

  # Files an earlier version installed and this one doesn't.
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    if [ -f "$stage/$rel" ]; then continue; fi
    was=$(so_manifest_hash "$rel")
    dest="$DEST/$rel"
    if so_through_link "$rel" || [ -L "$dest" ]; then stale+=("$rel"); continue; fi
    [ -f "$dest" ] || continue
    if [ "$(file_hash "$dest")" != "$was" ]; then
      stale+=("$rel")
    elif [ "$UPGRADE" != true ]; then
      pending+=("$rel (no longer in the kit)")
      entries+=("$was"$'\t'"$rel")
    else
      removed=$((removed + 1))
      if [ "$DRY_RUN" != true ]; then
        rm -f "$dest"
        so_prune_dirs "$rel"
      fi
    fi
  done < <(so_manifest_paths)

  if [ "$DRY_RUN" != true ]; then
    tmp="$DEST/$SO_KIT_DIR/.tmp.$$"
    rm -f "${DEST:?}/$SO_KIT_DIR"/.tmp.*   # from a run that was stopped
    {
      echo "# Agentic Code Kit --skills-only: what the kit wrote, as sha256<TAB>path. Don't edit."
      printf '%s\n' "${entries[@]}" | LC_ALL=C sort -t"$(printf '\t')" -k2
    } > "$tmp"
    if cmp -s "$tmp" "$DEST/$SO_MANIFEST"; then rm -f "$tmp"; else mv "$tmp" "$DEST/$SO_MANIFEST"; fi
  fi

  echo ""
  if [ "$DRY_RUN" = true ]; then
    info "Dry run, nothing was changed. Files: $added to add, $updated to update, $removed to remove, $unchanged unchanged"
  else
    ok "$skills skills in .agents/skills/. Files: $added added, $updated updated, $removed removed, $unchanged unchanged"
  fi
  so_list "Skipped: a skill folder with this name is already there and was left alone:" ${clashes[@]+"${clashes[@]}"}
  so_list "Kept with your edits. To get the kit's version, delete the file and run this again:" ${edited[@]+"${edited[@]}"}
  so_list "No longer in the kit, but you edited them, so they stay and are yours now:" ${stale[@]+"${stale[@]}"}
  so_list "This kit version has changes to these. Run again with --upgrade to apply them:" ${pending[@]+"${pending[@]}"}
  so_print_excluded
}

skills_only_uninstall() {
  local rel dest removed=0 kept=()
  so_check_roots
  if [ ! -f "$DEST/$SO_MANIFEST" ]; then
    error "No --skills-only install here ($SO_MANIFEST not found). Nothing was changed."
  fi
  while IFS= read -r rel; do
    dest="$DEST/$rel"
    if so_through_link "$rel" || [ -L "$dest" ]; then kept+=("$rel"); continue; fi
    [ -f "$dest" ] || continue
    if [ "$(file_hash "$dest")" != "$(so_manifest_hash "$rel")" ]; then
      kept+=("$rel")
      continue
    fi
    removed=$((removed + 1))
    if [ "$DRY_RUN" != true ]; then
      rm -f "$dest"
      so_prune_dirs "$rel"
    fi
  done < <(so_manifest_paths)
  echo ""
  if [ "$DRY_RUN" = true ]; then
    info "Dry run, nothing was changed. Files to remove: $removed"
  else
    rm -f "${DEST:?}/$SO_MANIFEST" "${DEST:?}/$SO_KIT_DIR"/.tmp.*
    so_prune_dirs "$SO_MANIFEST"
    ok "Removed $removed files"
  fi
  so_list "Kept, because you edited them:" ${kept[@]+"${kept[@]}"}
}
