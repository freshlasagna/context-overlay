#!/bin/sh
# Tests for feed.sh. Run: sh tests/test-feed.sh
# Everything happens in a temp folder whose path contains a space; the real ~/.context-overlay is never used.

repo=$(cd "$(dirname "$0")/.." && pwd) || exit 1
base=$(mktemp -d "${TMPDIR:-/tmp}/test-feed.XXXXXX") || exit 1
trap 'chmod -R u+w "$base" 2>/dev/null; rm -rf "$base"' EXIT
trap 'exit 1' HUP INT TERM
root="$base/with space"
mkdir -p "$root/code dir"
cp -p "$repo/feed.sh" "$root/code dir/feed.sh" 2>/dev/null
feed="$root/code dir/feed.sh"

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

# new_case <name>: fresh folders, a fake Orca script that saves its stdin and prints one line.
new_case() {
  case_name=$1
  case_dir=$(mktemp -d "$root/case.XXXXXX") || exit 1
  home="$case_dir/home dir"
  overlay="$case_dir/over lay"
  sessions="$overlay/sessions"
  scratch="$case_dir/tmp dir"
  orca="$case_dir/orca dir/claude statusline.sh"
  payload="$case_dir/payload"
  received="$case_dir/received"
  out="$case_dir/stdout"
  err="$case_dir/stderr"
  unread="$case_dir/unread"
  pane_file="$sessions/pane-test-pane.json"
  id_file="$sessions/abc123.json"
  mkdir -p "$home" "$scratch" "$case_dir/orca dir"
  write_fake_orca "$orca"
  printf 'orca line\n' >"$case_dir/expected-stdout"
}

write_fake_orca() {
  cat >"$1" <<'EOF'
#!/bin/sh
cat >"$FAKE_ORCA_RECEIVED"
printf 'orca line\n'
EOF
  chmod +x "$1"
}

# run_feed [NAME=value...]: runs feed.sh on "$payload" as inside an Orca pane; extra assignments override the defaults.
run_feed() {
  run_feed_outside_orca ORCA_PANE_KEY=test-pane "$@"
}

# The same with neither Orca variable set. CLAUDE_JOB_DIR is cleared too, whatever the shell running these tests has.
# Anything feed.sh leaves unread on stdin ends up in "$unread".
run_feed_outside_orca() {
  {
    env -u ORCA_PANE_KEY -u ORCA_AGENT_PANE -u CLAUDE_JOB_DIR HOME="$home" TMPDIR="$scratch" CONTEXT_OVERLAY_DIR="$overlay" \
      CONTEXT_OVERLAY_ORCA_SCRIPT="$orca" FAKE_ORCA_RECEIVED="$received" "$@" "$feed" >"$out" 2>"$err"
    status=$?
    cat >"$unread"
  } <"$payload"
}

# run_named <pane|id>: runs feed.sh with Orca fed, so that the session file is named after the pane or the session id.
run_named() {
  case $1 in
  pane) run_feed ;;
  id) run_feed ORCA_PANE_KEY= ORCA_AGENT_PANE=test-agent ;;
  esac
}

# named_file <pane|id>: the session file that run_named writes for session abc123.
named_file() {
  case $1 in
  pane) printf '%s\n' "$pane_file" ;;
  id) printf '%s\n' "$id_file" ;;
  esac
}

file_count() {
  find "$1" -type f 2>/dev/null | wc -l | tr -d ' '
}

# The promises that hold whatever happens: Orca gets the bytes, only Orca's output shows, exit 0, no temp file left.
check_passthrough() {
  check 'exits 0' test "$status" -eq 0
  check 'Orca receives the payload byte for byte' cmp "$payload" "$received"
  check 'stdout is exactly what Orca prints' cmp "$case_dir/expected-stdout" "$out"
  check 'prints nothing on stderr' test ! -s "$err"
  check 'leaves no temp file behind' test "$(file_count "$scratch")" -eq 0
}

check_orca_skipped() {
  check 'exits 0' test "$status" -eq 0
  check "does not run Orca's script" test ! -e "$received"
  check 'reads all of stdin' test -f "$unread" -a ! -s "$unread"
  check 'prints nothing' test ! -s "$out" -a ! -s "$err"
  check 'leaves no temp file behind' test "$(file_count "$scratch")" -eq 0
}

check_no_session_file() {
  check 'writes no session file' test "$(file_count "$overlay")" -eq 0
}

payload_with_percent() {
  printf '{"session_id":"abc123","workspace":{"project_dir":"/x/web-app"},"context_window":{"remaining_percentage":%s}}\n' "$1" >"$payload"
}

# payload_for <session id> <percentage as JSON>
payload_for() {
  printf '{"session_id":"%s","cwd":"/x/p","context_window":{"remaining_percentage":%s}}\n' "$1" "$2" >"$payload"
}

