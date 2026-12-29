#!/usr/bin/env bash
#
# known-files.sh — find files an earlier kit wrote without recording them
#
# Sourced by install.sh and by uninstall.sh (when it runs from a copy of the kit).
# Both provide DEST and hash_files.
#

# known_files <list> <record> — "<sha256><TAB><path>" for each file here that the
# record (.kit-baseline) doesn't list but that is byte for byte what some kit up to
# v1.33.1 shipped at that path (<list>, shipped-hashes.txt). Those installs recorded
# less than they wrote, or nothing. Anything else without an entry is the user's and
# is never replaced or removed.
known_files() {
  local list="$1" record="$2" rel hashes paths=() shipped=()
  [ -f "$list" ] || return 0
  [ -f "$record" ] || record=/dev/null
  while IFS=$'\t' read -r rel hashes; do
    [ -f "$DEST/$rel" ] || continue
    # A project's own VERSION can read just like the kit's; only an install says it isn't.
    if [ "$rel" = VERSION ] && [ ! -f "$DEST/.kit-manifest" ]; then continue; fi
    paths+=("$rel")
    shipped+=("$rel $hashes ")
  done < <(awk -F'\t' '{ sub(/\r$/, "") } FILENAME == ARGV[1] { if (!/^#/) done[$2] = 1; next } !/^#/ && !($1 in done)' "$record" "$list")
  [ "${#paths[@]}" -gt 0 ] || return 0
  { printf '%s\n' "${shipped[@]}"; echo; printf '%s\0' "${paths[@]}" | hash_files; } | awk -F'\t' '
    $0 == "" { got = 1; next }
    !got { i = index($0, " "); all[substr($0, 1, i - 1)] = all[substr($0, 1, i - 1)] substr($0, i); next }
    index(all[$2], " " substr($1, 1, 16) " ") { print }'
}
