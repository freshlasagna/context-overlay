#!/bin/sh
# Tests for install.sh and restore.sh. Run: sh tests/test-install.sh
# Every run gets its own temp HOME, in a path containing a space; the real settings files are never touched.

repo=$(cd "$(dirname "$0")/.." && pwd -P) || exit 1
base=$(mktemp -d "${TMPDIR:-/tmp}/test-install.XXXXXX") || exit 1
base=$(cd "$base" && pwd -P) || exit 1
trap 'chmod -R u+w "$base" 2>/dev/null; rm -rf "$base"' EXIT
trap 'exit 1' HUP INT TERM
# A second guard: even a run that forgot to set HOME could not reach the real one.
HOME="$base/no home"
export HOME
root="$base/with space"
code="$root/code dir"
mkdir -p "$code"
for script in install.sh restore.sh settings-lib.sh feed.sh; do
  cp -p "$repo/$script" "$code/$script" 2>/dev/null
done
new_command="\"$code/feed.sh\""
orca_command='/bin/sh "$HOME/.orca/agent-hooks/claude-statusline.sh"'
tab_character=$(printf '\t')

passed=0
failed=0

# check <description> <command...>
check() {
  description=$1
  shift
  if "$@" >/dev/null 2>&1; then
    passed=$((passed + 1))
    printf 'PASS  %s: %s\n' "$case_name" "$description"
  else
    failed=$((failed + 1))
    printf 'FAIL  %s: %s\n' "$case_name" "$description"
  fi
}

# new_case <name>: a fresh, empty HOME.
new_case() {
  case_name=$1
  case_dir=$(mktemp -d "$root/case.XXXXXX") || exit 1
  home="$case_dir/home dir"
  scratch="$case_dir/tmp dir"
  original="$case_dir/original"
  fake_bin="$case_dir/bin"
  out="$case_dir/output"
  backups="$home/.context-overlay/backups"
  profiles="$home/Library/Application Support/orca/claude-profiles"
  claude="$home/.claude/settings.json"
  one="$profiles/one/home/settings.json"
  two="$profiles/two/home/settings.json"
  bare="$profiles/bare/home/settings.json"
  mkdir -p "$home" "$scratch" "$original" "$fake_bin"
}

# write_orca_settings <file> <label>: odd spacing, so only a true byte copy can match the original.
write_orca_settings() {
  mkdir -p "$(dirname "$1")"
  cat >"$1" <<EOF
{ "label": "$2",
    "env": {"TOKEN": "made-up-secret-$2", "BIG": 12345678901234567890},
  "statusLine": {"type": "command", "command": $(printf '%s' "$orca_command" | jq -Rs .), "padding": 0},
  "permissions": {"allow": ["Bash(ls:*)"], "deny": []}   }

EOF
}

# The four files of the brief: three with Orca's status line, one profile without any.
four_files() {
  write_orca_settings "$claude" claude
  write_orca_settings "$one" one
  write_orca_settings "$two" two
  mkdir -p "$(dirname "$bare")"
  printf '{"label":"bare",   "env":{}}\n' >"$bare"
  cp "$claude" "$original/claude"
  cp "$one" "$original/one"
  cp "$two" "$original/two"
  cp "$bare" "$original/bare"
}

# run <script> [NAME=value...]: runs it under the temp HOME; output (both streams) goes to "$out".
run() {
  script=$1
  shift
  env HOME="$home" TMPDIR="$scratch" "$@" /bin/sh "$code/$script" >"$out" 2>&1
  status=$?
}

# The backups restore.sh makes of the files it is about to change.
restore_backup_count() {
  find "$backups" -type f -name '*-before-restore.json' 2>/dev/null | wc -l | tr -d ' '
}

