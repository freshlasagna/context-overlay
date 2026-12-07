#!/bin/sh
# Sets feed.sh as the status line command in every Claude settings file that now runs Orca's
# claude-statusline.sh. Each file is backed up first. Safe to run again. Undo: sh restore.sh
set -u
script_dir=$(cd -P "$(dirname "$0")" && pwd -P) || exit 1
. "$script_dir/settings-lib.sh"

[ -x "$feed" ] || die "$feed is missing or not executable; nothing changed."
# The command wraps the path in double quotes, which cannot protect the first four; the index, which
# records the command, cannot hold the last two.
case $feed in
*'"'* | *'$'* | *'`'* | *'\'* | *"$tab"* | *"$newline"*)
  die "The path $feed has a character that a quoted command or the backup list cannot hold; nothing changed."
  ;;
esac

# build_settings <original> <result>: the original with only the status line command replaced.
build_settings() {
  jq --arg command "$feed_command" '.statusLine.command = $command' "$1" >"$2" &&
    is_settings_json "$2" &&
    same_json 'del(.statusLine.command)' "$1" "$2" &&
    jq -e --arg command "$feed_command" '.statusLine.command == $command' "$2" >/dev/null
}

# record <settings file> <backup> <checksum>: adds the pair, and the command being installed, to the index.
record() {
  : >"$work/index.old" &&
    { [ ! -f "$index" ] || cat "$index" >"$work/index.old"; } &&
    cp "$work/index.old" "$work/index.new" &&
    printf '%s\t%s\t%s\t%s\n' "$1" "${2##*/}" "$3" "$feed_command" >>"$work/index.new" &&
    replace_index "$work/index.new"
}

# Replaces the command in one file. The new content is built from the backup, and the file is only
# replaced if it still matches that backup.
swap_command() {
  found=$1
  real=$2
  back_up "$real" || {
    abandon "$found could not be backed up in $backups; left as it was."
    return
  }
  build_settings "$backup" "$work/new.json" || {
    abandon "the new settings for $found could not be built; left as it was."
    return
  }
  stage "$real" "$work/new.json" || {
    abandon "no new file could be written beside $real; left as it was."
    return
  }
  # Recorded before the file is replaced, so that an interrupted run can still be undone.
  sum=$(checksum "$staged") && record "$real" "$backup" "$sum" || {
    abandon "the backup of $found could not be recorded; left as it was."
    return
  }
  if commit_staged "$real" "$backup"; then
    changed=$((changed + 1))
    say "Changed: $found (backup: $backup)"
  elif replace_index "$work/index.old"; then
    abandon "$found changed while being updated, or could not be replaced; left as it was. Run again."
  else
    # The index still names this backup, so it is kept.
    discard_staged
    problem "$found was left as it was, and $index could not be tidied."
  fi
}

install_into() {
  if ! is_settings_json "$2"; then
    problem "$1 is not valid JSON; left as it was."
  elif jq -e --arg command "$feed_command" '.statusLine.command? == $command' "$2" >/dev/null 2>&1; then
    say "Already set: $1"
  elif jq -e '.statusLine.command? | type == "string" and contains("claude-statusline.sh")' "$2" >/dev/null 2>&1; then
    case $2 in
    *"$tab"* | *"$newline"*) problem "$1 has a tab or line break in its path; left as it was." ;;
    *)
      if [ -w "$2" ]; then
        swap_command "$1" "$2"
      else
        problem "$1 is not writable; left as it was."
      fi
      ;;
    esac
  fi
}

for_each_settings_file install_into

if [ "$changed" -eq 0 ]; then
  say 'Nothing changed.'
else
  say "$changed file(s) changed. Undo with: sh \"$script_dir/restore.sh\""
fi
exit "$failed"
