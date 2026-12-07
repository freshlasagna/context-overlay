#!/bin/sh
# Undoes install.sh. A settings file unchanged since install gets its backup back byte for byte. One
# edited since then gets only its original status line back and keeps the later edits, and only if its
# command is still the one install wrote. Each file is backed up before it is changed.
set -u
script_dir=$(cd -P "$(dirname "$0")" && pwd -P) || exit 1
. "$script_dir/settings-lib.sh"

# Drops a settings file's lines from the index once it is restored, so a later run cannot undo newer changes.
forget() {
  SETTINGS=$1 awk -F '\t' '$1 != ENVIRON["SETTINGS"]' "$index" >"$work/index.new" &&
    replace_index "$work/index.new" ||
    problem "$1 is restored, but it could not be removed from $index."
}

# replace_settings <recorded path> <real file> <content file> <what was done>
# The file as it is now is backed up first. That copy is not an original, so the index does not list it.
replace_settings() {
  back_up "$work/current.json" -before-restore || {
    abandon "$1 could not be backed up in $backups; left as it was."
    return
  }
  if stage "$2" "$3" && commit_staged "$2" "$work/current.json"; then
    changed=$((changed + 1))
    say "$4: $1 (before this: $backup)"
    forget "$1"
  else
    abandon "$1 changed while being restored, or could not be replaced; left as it was. Run again."
  fi
}

# build_settings <current> <backup> <result>: the current settings with the backup's status line.
build_settings() {
  jq --slurpfile original "$2" '.statusLine = $original[0].statusLine' "$1" >"$3" &&
    is_settings_json "$3" &&
    same_json 'del(.statusLine)' "$1" "$3" &&
    same_json '.statusLine' "$2" "$3"
}

# restore_status_line <recorded path> <real file> <original> <command install wrote>
# The file was edited after install: only the status line goes back, and only while it is still ours.
restore_status_line() {
  if ! is_settings_json "$work/current.json"; then
    problem "$1 changed since install and is not valid JSON; left as it was. Its backup is $3."
  elif same_json '.statusLine' "$work/current.json" "$3"; then
    say "Left alone, its status line is already the original: $1"
    forget "$1"
  elif ! jq -e --arg command "$4" '.statusLine.command? == $command' "$work/current.json" >/dev/null 2>&1; then
    say "Left as it is, its status line is no longer the one install.sh set: $1 (the original is in $3)"
  elif build_settings "$work/current.json" "$3" "$work/new.json"; then
    replace_settings "$1" "$2" "$work/new.json" 'Restored the status line only, later edits kept'
  else
    problem "the restored settings for $1 could not be built; left as it was. Its backup is $3."
  fi
}

# Restores one file from its latest line in the index.
restore_file() {
  recorded=$1
  SETTINGS=$recorded awk -F '\t' '$1 == ENVIRON["SETTINGS"] { line = $0 } END { print line }' "$index" >"$work/line"
  IFS=$tab read -r _ name installed_sum installed_command <"$work/line"
  original=$backups/$name
  if [ -z "$name" ] || ! is_settings_json "$original" ||
    ! jq -e '.statusLine.command? | type == "string" and contains("claude-statusline.sh")' "$original" >/dev/null 2>&1; then
    problem "the backup for $recorded is missing or damaged ($original); left as it was."
  elif ! real=$(resolve_file "$recorded"); then
    problem "$recorded is gone or unreadable; nothing restored. Its backup is $original."
  elif [ ! -w "$real" ] || ! cp "$real" "$work/current.json"; then
    problem "$recorded cannot be read and written; left as it was."
  elif cmp -s "$work/current.json" "$original"; then
    say "Already the original: $recorded"
    forget "$recorded"
  elif [ "$(checksum "$work/current.json")" = "$installed_sum" ]; then
    replace_settings "$recorded" "$real" "$original" 'Restored'
  else
    restore_status_line "$recorded" "$real" "$original" "$installed_command"
  fi
}

# A settings file can run feed.sh without a record, for example when it was copied from a changed one.
report_leftover() {
  if jq -e --arg command "$feed_command" '.statusLine.command? == $command' "$2" >/dev/null 2>&1; then
    problem "$1 still runs feed.sh. Set its status line by hand."
  fi
}

if [ -s "$index" ]; then
  awk -F '\t' 'NF && !seen[$1]++ { print $1 }' "$index" >"$work/targets" || die "Could not read $index; nothing changed."
  while IFS= read -r target <&3; do
    restore_file "$target"
  done 3<"$work/targets"
else
  say "Nothing to restore: no changes are recorded in $index."
fi
for_each_settings_file report_leftover

say "$changed file(s) restored."
exit "$failed"