# check_restore_backup <name> <copy of the file as it was before restore>
check_restore_backup() {
  saved='no such backup'
  for candidate in "$backups/"*-before-restore.json; do
    if cmp -s "$2" "$candidate"; then saved=$candidate; fi
  done
  check "$1 was backed up as it was before restore" test -f "$saved"
  check "$1 pre-restore backup is mode 600" test "$(mode_of "$saved" 2>/dev/null)" = 600
  check "$1 pre-restore backup path is printed" grep -qF "$saved" "$out"
  check "$1 pre-restore backup is not listed in the index" test "$(grep -cF "${saved##*/}" "$backups/index.tsv")" -eq 0
}

run_with_fakes() {
  run "$1" PATH="$fake_bin:$PATH"
}

# fake <tool>: reads the body of a stand-in for that tool from stdin.
fake() {
  {
    printf '#!/bin/sh\n'
    cat
  } >"$fake_bin/$1"
  chmod +x "$fake_bin/$1"
}

mode_of() {
  /usr/bin/stat -f '%Lp' "$1"
}

backup_count() {
  find "$backups" -type f -name '*.json' 2>/dev/null | wc -l | tr -d ' '
}

# Temp files left behind anywhere in the case folder.
leftover_count() {
  find "$home" "$scratch" \( -name '.context-overlay.*' -o -name '.index.*' -o -name 'context-overlay.*' \) 2>/dev/null |
    wc -l | tr -d ' '
}

uses_feed() {
  jq -e --arg command "$new_command" '.statusLine.command == $command' "$1"
}

# same_apart_from <jq filter> <file> <file>
same_apart_from() {
  jq -en --slurpfile a "$2" --slurpfile b "$3" "(\$a[0] | $1) == (\$b[0] | $1)"
}

# edit <file> <jq filter>: a later change by the user, written in place.
edit() {
  jq "$2" "$1" >"$case_dir/edited" && cat "$case_dir/edited" >"$1"
}

check_untouched() {
  check "$2 is byte for byte as it was" cmp "$original/$1" "$3"
}

check_failed_cleanly() {
  check 'exits non-zero' test "$status" -ne 0
  check 'says something' test -s "$out"
  check 'leaves no temp file behind' test "$(leftover_count)" -eq 0
}

case_name='script files'
for script in install.sh restore.sh; do
  check "$script is executable" test -x "$repo/$script"
  check "$script starts with #!/bin/sh" test "$(head -n 1 "$repo/$script" 2>/dev/null)" = '#!/bin/sh'
done

new_case 'install'
four_files
run install.sh
check 'exits 0' test "$status" -eq 0
for name in claude one two; do
  eval "file=\$$name"
  check "$name gets the quoted feed.sh path" uses_feed "$file"
  check "$name keeps every other key" same_apart_from 'del(.statusLine.command)' "$original/$name" "$file"
  check "$name is named in the output" grep -qF "$file" "$out"
  check "$name keeps a big number as written" grep -qF '12345678901234567890' "$file"
done
check_untouched bare 'the file without a status line' "$bare"
check 'the file without a status line is not named' test "$(grep -cF "$bare" "$out")" -eq 0
check 'makes three backups' test "$(backup_count)" -eq 3
check 'records three pairs' test "$(wc -l <"$backups/index.tsv" | tr -d ' ')" -eq 3
for name in claude one two; do
  eval "file=\$$name"
  backup_name=$(FILE="$file" awk -F '\t' '$1 == ENVIRON["FILE"] { print $2 }' "$backups/index.tsv" 2>/dev/null)
  check "$name has a numbered, timestamped backup" sh -c 'printf "%s\n" "$1" | grep -Eq "^[0-9]+-[0-9]{8}T[0-9]{6}Z\.json$"' - "$backup_name"
  check "$name backup holds the original bytes" cmp "$original/$name" "$backups/$backup_name"
done
check 'backups folder is mode 700' test "$(mode_of "$backups")" = 700
check 'every file in it is mode 600' test -z "$(find "$backups" -type f ! -perm 600)"
check 'leaves no temp file behind' test "$(leftover_count)" -eq 0
printf '{"session_id":"abc123","cwd":"/x/p","context_window":{"remaining_percentage":38}}\n' >"$case_dir/payload"
env -u CONTEXT_OVERLAY_DIR -u CONTEXT_OVERLAY_ORCA_SCRIPT -u ORCA_PANE_KEY -u ORCA_AGENT_PANE -u CLAUDE_JOB_DIR HOME="$home" TMPDIR="$scratch" sh -c "$(jq -r '.statusLine.command' "$claude" 2>/dev/null)" <"$case_dir/payload"
check 'the installed command runs despite the space in its path' test -f "$home/.context-overlay/sessions/abc123.json"

cp "$claude" "$case_dir/installed-claude" 2>/dev/null
cp "$backups/index.tsv" "$case_dir/installed-index" 2>/dev/null
run install.sh
check 'second install exits 0' test "$status" -eq 0
check 'second install makes no new backups' test "$(backup_count)" -eq 3
check 'second install leaves the index alone' cmp "$case_dir/installed-index" "$backups/index.tsv"
check 'second install leaves the settings alone' cmp "$case_dir/installed-claude" "$claude"

for name in claude one two; do
  eval "file=\$$name"
  cp "$file" "$case_dir/before-restore-$name"
done
chmod 755 "$backups"
run restore.sh
check 'restore exits 0' test "$status" -eq 0
for name in claude one two; do
  check_restore_backup "$name" "$case_dir/before-restore-$name"
done
check 'restore backs up each file it changes' test "$(restore_backup_count)" -eq 3
check 'restore tightens the folder to 700' test "$(mode_of "$backups")" = 700
for name in claude one two bare; do
  eval "file=\$$name"
  check_untouched "$name" "$name after restore" "$file"
done
for name in claude one two; do
  eval "file=\$$name"
  check "restore names $name" grep -qF "$file" "$out"
done
check 'restore keeps the original backups' test "$(backup_count)" -eq 6
check 'leaves no temp file behind' test "$(leftover_count)" -eq 0

edit "$one" '.statusLine = {"type": "command", "command": "my own line"}'
cp "$one" "$case_dir/own-line"
run restore.sh
check 'second restore exits 0' test "$status" -eq 0
check 'second restore does not undo a later change' cmp "$case_dir/own-line" "$one"
check 'second restore makes no backup' test "$(backup_count)" -eq 6

new_case 'install, restore, install, restore'
four_files
run install.sh
run restore.sh
run install.sh
check 'installs again' uses_feed "$one"
check 'numbers the new backups apart' test "$(backup_count)" -eq 9
check 'every backup has its own number' test -z "$(find "$backups" -name '*.json' | sed 's#.*/##; s#-.*##' | sort | uniq -d)"
run restore.sh
check_untouched one 'the profile' "$one"

new_case 'edit after install'
four_files
chmod 600 "$one"
run install.sh
edit "$one" '.model = "later-choice" | .env.ADDED = "yes"'
cp "$one" "$case_dir/edited-copy"
run restore.sh
check 'exits 0' test "$status" -eq 0
check_restore_backup 'the edited file' "$case_dir/edited-copy"
check 'keeps the later edits' jq -e '.model == "later-choice" and .env.ADDED == "yes"' "$one"
check 'changes nothing but the status line' same_apart_from 'del(.statusLine)' "$case_dir/edited-copy" "$one"
check 'puts the original status line back' same_apart_from '.statusLine' "$original/one" "$one"
check 'keeps mode 600' test "$(mode_of "$one")" = 600
check_untouched two 'an unedited file' "$two"

new_case 'status line already put back by someone else'
four_files
run install.sh
cp "$original/one" "$one"
edit "$one" '.model = "later-choice"'
cp "$one" "$case_dir/reset-copy"
run restore.sh
check 'exits 0' test "$status" -eq 0
check 'does not rewrite the file' cmp "$case_dir/reset-copy" "$one"
check 'backs up only the two files it changes' test "$(restore_backup_count)" -eq 2

# A status line that is no longer the one install wrote is not ours to replace.
own_line='.statusLine = {"type": "command", "command": "my own line"}'
newer_command='.statusLine.command = "/bin/sh \"$HOME/.orca/newer-hooks/claude-statusline.sh\""'
for change in "$own_line" "$newer_command" "$newer_command | .model = \"later-choice\"" 'del(.statusLine)'; do
  new_case "status line no longer ours [$change]"
  four_files
  run install.sh
  edit "$one" "$change"
  cp "$one" "$case_dir/theirs"
  run restore.sh
  check 'exits 0' test "$status" -eq 0
  check 'leaves the file as it is' cmp "$case_dir/theirs" "$one"
  check 'says it left it' grep -qF "Left as it is, its status line is no longer the one install.sh set: $one" "$out"
  check 'makes no backup of it' test "$(restore_backup_count)" -eq 2
  check 'keeps its record' test "$(grep -cF "$one" "$backups/index.tsv")" -eq 1
  check_untouched two 'another file is still restored' "$two"
done

new_case 'folder moved after install'
four_files
run install.sh
check 'records the installed command' grep -qF "$new_command" "$backups/index.tsv"
edit "$one" '.model = "later-choice"'
mkdir "$case_dir/moved here"
cp -p "$code/restore.sh" "$code/settings-lib.sh" "$code/feed.sh" "$case_dir/moved here/" 2>/dev/null
env HOME="$home" TMPDIR="$scratch" /bin/sh "$case_dir/moved here/restore.sh" >"$out" 2>&1
status=$?
check 'exits 0' test "$status" -eq 0
check 'restores the status line of an edited file' same_apart_from '.statusLine' "$original/one" "$one"
check 'keeps the edit' jq -e '.model == "later-choice"' "$one"
check_untouched two 'an unedited file' "$two"

# restore.sh must not change a file it could not back up first: a copy that fails, and one that comes out short.
for fault in 'exit 1' 'printf x >"$last"; exit 0'; do
  new_case "restore cannot back up [$fault]"
  four_files
  run install.sh
  edit "$one" '.model = "later-choice"'
  cp "$claude" "$case_dir/installed-claude"
  cp "$one" "$case_dir/installed-one"
  cp "$backups/index.tsv" "$case_dir/installed-index"
  fake cp <<EOF
for last in "\$@"; do :; done
case \$last in */backups/*) $fault ;; esac
exec /bin/cp "\$@"
EOF
  run_with_fakes restore.sh
  check_failed_cleanly
  check 'leaves an unedited file installed' cmp "$case_dir/installed-claude" "$claude"
  check 'leaves an edited file as it was' cmp "$case_dir/installed-one" "$one"
  check 'keeps the records' cmp "$case_dir/installed-index" "$backups/index.tsv"
  check 'leaves no partial backup' test "$(backup_count)" -eq 3
done

new_case 'reset, then installed again'
four_files
run install.sh
cp "$original/one" "$one"
edit "$one" '.model = "between-installs"'
cp "$one" "$case_dir/between"
run install.sh
check 'installs again' uses_feed "$one"
run restore.sh
check 'exits 0' test "$status" -eq 0
check 'returns to the state before the latest install' cmp "$case_dir/between" "$one"

new_case 'modes'
four_files
chmod 600 "$claude"
chmod 644 "$one"
chmod 640 "$two"
run install.sh
check 'installed' uses_feed "$claude"
check '600 stays 600 after install' test "$(mode_of "$claude")" = 600
check '644 stays 644 after install' test "$(mode_of "$one")" = 644
check '640 stays 640 after install' test "$(mode_of "$two")" = 640
check 'a 644 original still gets a 600 backup' test -z "$(find "$backups" -type f ! -perm 600)"
run restore.sh
check '600 stays 600 after restore' test "$(mode_of "$claude")" = 600
check '644 stays 644 after restore' test "$(mode_of "$one")" = 644
check '640 stays 640 after restore' test "$(mode_of "$two")" = 640

new_case 'existing open backups folder'
four_files
mkdir -p "$backups"
chmod 755 "$backups"
run install.sh
check 'tightens it to 700' test "$(mode_of "$backups")" = 700

new_case 'symlinked settings files'
four_files
mkdir -p "$home/dot files"
mv "$claude" "$home/dot files/absolute.json"
ln -s "$home/dot files/absolute.json" "$claude"
mv "$one" "$home/dot files/relative.json"
ln -s '../../../../../../dot files/relative.json' "$one"
chmod 600 "$home/dot files/relative.json"
run install.sh
check 'exits 0' test "$status" -eq 0
check 'absolute link stays a link' test -L "$claude"
check 'relative link stays a link' test -L "$one"
check 'writes through the absolute link' uses_feed "$home/dot files/absolute.json"
check 'writes through the relative link' uses_feed "$home/dot files/relative.json"
check 'keeps the target mode' test "$(mode_of "$home/dot files/relative.json")" = 600
run restore.sh
check 'restore exits 0' test "$status" -eq 0
check 'absolute link is still a link' test -L "$claude"
check 'relative link is still a link' test -L "$one"
check_untouched claude 'the absolute target' "$home/dot files/absolute.json"
check_untouched one 'the relative target' "$home/dot files/relative.json"

new_case 'two paths to one file'
four_files
rm "$one" "$two"
ln -s "$claude" "$one"
ln -s "$claude" "$two"
run install.sh
check 'exits 0' test "$status" -eq 0
check 'backs it up once' test "$(backup_count)" -eq 1
check 'reports one change' test "$(grep -c '^Changed: ' "$out")" -eq 1
check 'installed' uses_feed "$claude"
run restore.sh
check 'restore exits 0' test "$status" -eq 0
check_untouched claude 'the shared file' "$claude"
check 'links stay links' test -L "$one" -a -L "$two"

new_case 'no settings files'
run install.sh
check 'install exits 0' test "$status" -eq 0
check 'install says nothing changed' grep -qi 'nothing' "$out"
run restore.sh
check 'restore exits 0' test "$status" -eq 0
check 'restore says there is nothing to restore' grep -qi 'nothing to restore' "$out"

for bad in 'not json at all' '{"statusLine": {"command": "claude-statusline.sh"}' '{} {}' ''; do
  new_case "invalid settings [$bad]"
  four_files
  printf '%s' "$bad" >"$one"
  cp "$one" "$original/one"
  run install.sh
  check_failed_cleanly
  check_untouched one 'the invalid file' "$one"
  check 'names the invalid file' grep -qF "$one" "$out"
  check 'still handles the other files' uses_feed "$two"
  check 'backs up only what it changes' test "$(backup_count)" -eq 2
done

new_case 'jq missing'
four_files
for tool in cat cp mv rm mkdir mktemp chmod cmp cksum date dirname readlink awk; do
  ln -s "$(command -v "$tool")" "$fake_bin/$tool"
done
run install.sh PATH="$fake_bin"
check_failed_cleanly
check 'mentions jq' grep -q 'jq' "$out"
check_untouched claude 'the settings file' "$claude"
check 'makes no backup' test "$(backup_count)" -eq 0
run install.sh
cp "$claude" "$case_dir/installed-claude" 2>/dev/null
run restore.sh PATH="$fake_bin"
check 'restore exits non-zero' test "$status" -ne 0
check 'restore leaves the file' cmp "$case_dir/installed-claude" "$claude"

new_case 'feed.sh not executable'
four_files
chmod -x "$code/feed.sh"
run install.sh
check_failed_cleanly
check_untouched claude 'the settings file' "$claude"
chmod +x "$code/feed.sh"

for folder in 'co$de' "co${tab_character}de"; do
  new_case "script folder the command or the index cannot hold [$folder]"
  four_files
  mkdir "$case_dir/$folder"
  cp -p "$code/install.sh" "$code/settings-lib.sh" "$code/feed.sh" "$case_dir/$folder/" 2>/dev/null
  env HOME="$home" TMPDIR="$scratch" /bin/sh "$case_dir/$folder/install.sh" >"$out" 2>&1
  status=$?
  check_failed_cleanly
  check_untouched claude 'the settings file' "$claude"
done

new_case 'unwritable settings folder'
four_files
chmod 500 "$(dirname "$one")"
run install.sh
check_failed_cleanly
check_untouched one 'the file in it' "$one"
check 'still handles the other files' uses_feed "$two"
check 'keeps no backup of the unchanged file' test "$(backup_count)" -eq 2
chmod 700 "$(dirname "$one")"

new_case 'read-only settings file'
four_files
chmod 400 "$one"
run install.sh
check_failed_cleanly
check_untouched one 'the read-only file' "$one"
check 'keeps mode 400' test "$(mode_of "$one")" = 400

new_case 'broken link'
four_files
rm "$one"
ln -s "$case_dir/not there" "$one"
run install.sh
check_failed_cleanly
check 'leaves the link' test -L "$one" -a ! -e "$one"

new_case 'backups folder cannot be made'
four_files
: >"$home/.context-overlay"
run install.sh
check_failed_cleanly
for name in claude one two; do
  eval "file=\$$name"
  check_untouched "$name" "$name" "$file"
done

# A jq that goes wrong while building the new settings, in three ways.
for fault in 'printf "{\"statusLine\":"; exit 1' 'printf "{\"statusLine\":"; exit 0' \
  'printf "{\"statusLine\":{\"command\":\"x\"}}"; exit 0'; do
  new_case "faulty jq [$fault]"
  four_files
  fake jq <<EOF
case "\$*" in *'.statusLine.command = \$command'*) $fault ;; esac
exec "$(command -v jq)" "\$@"
EOF
  run_with_fakes install.sh
  check_failed_cleanly
  check_untouched claude 'the settings file' "$claude"
  check 'keeps no backup' test "$(backup_count)" -eq 0
done

new_case 'replacing the file fails'
four_files
fake mv <<'EOF'
case "$*" in */settings.json) exit 1 ;; esac
exec /bin/mv "$@"
EOF
run_with_fakes install.sh
check_failed_cleanly
check_untouched claude 'the settings file' "$claude"
check 'records nothing' test ! -s "$backups/index.tsv"