case_name='script file'
check 'feed.sh is executable' test -x "$repo/feed.sh"
check 'feed.sh starts with #!/bin/sh' test "$(head -n 1 "$repo/feed.sh" 2>/dev/null)" = '#!/bin/sh'

new_case 'normal payload'
printf '%s\n\n\n' '{"session_id":"abc123","workspace":{"project_dir":"/x/web-app"},"context_window":{"remaining_percentage":38},"prompt":"SECRET \n text"}' >"$payload"
run_feed
file=$pane_file
check_passthrough
check 'writes sessions/pane-test-pane.json' test -f "$file"
check 'writes only that file' test "$(file_count "$overlay")" -eq 1
check 'has exactly the four fields' jq -e 'keys == ["project","remaining_percent","session_id","updated_at"]' "$file"
check 'session_id is abc123' jq -e '.session_id == "abc123"' "$file"
check 'project is the folder name' jq -e '.project == "web-app"' "$file"
check 'remaining_percent is 38' jq -e '.remaining_percent == 38' "$file"
check 'updated_at is ISO 8601 UTC' jq -e '.updated_at | test("^\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\dZ$")' "$file"
check 'updated_at is the current time' jq -e '(now - (.updated_at | fromdate)) | . > -5 and . < 60' "$file"

new_case 'payload without a final newline'
printf '%s' '{"session_id":"abc123","cwd":"/x/p","context_window":{"remaining_percentage":38}}' >"$payload"
run_feed
check_passthrough

new_case 'second report'
payload_with_percent 80
run_feed
payload_with_percent 12
run_feed
check_passthrough
check 'replaces the figure' jq -e '.remaining_percent == 12' "$pane_file"
check 'keeps one file per session' test "$(file_count "$overlay")" -eq 1

# input percentage : expected integer (rounded down, then clamped)
for pair in 38.9:38 0:0 100:100 0.4:0 -5:0 -0.5:0 140:100 100.7:100; do
  new_case "percentage ${pair%:*}"
  payload_with_percent "${pair%:*}"
  run_feed
  check_passthrough
  check "writes ${pair#*:}" grep -q "\"remaining_percent\":${pair#*:}," "$pane_file"
done

for value in null '"38"'; do
  new_case "percentage $value"
  payload_with_percent "$value"
  run_feed
  check_passthrough
  check_no_session_file
done

new_case 'no context_window'
printf '%s\n' '{"session_id":"abc123","workspace":{"project_dir":"/x/web-app"}}' >"$payload"
run_feed
check_passthrough
check_no_session_file

for id_json in '{"context_window":{"remaining_percentage":38}}' '{"session_id":"","context_window":{"remaining_percentage":38}}'; do
  new_case "no usable session_id $id_json"
  printf '%s\n' "$id_json" >"$payload"
  run_feed
  check_passthrough
  check_no_session_file
done

new_case 'cwd fallback'
printf '%s\n' '{"session_id":"abc123","cwd":"/x/my project/","context_window":{"remaining_percentage":38}}' >"$payload"
run_feed
check_passthrough
check 'project comes from cwd' jq -e '.project == "my project"' "$pane_file"

new_case 'no folder in payload'
printf '%s\n' '{"session_id":"abc123","context_window":{"remaining_percentage":38}}' >"$payload"
run_feed
check_passthrough
check 'project is "unknown"' jq -e '.project == "unknown"' "$pane_file"

