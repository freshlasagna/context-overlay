# Shared by install.sh and restore.sh: sourced, not run. The caller sets script_dir first.
# These are the user's real configuration files. A file is only ever replaced by renaming a complete,
# checked copy over it; when anything is in doubt it is left as it was.
# shellcheck shell=sh
# shellcheck disable=SC2034 # several variables are read by the callers

umask 077

say() {
  printf '%s\n' "$*"
}

complain() {
  printf '%s\n' "$*" >&2
}

die() {
  complain "$*"
  exit 1
}

# Reports a problem and carries on with the other files; the script then exits non-zero.
problem() {
  failed=1
  complain "PROBLEM: $*"
}

[ -n "${HOME:-}" ] || die 'HOME is not set; nothing changed.'
command -v jq >/dev/null 2>&1 || die 'jq was not found; nothing changed.'

backups=$HOME/.context-overlay/backups
# One line per change, tab separated: settings file, backup file name, checksum of what install wrote,
# status line command install wrote.
index=$backups/index.tsv
feed=$script_dir/feed.sh
feed_command="\"$feed\""
tab=$(printf '\t')
newline='
'
failed=0
changed=0

backup=
work=
staged=
staged_index=
cleanup() {
  [ -z "$staged" ] || rm -f "$staged"
  [ -z "$staged_index" ] || rm -f "$staged_index"
  [ -z "$work" ] || rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT PIPE TERM
work=$(mktemp -d "${TMPDIR:-/tmp}/context-overlay.XXXXXX") || die 'Could not make a temp folder; nothing changed.'

# Prints the real file behind a path, following symlinks. Fails unless it ends at a regular file.
resolve_file() (
  file=$1
  hops=0
  while [ -L "$file" ]; do
    hops=$((hops + 1))
    [ "$hops" -le 40 ] || exit 1
    target=$(readlink "$file") || exit 1
    case $target in
    /*) file=$target ;;
    *) file=$(dirname "$file")/$target ;;
    esac
  done
  [ -f "$file" ] || exit 1
  folder=$(cd -P "$(dirname "$file")" && pwd -P) || exit 1
  printf '%s/%s\n' "$folder" "${file##*/}"
)

# for_each_settings_file <handler>: calls it with each settings path and the real file behind it,
# once per real file.
for_each_settings_file() {
  handler=$1
  seen=$newline
  for found in "$HOME/.claude/settings.json" \
    "$HOME/Library/Application Support/orca/claude-profiles/"*/home/settings.json; do
    [ -e "$found" ] || [ -L "$found" ] || continue
    if ! real=$(resolve_file "$found"); then
      problem "$found does not lead to a readable file; left as it was."
      continue
    fi
    case $seen in
    *"$newline$real$newline"*) continue ;;
    esac
    seen=$seen$real$newline
    "$handler" "$found" "$real"
  done
}

# True when the file holds exactly one JSON object.
is_settings_json() {
  jq -es 'length == 1 and (.[0] | type == "object")' "$1" >/dev/null 2>&1
}

# same_json <jq filter> <file> <file>: true when the filter gives the same value for both.
same_json() {
  jq -en --slurpfile a "$2" --slurpfile b "$3" "(\$a[0] | $1) == (\$b[0] | $1)" >/dev/null 2>&1
}

checksum() {
  cksum <"$1"
}

backup_number_taken() {
  set -- "$backups/$1-"*.json
  [ -e "$1" ]
}

# back_up <file> [name ending]: copies a settings file into the backups folder and sets "backup" to the copy.
back_up() {
  backup=
  mkdir -p "$backups" && chmod 700 "$backups" || return 1
  number=1
  while backup_number_taken "$number"; do
    number=$((number + 1))
  done
  backup=$backups/$number-$(date -u +%Y%m%dT%H%M%SZ)${2:-}.json
  cp "$1" "$backup" && chmod 600 "$backup" && cmp -s "$1" "$backup"
}

# stage <target> <content file>: writes the content beside the target, with the target's mode.
stage() {
  staged=$(mktemp "$(dirname "$1")/.context-overlay.XXXXXX") &&
    cp -p "$1" "$staged" &&
    cat "$2" >"$staged" &&
    cmp -s "$2" "$staged"
}

discard_staged() {
  [ -z "$staged" ] || rm -f "$staged"
  staged=
}

# Gives up on one file: nothing was changed, so the staged copy and the new backup are not needed.
abandon() {
  discard_staged
  [ -z "$backup" ] || rm -f "$backup"
  problem "$*"
}

# commit_staged <target> <copy taken earlier>: renames the staged file over the target, in one step,
# unless someone else changed the target since the copy was taken.
commit_staged() {
  cmp -s "$1" "$2" && mv -f "$staged" "$1" && staged=
}

# Replaces index.tsv, in one step, with the content of the given file.
replace_index() {
  [ -z "$staged_index" ] || rm -f "$staged_index"
  staged_index=$(mktemp "$backups/.index.XXXXXX") &&
    cat "$1" >"$staged_index" &&
    cmp -s "$1" "$staged_index" &&
    mv -f "$staged_index" "$index" &&
    staged_index=
}