new_case 'file changed while being updated'
four_files
fake cksum <<EOF
if [ ! -f "$case_dir/changed" ]; then
  : >"$case_dir/changed"
  printf ' \n' >>"$claude"
fi
exec "$(command -v cksum)" "\$@"
EOF
run_with_fakes install.sh
cp "$original/claude" "$case_dir/expected"
printf ' \n' >>"$case_dir/expected"
check_failed_cleanly
check 'keeps the change made meanwhile' cmp "$case_dir/expected" "$claude"
check 'does not record it' test "$(grep -cF "$claude" "$backups/index.tsv")" -eq 0

new_case 'interrupted before the file is replaced'
four_files
fake mv <<'EOF'
case "$*" in */settings.json) kill -TERM "$PPID"; exit 1 ;; esac
exec /bin/mv "$@"
EOF
run_with_fakes install.sh
check 'exits non-zero' test "$status" -ne 0
check 'leaves no temp file behind' test "$(leftover_count)" -eq 0
check_untouched claude 'the settings file' "$claude"
run restore.sh
check 'restore copes with the unfinished run' test "$status" -eq 0
check_untouched claude 'the settings file after restore' "$claude"

new_case 'interrupted after the file is replaced'
four_files
fake mv <<'EOF'
case "$*" in */settings.json) /bin/mv "$@"; kill -TERM "$PPID"; exit 0 ;; esac
exec /bin/mv "$@"
EOF
run_with_fakes install.sh
check 'exits non-zero' test "$status" -ne 0
check 'the first file was replaced' uses_feed "$claude"
check_untouched one 'the next file' "$one"
run restore.sh
check 'restore exits 0' test "$status" -eq 0
check_untouched claude 'the replaced file after restore' "$claude"

