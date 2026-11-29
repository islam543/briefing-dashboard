#!/bin/zsh
# Runs the official claude binary headless, read-only, with a watchdog.
# Usage: claude-run.sh PROMPT_FILE SCHEMA_FILE LOG_FILE MAX_TURNS
# Needs these variables in the environment (the caller loads config first):
#   CLAUDE_BIN MODEL FALLBACK_MODEL ALLOWED_TOOLS WORK_DIR
#   RUN_TIMEOUT_MINUTES (or RUN_TIMEOUT_SECONDS, which wins; used by tests)
# Optional: CONNECTOR_WAIT_SECS (whole seconds, default 0), see docs/contract.md section 29.
#   0 or unset: the prompt file is piped to claude on stdin at start (the original behaviour).
#   above 0:    claude starts with --input-format stream-json, and after that many seconds the prompt is
#               written to its stdin as one stream-json user message and stdin is closed. `claude -p`
#               connects the claude.ai connectors in the background, so a prompt that arrives at start can
#               reach the model before the connector tools exist. The watchdog time includes the wait.
# Writes stream-json lines to LOG_FILE and stderr to LOG_FILE with .err instead of .jsonl.
# Exit code: claude's own, or 124 when the watchdog stopped it.
# Flags verified on Claude Code 2.1.309 (2026-11-09), see docs/contract.md section 3.
# The stream-json input mode (CONNECTOR_WAIT_SECS above 0) was verified live on 2.1.322 (2026-11-15).

emulate -L zsh
setopt pipe_fail