new_case 'hostile session_id'
printf '%s\n' '{"session_id":"../../evil","cwd":"/x/p","context_window":{"remaining_percentage":38}}' >"$payload"
run_named id
check_passthrough
check 'writes one file' test "$(file_count "$overlay")" -eq 1
check 'keeps it inside sessions/' test "$(file_count "$sessions")" -eq 1
check 'nothing named evil outside sessions/' test -z "$(find "$case_dir" -name '*evil*' ! -path "$sessions/*")"
check 'file name uses safe characters only' test -n "$(ls -A "$sessions" | LC_ALL=C grep -E '^[A-Za-z0-9_-]+\.json$')"

new_case 'invalid JSON'
printf 'not json {"session_id": \\n \000\377\n\n' >"$payload"
run_feed
check_passthrough
check_no_session_file

new_case 'valid JSON followed by garbage'
printf '%s\n' '{"session_id":"abc123","context_window":{"remaining_percentage":38}} oops' >"$payload"
run_feed
check_passthrough
check_no_session_file

new_case 'empty stdin'
: >"$payload"
run_feed
check_passthrough
check_no_session_file

new_case 'missing Orca script'
payload_with_percent 38
run_feed CONTEXT_OVERLAY_ORCA_SCRIPT="$case_dir/not there.sh"
check_orca_skipped
check 'still records the session' test -f "$pane_file"

new_case 'neither Orca variable set'
payload_with_percent 38
run_feed_outside_orca
check_orca_skipped
check 'still records the session' jq -e '.remaining_percent == 38' "$id_file"

new_case 'both Orca variables empty'
payload_with_percent 38
run_feed_outside_orca ORCA_PANE_KEY= ORCA_AGENT_PANE=
check_orca_skipped
check 'still records the session' test -f "$id_file"

new_case 'only ORCA_AGENT_PANE set'
payload_with_percent 38
run_feed_outside_orca ORCA_AGENT_PANE=test-agent
check_passthrough
check 'records the session' test -f "$id_file"

# mode 600: not executable; mode 100: executable but not readable
for mode in 600 100; do
  new_case "Orca script with mode $mode"
  chmod "$mode" "$orca"
  payload_with_percent 38
  run_feed
  check_orca_skipped
  check 'still records the session' test -f "$pane_file"
done

new_case 'Orca script path is a folder'
payload_with_percent 38
run_feed CONTEXT_OVERLAY_ORCA_SCRIPT="$case_dir/orca dir"
check_orca_skipped

new_case 'failing Orca script'
printf '#!/bin/sh\ncat >"$FAKE_ORCA_RECEIVED"\nprintf "orca line\\n"\nexit 7\n' >"$orca"
payload_with_percent 38
run_feed
check_passthrough

new_case 'terminated while Orca runs'
printf '#!/bin/sh\ncat >"$FAKE_ORCA_RECEIVED"\nprintf "orca line\\n"\nkill -TERM "$PPID"\n' >"$orca"
payload_with_percent 38
run_feed
check_passthrough

new_case 'jq missing'
mkdir "$case_dir/bin"
for tool in cat mktemp mkdir mv rm; do
  ln -s "$(command -v "$tool")" "$case_dir/bin/$tool"
done
payload_with_percent 38
run_feed PATH="$case_dir/bin"
check_passthrough
check_no_session_file

new_case 'overlay path is a file'
: >"$overlay"
payload_with_percent 38
run_feed
check_passthrough
check 'leaves the file alone' test ! -s "$overlay"

new_case 'read-only sessions folder'
mkdir -p "$sessions"
chmod 500 "$sessions"
payload_with_percent 38
run_feed
check_passthrough
check_no_session_file
chmod 700 "$sessions"

new_case 'unusable TMPDIR'
printf '%s\n\n' '{"session_id":"abc123","context_window":{"remaining_percentage":38}}' >"$payload"
run_feed TMPDIR="$case_dir/no such dir"
check_passthrough

new_case 'unusable TMPDIR outside Orca'
payload_with_percent 38
run_feed_outside_orca TMPDIR="$case_dir/no such dir"
check_orca_skipped

new_case 'unusable TMPDIR and no Orca script'
payload_with_percent 38
run_feed TMPDIR="$case_dir/no such dir" CONTEXT_OVERLAY_ORCA_SCRIPT="$case_dir/not there.sh"
check_orca_skipped

new_case 'default locations'
mkdir -p "$home/.orca/agent-hooks"
write_fake_orca "$home/.orca/agent-hooks/claude-statusline.sh"
payload_with_percent 38
env -u CONTEXT_OVERLAY_DIR -u CONTEXT_OVERLAY_ORCA_SCRIPT -u ORCA_AGENT_PANE -u CLAUDE_JOB_DIR HOME="$home" TMPDIR="$scratch" \
  FAKE_ORCA_RECEIVED="$received" ORCA_PANE_KEY=test-pane "$feed" <"$payload" >"$out" 2>"$err"
status=$?
check_passthrough
check 'writes under $HOME/.context-overlay' test -f "$home/.context-overlay/sessions/pane-test-pane.json"

new_case 'empty CLAUDE_JOB_DIR counts as unset'
payload_with_percent 38
run_feed CLAUDE_JOB_DIR=
check_passthrough
check 'names the file after the pane' test -f "$pane_file"
check 'writes only that file' test "$(file_count "$overlay")" -eq 1

# What /clear does: the same pane reports again under a new session id.
new_case 'new session in the same pane'
payload_for old-session 12
run_feed
payload_for new-session 90
run_feed
check_passthrough
check 'keeps one file' test "$(file_count "$overlay")" -eq 1
check 'it holds the new session' jq -e '.session_id == "new-session" and .remaining_percent == 90' "$pane_file"
check 'it has exactly the four fields' jq -e 'keys == ["project","remaining_percent","session_id","updated_at"]' "$pane_file"

# A pane keeps its file name across a new session id; an id-named file only matches its own session.
for naming in pane id; do
  for shape in '"context_window":{"remaining_percentage":null}' '"context_window":{}' '"context_window":null' '"model":{}'; do
    new_case "no figure after a low one, $naming naming, $shape"
    next_id=abc123
    [ "$naming" = id ] || next_id=after-clear
    payload_for abc123 5
    run_named "$naming"
    check 'first records the low figure' jq -e '.remaining_percent == 5' "$(named_file "$naming")"
    printf '{"session_id":"%s","cwd":"/x/p",%s}\n' "$next_id" "$shape" >"$payload"
    run_named "$naming"
    check_passthrough
    check 'removes the file and writes nothing' test "$(file_count "$overlay")" -eq 0
  done
done

new_case 'no figure in one pane'
payload_for session-a 5
run_feed ORCA_PANE_KEY=pane-a
payload_for session-b 40
run_feed ORCA_PANE_KEY=pane-b
cp "$sessions/pane-pane-b.json" "$case_dir/pane-b-before" 2>/dev/null
payload_for session-c null
run_feed ORCA_PANE_KEY=pane-a
check_passthrough
check "removes pane A's file" test ! -e "$sessions/pane-pane-a.json"
check "leaves pane B's file" cmp "$case_dir/pane-b-before" "$sessions/pane-pane-b.json"
check 'leaves only that file' test "$(file_count "$overlay")" -eq 1

# A background job inherits the pane key of the session that started it, and must not touch that session's file.
new_case 'background job in a pane'
payload_for pane-session 55
run_feed
cp "$pane_file" "$case_dir/pane-before" 2>/dev/null
payload_for abc123 7
run_feed CLAUDE_JOB_DIR="$case_dir/job dir"
check_passthrough
check 'writes its own id-named file' jq -e '.session_id == "abc123" and .remaining_percent == 7' "$id_file"
check 'leaves the pane file alone' cmp "$case_dir/pane-before" "$pane_file"
check 'keeps both files' test "$(file_count "$overlay")" -eq 2
payload_for abc123 null
run_feed CLAUDE_JOB_DIR="$case_dir/job dir"
check_passthrough
check 'with no figure, removes its own file' test ! -e "$id_file"
check 'with no figure, leaves the pane file alone' cmp "$case_dir/pane-before" "$pane_file"
payload_for other-job null
run_feed CLAUDE_JOB_DIR="$case_dir/job dir"
check_passthrough
check 'a job with no file yet leaves the pane file alone' cmp "$case_dir/pane-before" "$pane_file"

new_case 'hostile pane key'
hostile_key='../../evil:pane/..'
payload_for abc123 38
run_feed ORCA_PANE_KEY="$hostile_key"
check_passthrough
check 'writes one file' test "$(file_count "$overlay")" -eq 1
check 'replaces every unsafe character' test -f "$sessions/pane-______evil_pane___.json"
check 'nothing named evil outside sessions/' test -z "$(find "$case_dir" -name '*evil*' ! -path "$sessions/*")"
payload_for abc123 null
run_feed ORCA_PANE_KEY="$hostile_key"
check_passthrough
check 'removes the same file' test "$(file_count "$overlay")" -eq 0

new_case 'pane key with a line break and spaces'
payload_for abc123 38
run_feed ORCA_PANE_KEY='a b
c'
check_passthrough
check 'replaces them' test -f "$sessions/pane-a_b_c.json"
check 'writes only that file' test "$(file_count "$overlay")" -eq 1

# Only a valid payload with a usable session id may change anything.
for naming in pane id; do
  for bad in 'not json {"session_id":"abc123"' \
    '{"session_id":"abc123","context_window":{"remaining_percentage":null}} oops' \
    '{"session_id":"abc123"}{"session_id":"abc123"}' \
    '{"context_window":{"remaining_percentage":null}}' \
    '{"session_id":"","context_window":{"remaining_percentage":null}}' \
    '{"session_id":7,"context_window":{"remaining_percentage":null}}' \
    '[{"session_id":"abc123"}]' \
    '{"session_id":"abc123","context_window":{"remaining_percentage":"38"}}' \
    ''; do
    new_case "existing file, $naming naming, payload: $bad"
    payload_with_percent 38
    run_named "$naming"
    cp "$(named_file "$naming")" "$case_dir/before" 2>/dev/null
    printf '%s' "$bad" >"$payload"
    run_named "$naming"
    check_passthrough
    check 'leaves the file as it was' cmp "$case_dir/before" "$(named_file "$naming")"
    check 'adds no file' test "$(file_count "$overlay")" -eq 1
  done
done

new_case 'old figure that cannot be removed'
payload_with_percent 5
run_feed
chmod 500 "$sessions"
payload_with_percent null
run_feed
check_passthrough
chmod 700 "$sessions"

printf '\n%s passed, %s failed\n' "$passed" "$failed"
test "$failed" -eq 0
