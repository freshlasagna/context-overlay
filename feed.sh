#!/bin/sh
# Status line wrapper: records the context left in this session for the overlay, then hands the
# unchanged payload to Orca's status line script, under the same conditions as Orca's own command.
# Always exits 0 and prints only what Orca prints.

orca_script=${CONTEXT_OVERLAY_ORCA_SCRIPT:-$HOME/.orca/agent-hooks/claude-statusline.sh}
sessions_dir=${CONTEXT_OVERLAY_DIR:-$HOME/.context-overlay}/sessions

# Prints "<safe file name> <session file JSON>", with null for the JSON when the payload has no figure.
# Prints nothing when the payload has no usable session id, or a figure that is not a number.
# The file is named after $pane when that is not empty, else after the session id.
# shellcheck disable=SC2016 # $pane, $id, $left and $project belong to jq
entry_filter='
  select(length == 1) | .[0]
  | .session_id as $id
  | .context_window.remaining_percentage? as $left
  | select(($id | type) == "string" and $id != "" and ($left == null or ($left | type) == "number"))
  | ((.workspace.project_dir? // .cwd? // "")
      | tostring | split("/") | map(select(. != "")) | last // "unknown") as $project
  | (if $pane == "" then {prefix: "", key: $id} else {prefix: "pane-", key: $pane} end) as $name
  | $name.prefix + ($name.key | gsub("[^A-Za-z0-9_-]"; "_")) + " " + (
      if $left == null then null else {
        session_id: $id,
        project: $project,
        remaining_percent: ($left | floor | if . < 0 then 0 elif . > 100 then 100 else . end),
        updated_at: (now | todate)
      } end | tojson)
'

# Orca's command runs its script only inside an Orca pane, and otherwise just reads stdin away.
run_orca() {
  if [ -n "${ORCA_PANE_KEY:-}${ORCA_AGENT_PANE:-}" ] &&
    [ -f "$orca_script" ] && [ -r "$orca_script" ] && [ -x "$orca_script" ]; then
    /bin/sh "$orca_script"
  else
    cat >/dev/null 2>&1
  fi
}

record_session() {
  # One file per Orca pane, so that a new session there (as after /clear) replaces the old entry. A
  # background job can carry the same pane key, so it is filed under its own session id.
  pane=
  [ -n "${CLAUDE_JOB_DIR:-}" ] || pane=${ORCA_PANE_KEY:-}
  entry=$(jq -rs --arg pane "$pane" "$entry_filter" <"$payload_file") || return
  [ -n "$entry" ] || return
  target=$sessions_dir/${entry%% *}.json
  # No figure yet, as right after /clear: the earlier one is no longer true.
  if [ "${entry#* }" = null ]; then
    rm -f "$target"
    return
  fi
  mkdir -p "$sessions_dir" || return
  # Write beside the target, then rename, so the overlay never reads half a file.
  printf '%s\n' "${entry#* }" >"$record_file" &&
    mv -f "$record_file" "$target"
}

# The payload is buffered in a file so Orca gets it byte for byte. Without one, Orca reads stdin itself.
if ! payload_file=$(mktemp "${TMPDIR:-/tmp}/context-overlay.XXXXXX" 2>/dev/null); then
  run_orca
  exit 0
fi
record_file=$sessions_dir/.${payload_file##*/}
trap 'rm -f "$payload_file" "$record_file" 2>/dev/null' EXIT
trap 'exit 0' HUP INT TERM

cat 2>/dev/null >"$payload_file"
# A subshell, so no failure while recording can stop Orca from being run.
(record_session) >/dev/null 2>&1
run_orca <"$payload_file"
exit 0