if (( $# != 4 )); then
  print -u2 "usage: claude-run.sh PROMPT_FILE SCHEMA_FILE LOG_FILE MAX_TURNS"
  exit 2
fi

prompt_file=$1
schema_file=$2
log_file=$3
max_turns=$4
err_file="${log_file%.jsonl}.err"
timeout_marker="${log_file}.timeout"
timeout_s=${RUN_TIMEOUT_SECONDS:-$(( ${RUN_TIMEOUT_MINUTES:-15} * 60 ))}

for v in CLAUDE_BIN MODEL WORK_DIR; do
  if [[ -z ${(P)v:-} ]]; then
    print -u2 "claude-run.sh: $v is not set"
    exit 2
  fi
done
[[ -x $CLAUDE_BIN ]] || { print -u2 "claude-run.sh: $CLAUDE_BIN is not executable"; exit 2; }
[[ -r $prompt_file && -r $schema_file ]] || { print -u2 "claude-run.sh: prompt or schema missing"; exit 2; }

umask 077
rm -f -- "$timeout_marker"

# The one stream-json line for stdin, built before claude starts and before the cd below. JSON.stringify
# escapes every quote, backslash, newline and control character, and the replace turns every non-ASCII
# character into \uXXXX, so the line is plain ASCII on one line whatever the prompt holds (Arabic included).
build_stream_line() {   # PROMPT_FILE (absolute): the line on stdout, or a failure
  /usr/bin/osascript -l JavaScript -e '
ObjC.import("Foundation");
function run(a) {
  var t = $.NSString.stringWithContentsOfFileEncodingError(a[0], $.NSUTF8StringEncoding, null);
  if (t.isNil()) throw new Error("prompt is not readable UTF-8 text");
  var s = JSON.stringify({type: "user", message: {role: "user", content: [{type: "text", text: t.js}]}});
  return s.replace(/[\u007f-￿]/g, function (c) { return "\\u" + ("0000" + c.charCodeAt(0).toString(16)).slice(-4); });
}' "$1" 2>/dev/null
}

wait_s=0
stream_line=""
if [[ ${CONNECTOR_WAIT_SECS:-0} == <-> ]]; then wait_s=$(( 10#${CONNECTOR_WAIT_SECS:-0} )); fi
if (( wait_s > 0 )); then
  if ! stream_line=$(build_stream_line "${prompt_file:A}") || [[ $stream_line != '{"type":"user",'* ]]; then
    print -u2 "claude-run.sh: could not build the stream-json message, so the prompt goes in at start (no connector wait)"
    wait_s=0
    stream_line=""
  fi
fi

fallback=()
if [[ -n ${FALLBACK_MODEL:-} && ${FALLBACK_MODEL} != "$MODEL" ]]; then
  fallback=(--fallback-model "$FALLBACK_MODEL")
fi

cd -- "$WORK_DIR" || { print -u2 "claude-run.sh: cannot enter $WORK_DIR"; exit 2; }

# Explicit deny list for the known write tools. Deny wins over any allow rule,
# so a future permissions.allow line in his ~/.claude/settings.json can't widen a run.
DENY_TOOLS=(
  mcp__claude_ai_Gmail__send_message mcp__claude_ai_Gmail__reply mcp__claude_ai_Gmail__forward
  mcp__claude_ai_Gmail__create_draft mcp__claude_ai_Gmail__update_draft mcp__claude_ai_Gmail__delete_draft
  mcp__claude_ai_Gmail__trash_message mcp__claude_ai_Gmail__trash_thread
  mcp__claude_ai_Gmail__untrash_message mcp__claude_ai_Gmail__untrash_thread
  mcp__claude_ai_Gmail__label_message mcp__claude_ai_Gmail__label_thread
  mcp__claude_ai_Gmail__unlabel_message mcp__claude_ai_Gmail__unlabel_thread
  mcp__claude_ai_Gmail__update_message_labels mcp__claude_ai_Gmail__create_label
  mcp__claude_ai_Gmail__update_label mcp__claude_ai_Gmail__delete_label
  mcp__claude_ai_Gmail__mark_message_spam mcp__claude_ai_Gmail__mark_thread_spam
  mcp__claude_ai_Google_Calendar__create_event mcp__claude_ai_Google_Calendar__update_event
  mcp__claude_ai_Google_Calendar__delete_event mcp__claude_ai_Google_Calendar__respond_to_event
  mcp__claude_ai_Slack__slack_send_message mcp__claude_ai_Slack__slack_send_message_draft
  mcp__claude_ai_Slack__slack_schedule_message mcp__claude_ai_Slack__slack_add_reaction
  mcp__claude_ai_Slack__slack_create_canvas mcp__claude_ai_Slack__slack_update_canvas
  mcp__claude_ai_Slack__slack_create_conversation mcp__claude_ai_Slack__slack_create_list
  mcp__claude_ai_Slack__slack_update_list mcp__claude_ai_Slack__slack_add_list_record
  mcp__claude_ai_Slack__slack_update_list_record mcp__claude_ai_Slack__slack_complete_file_upload
  mcp__claude_ai_Slack__slack_get_file_upload_url
  mcp__claude_ai_Slack__slack_read_channel mcp__claude_ai_Slack__slack_read_file
  mcp__claude_ai_Slack__slack_read_canvas mcp__claude_ai_Slack__slack_read_list
  mcp__claude_ai_Slack__slack_list_channel_members mcp__claude_ai_Slack__slack_list_user_channels
  mcp__claude_ai_Slack__slack_search_channels mcp__claude_ai_Slack__slack_search_users
  mcp__claude_ai_Slack__slack_search_emojis mcp__claude_ai_Slack__slack_get_reactions
  Bash Edit Write NotebookEdit WebFetch WebSearch
)

# The prompt goes in on stdin, so the variadic --allowedTools list can't swallow it.
# Only --input-format is added in connector-wait mode; every other flag is the same in both modes.
claude_cmd=("$CLAUDE_BIN" -p --model "$MODEL" "${fallback[@]}")
(( wait_s > 0 )) && claude_cmd+=(--input-format stream-json)
claude_cmd+=(
  --output-format stream-json --verbose
  --json-schema "$(cat -- "$schema_file")"
  --tools ToolSearch
  --allowedTools ToolSearch ${=ALLOWED_TOOLS:-}
  --disallowedTools "${DENY_TOOLS[@]}"
  --permission-mode dontAsk
  --setting-sources user
  --no-session-persistence
  --max-turns "$max_turns"
)

feeder_pid=""
if (( wait_s > 0 )); then
  # The feeder holds the prompt back for wait_s seconds, then writes the one line and ends, which closes
  # claude's stdin. It is stopped below when claude ends first (an exit or the watchdog during the wait).
  coproc { sleep $wait_s; print -r -- $stream_line }
  feeder_pid=$!
  "${claude_cmd[@]}" <&p > "$log_file" 2> "$err_file" &
else
  "${claude_cmd[@]}" < "$prompt_file" > "$log_file" 2> "$err_file" &
fi
claude_pid=$!

# macOS has no timeout(1): a background watchdog marks and stops the run.
(
  sleep "$timeout_s"
  if kill -0 "$claude_pid" 2>/dev/null; then
    : > "$timeout_marker"
    kill -TERM "$claude_pid" 2>/dev/null
    sleep 5
    kill -KILL "$claude_pid" 2>/dev/null
  fi
) &
watchdog_pid=$!

wait "$claude_pid"
code=$?

pkill -P "$watchdog_pid" 2>/dev/null
kill "$watchdog_pid" 2>/dev/null
wait "$watchdog_pid" 2>/dev/null

if [[ -n $feeder_pid ]]; then
  pkill -P "$feeder_pid" 2>/dev/null
  kill "$feeder_pid" 2>/dev/null
  wait "$feeder_pid" 2>/dev/null
fi

if [[ -e $timeout_marker ]]; then
  rm -f -- "$timeout_marker"
  exit 124
fi
exit $code