new_case 'restore cannot replace the file'
four_files
run install.sh
cp "$claude" "$case_dir/installed-claude" 2>/dev/null
chmod 500 "$(dirname "$claude")"
run restore.sh
check_failed_cleanly
check 'leaves it installed' cmp "$case_dir/installed-claude" "$claude"
check_untouched one 'another file is still restored' "$one"
check 'keeps no pre-restore backup of the unchanged file' test "$(restore_backup_count)" -eq 2
chmod 700 "$(dirname "$claude")"
run restore.sh
check 'a later restore finishes the job' test "$status" -eq 0
check_untouched claude 'the settings file' "$claude"

new_case 'restore with a missing backup'
four_files
run install.sh
cp "$claude" "$case_dir/installed-claude" 2>/dev/null
rm -f "$backups/1-"*.json
run restore.sh
check_failed_cleanly
check 'leaves it installed' cmp "$case_dir/installed-claude" "$claude"

new_case 'restore with a damaged backup'
four_files
run install.sh
cp "$claude" "$case_dir/installed-claude" 2>/dev/null
for file in "$backups/1-"*.json; do
  printf '{}\n' >"$file"
done
run restore.sh
check_failed_cleanly
check 'leaves it installed' cmp "$case_dir/installed-claude" "$claude"

new_case 'restore of a file that became invalid'
four_files
run install.sh
printf 'half an edit {' >"$claude"
cp "$claude" "$original/claude"
run restore.sh
check_failed_cleanly
check_untouched claude 'the invalid file' "$claude"

new_case 'restore with a faulty jq'
four_files
run install.sh
edit "$claude" '.model = "later-choice"'
cp "$claude" "$original/claude"
fake jq <<EOF
case "\$*" in *'.statusLine = '*) printf '{}'; exit 0 ;; esac
exec "$(command -v jq)" "\$@"
EOF
run_with_fakes restore.sh
check_failed_cleanly
check_untouched claude 'the edited file' "$claude"

new_case 'restore finds an unrecorded copy'
four_files
run install.sh
mkdir -p "$profiles/copied/home"
cp "$claude" "$profiles/copied/home/settings.json" 2>/dev/null
run restore.sh
check 'exits non-zero' test "$status" -ne 0
check 'names the file that still runs feed.sh' grep -qF "$profiles/copied/home/settings.json" "$out"
check_untouched claude 'a recorded file is still restored' "$claude"

printf '\n%s passed, %s failed\n' "$passed" "$failed"
test "$failed" -eq 0
