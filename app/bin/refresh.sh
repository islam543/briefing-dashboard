#!/bin/zsh
# The scheduled refresh job (docs/contract.md sections 3, 9, 12, 13 and 22).
# Usage: refresh.sh [--now] [--verbose] [--scheduled]
#   --scheduled  started by the LaunchAgent, which fires every hour: exit 0 at once unless one of his
#                update times has passed since the last run (`prep.js due`, section 17).
#   --verbose    plain-English progress for the installer. Without it the job is quiet:
#                one log line per run, which launchd writes to logs/launchd.log.
#   --now        accepted for older notes; any start without --scheduled is a manual run.
# launchd gives almost no environment, so the job sets its own PATH, finds claude itself, puts a time
# limit on every claude call, and always leaves a status for the page.
# Exit code: 0 success, skipped, or another run holds the lock; 1 failure.

emulate -L zsh
setopt pipe_fail
zmodload zsh/datetime || exit 1
zmodload -F zsh/stat b:zstat || exit 1

VERBOSE=0
MANUAL=1
for arg in "$@"; do
  case $arg in
    (--verbose|-v) VERBOSE=1 ;;
    (--now) ;;
    (--scheduled) MANUAL=0 ;;
    (*) print -u2 "usage: refresh.sh [--now] [--verbose] [--scheduled]"; exit 1 ;;
  esac
done

ORIG_PATH=${PATH:-}
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077

# ---------- 1. places and settings ----------

APP_DIR=${0:A:h:h}
BH=${BRIEFING_HOME:-$APP_DIR}
BH=${BH:a}
export BRIEFING_HOME=$BH
DATA=$BH/data
LOGS=$BH/logs
WORK=$BH/work
LIB=$APP_DIR/lib
LOCK=$DATA/.lock
PROMPT_FILE=$WORK/prompt.txt
AUTH_FILE=$WORK/.auth-status
OUTLOOK_FILE=$WORK/outlook.json   # the Outlook Web reader's file (section 22): this run only, never kept

# Settings are read, never sourced: only these keys, quotes stripped, $HOME expanded.
typeset -A CFG
CFG=(CLAUDE_BIN "" MODEL sonnet FALLBACK_MODEL haiku RUN_TIMEOUT_MINUTES 15 MAX_TURNS 60
     USAGE_PAUSE_AT 0.80 KEEP_RUN_LOGS 5)

read_config() {
  setopt local_options extended_glob
  local file=$1 line key val
  [[ -f $file && -r $file ]] || return 1
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line =~ '^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$' ]] || continue
    key=$match[2]
    val=${match[3]##[[:space:]]#}
    if [[ $val == \"* ]]; then
      val=${val#\"}; val=${val%%\"*}
    elif [[ $val == \'* ]]; then
      val=${val#\'}; val=${val%%\'*}
    else
      val=${val%%[[:space:]]\#*}
      val=${val%%[[:space:]]#}
    fi
    val=${val//\$\{HOME\}/$HOME}
    val=${val//\$HOME/$HOME}
    [[ $val == '~/'* ]] && val=$HOME/${val#'~/'}
    case $key in
      (CLAUDE_BIN|MODEL|FALLBACK_MODEL|RUN_TIMEOUT_MINUTES|MAX_TURNS|USAGE_PAUSE_AT|KEEP_RUN_LOGS) CFG[$key]=$val ;;
    esac
  done < $file
  return 0
}

# config.default first, then his config on top (so a key added in an update always has a value).
read_config $APP_DIR/config.default
read_config $BH/config

int_or() { if [[ $1 == <-> ]] && (( 10#$1 >= $3 )); then print -r -- $(( 10#$1 )); else print -r -- $2; fi }
MAX_TURNS=$(int_or "${CFG[MAX_TURNS]}" 60 1)
RUN_TIMEOUT_MINUTES=$(int_or "${CFG[RUN_TIMEOUT_MINUTES]}" 15 1)
KEEP_RUN_LOGS=$(int_or "${CFG[KEEP_RUN_LOGS]}" 5 0)
MODEL=${CFG[MODEL]:-sonnet}
FALLBACK_MODEL=${CFG[FALLBACK_MODEL]}
# claude-run.sh lets RUN_TIMEOUT_SECONDS (tests) win over the minutes; the lock and auth limits follow it.
TIMEOUT_SECS=$(( RUN_TIMEOUT_MINUTES * 60 ))
[[ ${RUN_TIMEOUT_SECONDS:-} == <-> ]] && (( RUN_TIMEOUT_SECONDS > 0 )) && TIMEOUT_SECS=$(( 10#$RUN_TIMEOUT_SECONDS ))
STALE_LOCK_SECS=$(( TIMEOUT_SECS + 300 ))
AUTH_TIMEOUT_SECS=$(( TIMEOUT_SECS < 60 ? TIMEOUT_SECS : 60 ))
# Connector wait (section 29): claude-run.sh holds the prompt back this many seconds so the claude.ai
# connectors can load first; a run that still reads nothing because they were late is tried once more
# after RETRY_DELAY_SECS. Tests only: BRIEFING_CONNECTOR_WAIT_SECS and BRIEFING_RETRY_DELAY_SECS override.
CONNECTOR_WAIT_SECS=$(int_or "${BRIEFING_CONNECTOR_WAIT_SECS:-}" 12 0)
RETRY_DELAY_SECS=$(int_or "${BRIEFING_RETRY_DELAY_SECS:-}" 20 0)

now_iso() {
  local s
  strftime -s s '%Y-%m-%dT%H:%M:%S%z' ${1:-$EPOCHSECONDS}
  print -r -- "${s[1,-3]}:${s[-2,-1]}"
}

# One line per event: to stdout (launchd.log) when quiet; appended to launchd.log when --verbose,
# so the installer's screen only shows the plain-English lines.
log() {
  local line="$(now_iso) refresh: $*"
  if (( VERBOSE )); then
    print -r -- $line >> $LOGS/launchd.log 2>/dev/null
  else
    print -r -- $line
  fi
}
say() { (( VERBOSE )) && print -r -- "$*"; return 0 }

for d in $DATA $LOGS $WORK; do
  if ! { mkdir -p -- $d && chmod 700 $d }; then
    print -u2 "refresh.sh: cannot create $d"
    exit 1
  fi
done

# ---------- 1b. scheduled start: is an update due? (section 17) ----------

# The LaunchAgent fires every hour. Skipped hours write nothing. If the check itself fails, run anyway.
if (( ! MANUAL )); then
  osascript -l JavaScript $LIB/prep.js due $BH "$(now_iso)"
  (( $? == 1 )) && exit 0
fi

# ---------- 2. run lock (section 13) ----------

HAVE_LOCK=0
RUNNER_PID=""

take_lock() {
  local -a mt
  mkdir -- $LOCK 2>/dev/null && return 0
  if zstat -A mt +mtime -- $LOCK 2>/dev/null; then
    (( EPOCHSECONDS - mt[1] > STALE_LOCK_SECS )) || return 1
    log "breaking a stale run lock ($(( EPOCHSECONDS - mt[1] )) s old)"
    rm -rf -- $LOCK
  fi
  # Retry once: after breaking a stale lock, or when the lock went away in between.
  mkdir -- $LOCK 2>/dev/null
}

# Keep the newest KEEP_RUN_LOGS of each kind of raw log (they contain email text), with their .err files.
prune_logs() {
  local prefix f
  local -a files
  for prefix in run learn revise; do
    files=($LOGS/$prefix-*.jsonl(N.On))
    for f in ${files[KEEP_RUN_LOGS+1,-1]}; do
      rm -f -- $f ${f%.jsonl}.err $f.timeout
    done
  done
}

# launchd.log above 1 MB: keep its last 256 KB, rewritten in place (launchd keeps the file open).
trim_launchd_log() {
  local f=$LOGS/launchd.log tmp=$LOGS/launchd.log.trim
  local -a size
  [[ -f $f ]] && zstat -A size +size -- $f 2>/dev/null || return 0
  (( size[1] > 1048576 )) || return 0
  if tail -c 262144 -- $f | tail -n +2 > $tmp; then
    cat -- $tmp > $f
  fi
  rm -f -- $tmp
}

cleanup() {
  (( HAVE_LOCK )) || return 0
  rm -f -- $PROMPT_FILE $AUTH_FILE $OUTLOOK_FILE $OUTLOOK_FILE.*(N)
  prune_logs
  trim_launchd_log
  rm -rf -- $LOCK
  HAVE_LOCK=0
}

tree_pids() { local p; print -r -- $1; for p in $(pgrep -P $1 2>/dev/null); do tree_pids $p; done }
kill_tree() {   # PID: stop it and everything it started (claude-run.sh, claude, the watchdog), all at once
  local -a pids
  pids=($(tree_pids $1))
  kill -TERM $pids 2>/dev/null
}

# launchd sends TERM at logout, shutdown or unload: stop claude too, record it, free the lock.
on_signal() {
  trap - TERM INT HUP
  [[ -n $RUNNER_PID ]] && kill_tree $RUNNER_PID
  RUNNER_PID=""
  log "stopped by a signal"
  [[ -n ${NOW:-} ]] && set_status failed invalid_run "stopped by a signal"
  exit 1
}

trap cleanup EXIT
trap on_signal TERM INT HUP
if ! take_lock; then
  say "Another update is running right now. Nothing to do."
  exit 0
fi
HAVE_LOCK=1

# ---------- 3. NOW ----------

T0=$EPOCHSECONDS
NOW=$(now_iso $T0)
strftime -s TS '%Y%m%d-%H%M%S' $T0

set_status() {   # KIND CODE [DETAIL]
  osascript -l JavaScript $LIB/store.js status $BH $NOW "$@" || log "store.js status $1 $2 failed (exit $?)"
}

fail() {         # CODE DETAIL
  set_status failed $1 $2
  log "failed: $1 ($2)"
  exit 1
}

# ---------- 4. find claude ----------

say "Checking Claude Code..."

CLAUDE=""
source $APP_DIR/bin/claude-path.zsh
find_claude() {
  CLAUDE=$(claude_path "${CFG[CLAUDE_BIN]}" "$ORIG_PATH") || return 1
  if [[ -n ${CFG[CLAUDE_BIN]} && $CLAUDE != ${CFG[CLAUDE_BIN]} ]]; then
    log "CLAUDE_BIN is not an executable file; using $CLAUDE"
  fi
  return 0
}

if ! find_claude; then
  say "Claude Code can't be found on this Mac. Install it and sign in, then run this again."
  fail claude_missing "claude not found"
fi
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:${CLAUDE:h}

# ---------- 5. signed in? ----------

# With a time limit, like every claude call. The output is never logged (it can name the account).
auth_ok() {
  local pid wd text
  rm -f -- $AUTH_FILE
  $CLAUDE auth status < /dev/null > $AUTH_FILE 2> /dev/null &
  pid=$!
  ( sleep $AUTH_TIMEOUT_SECS; kill -TERM $pid 2>/dev/null ) > /dev/null 2>&1 &
  wd=$!
  wait $pid
  pkill -P $wd 2>/dev/null
  kill $wd 2>/dev/null
  wait $wd 2>/dev/null
  text=""
  [[ -r $AUTH_FILE ]] && text=$(< $AUTH_FILE)
  rm -f -- $AUTH_FILE
  [[ $text =~ '"loggedIn"[[:space:]]*:[[:space:]]*true' ]]
}

# The version goes to store.js apply, which warns on the page when it changed (section 18).
claude_version() {
  local pid wd v=""
  rm -f -- $VERSION_FILE
  $CLAUDE --version < /dev/null > $VERSION_FILE 2> /dev/null &
  pid=$!
  ( sleep $AUTH_TIMEOUT_SECS; kill -TERM $pid 2>/dev/null ) > /dev/null 2>&1 &
  wd=$!
  wait $pid
  pkill -P $wd 2>/dev/null
  kill $wd 2>/dev/null
  wait $wd 2>/dev/null
  [[ -r $VERSION_FILE ]] && v=$(head -n 1 -- $VERSION_FILE)
  rm -f -- $VERSION_FILE
  v=${v%% *}
  [[ $v == <->.<->.<->* && ${#v} -le 40 ]] && print -r -- $v
}
VERSION_FILE=$WORK/claude-version.txt
export BRIEFING_CLAUDE_VERSION=$(claude_version)

if ! auth_ok; then
  say "Claude Code is signed out. Open Claude Code and sign in, then run this again."
  fail signed_out "auth status is not logged in"
fi

# ---------- 6. usage ----------

if PCT=$(osascript -l JavaScript $LIB/prep.js should-skip $BH $NOW "${CFG[USAGE_PAUSE_AT]}"); then
  PCT=${PCT//[^0-9]/}
  set_status skipped usage_high $PCT
  say "Skipped this update to save your Claude allowance (${PCT}% of the 5-hour limit used). The next scheduled update will try again."
  log "skipped: usage ${PCT}%"
  exit 0
fi

# ---------- 6b. Outlook Web reader (section 22) ----------

# Use the web reader when full Outlook Web is selected. Otherwise read locally only without a connected
# Microsoft 365 mail tool. An old file goes first, so only this run's read can count, and cleanup removes it on every
# exit, failure included. Nothing the reader saw is logged.
rm -f -- $OUTLOOK_FILE $OUTLOOK_FILE.*(N)
if osascript -l JavaScript $LIB/prep.js outlook-reader $BH; then
  /bin/zsh $APP_DIR/bin/outlook-read.sh $BH $NOW > /dev/null 2>&1 &
  RUNNER_PID=$!
  wait $RUNNER_PID
  RUNNER_PID=""
fi

# ---------- 7. prompt and allowlist ----------

if ! osascript -l JavaScript $LIB/prep.js prompt $BH $NOW > $PROMPT_FILE || [[ ! -s $PROMPT_FILE ]]; then
  say "The update couldn't start (the instructions for Claude couldn't be prepared)."
  fail invalid_run "prep.js prompt failed"
fi
if ! ALLOWED_TOOLS=$(osascript -l JavaScript $LIB/prep.js allowlist $BH) || [[ -z ${ALLOWED_TOOLS// /} ]]; then
  say "The update couldn't start (the list of read-only tools couldn't be prepared)."
  fail invalid_run "prep.js allowlist failed"
fi

# ---------- 8. run claude through the shared runner ----------

export CLAUDE_BIN=$CLAUDE MODEL FALLBACK_MODEL ALLOWED_TOOLS WORK_DIR=$WORK RUN_TIMEOUT_MINUTES CONNECTOR_WAIT_SECS
RUN_LOG=$LOGS/run-$TS.jsonl

run_claude() {   # LOG: one run through the shared runner; the exit code is left in RUN_RC
  /bin/zsh $APP_DIR/bin/claude-run.sh $PROMPT_FILE $APP_DIR/prompt/output.schema.json $1 $MAX_TURNS &
  RUNNER_PID=$!
  wait $RUNNER_PID
  RUN_RC=$?
  RUNNER_PID=""
}

# Did the run end with every switched-on connector unread because Claude had not finished loading it?
# Prints "retry NAMES" or "no", from the run log and the source switches (sections 5 and 15), nothing else.
# A connector is late when its init status is pending or none of its tools were listed (a failed or missing
# connection lists none). Left out of the check: a connector whose sources are all switched off, one that
# needs sign-in (only he can fix that), and one missing from the list while other claude.ai connectors are
# listed (never set up). Any successful tool result of a connector (ToolSearch does not count) counts as read.
# No init event in the log: "no" (a run that died is recorded by store.js, not retried).
connectors_late() {   # RUN_LOG
  /usr/bin/osascript -l JavaScript -e '
ObjC.import("Foundation");
function readText(p) {
  var t = $.NSString.stringWithContentsOfFileEncodingError(p, $.NSUTF8StringEncoding, null);
  return t.isNil() ? "" : t.js;
}
function run(a) {
  var P = {gmail: "mcp__claude_ai_Gmail__", google_calendar: "mcp__claude_ai_Google_Calendar__",
           microsoft_365: "mcp__claude_ai_Microsoft_365__", slack: "mcp__claude_ai_Slack__"};
  var S = {"gmail": "gmail", "google calendar": "google_calendar", "microsoft 365": "microsoft_365", "slack": "slack"};
  var on = {gmail: true, google_calendar: true, outlook_mail: true, outlook_calendar: true, slack: true};
  try {
    var sw = JSON.parse(readText(a[1])).sources;
    Object.keys(on).forEach(function (k) { if (sw && sw[k] === false) on[k] = false; });
  } catch (e) { /* no settings file: everything is on */ }
  var want = [];
  if (on.gmail) want.push("gmail");
  if (on.google_calendar) want.push("google_calendar");
  if (on.outlook_mail || on.outlook_calendar) want.push("microsoft_365");
  if (on.slack) want.push("slack");
  var init = null, names = {}, ok = {};
  readText(a[0]).split("\n").forEach(function (line) {
    if (line.charAt(0) !== "{") return;
    var e;
    try { e = JSON.parse(line); } catch (x) { return; }
    if (!e || typeof e !== "object") return;
    if (e.type === "system" && e.subtype === "init" && !init) init = e;
    var c = e.message && Array.isArray(e.message.content) ? e.message.content : [];
    c.forEach(function (b) {
      if (!b || typeof b !== "object") return;
      if (e.type === "assistant" && b.type === "tool_use" && b.id) names[b.id] = String(b.name || "");
      if (e.type === "user" && b.type === "tool_result" && b.is_error !== true && names[b.tool_use_id]) {
        Object.keys(P).forEach(function (k) {
          if (names[b.tool_use_id].indexOf(P[k]) === 0) ok[k] = true;
        });
      }
    });
  });
  var tools = init && Array.isArray(init.tools) ? init.tools : [];
  var servers = init && Array.isArray(init.mcp_servers) ? init.mcp_servers : [];
  function status(k) {
    for (var i = 0; i < servers.length; i++) {
      var s = servers[i];
      if (s && S[String(s.name || "").toLowerCase().replace(/^claude\.ai\s+/, "").trim()] === k)
        return String(s.status || "unknown").toLowerCase().replace(/_/g, "-");
    }
    return "absent";
  }
  if (!init) return "no";
  var anyLoaded = servers.some(function (s) { return s && /^claude\.ai\s/i.test(String(s.name || "")); });
  var late = [], other = false;
  want.forEach(function (k) {
    var st = status(k);
    if (st === "needs-auth" || (st === "absent" && anyLoaded)) return;
    var listed = tools.some(function (t) { return typeof t === "string" && t.indexOf(P[k]) === 0; });
    if (!ok[k] && (st === "pending" || !listed)) late.push(k); else other = true;
  });
  return (late.length && !other) ? "retry " + late.join(",") : "no";
}' $1 $DATA/settings.json 2>/dev/null
}

say "Reading your mail and calendar. This takes 1 to 3 minutes..."
run_claude $RUN_LOG
FIRST_LOG=""
LATE=""
if (( RUN_RC == 0 )) && LATE=$(connectors_late $RUN_LOG) && [[ $LATE == "retry "* ]]; then
  # Once, never more. The first log is kept for diagnosis (it holds no mail: nothing was read). Only the
  # second run is merged. A fresh lock time stops a run started by the next hour's schedule from breaking the lock.
  FIRST_LOG=$RUN_LOG
  log "connectors not ready (${LATE#retry }): reading once more after ${RETRY_DELAY_SECS} s, first log ${FIRST_LOG:t}"
  say "Claude had not finished connecting to your accounts, so nothing was read. Trying once more in ${RETRY_DELAY_SECS} seconds..."
  touch -- $LOCK
  if (( RETRY_DELAY_SECS > 0 )); then
    sleep $RETRY_DELAY_SECS &
    RUNNER_PID=$!
    wait $RUNNER_PID
    RUNNER_PID=""
  fi
  RUN_LOG=$LOGS/run-$TS-retry.jsonl
  run_claude $RUN_LOG
fi
rm -f -- $PROMPT_FILE
RETRY_NOTE=""
[[ -n $FIRST_LOG ]] && RETRY_NOTE=", after one retry (first log ${FIRST_LOG:t})"

# ---------- 9. check and merge (store.js decides, from evidence in the log) ----------

APPLY_ARGS=(apply $BH $RUN_LOG $NOW)
(( RUN_RC == 124 )) && APPLY_ARGS+=(timeout)
osascript -l JavaScript $LIB/store.js $APPLY_ARGS
APPLY_RC=$?

if (( APPLY_RC == 1 )); then
  # store.js could not write anything: try to leave at least a status for the page.
  set_status failed invalid_run "store.js apply failed"
fi

if (( APPLY_RC != 0 )); then
  if (( RUN_RC == 124 )); then
    say "The update took too long and was stopped. The next scheduled update will try again."
  else
    say "The update didn't finish properly. The next scheduled update will try again. Details: ${RUN_LOG%.jsonl}.err"
  fi
  log "failed: claude-run exit $RUN_RC, store.js apply exit $APPLY_RC, log ${RUN_LOG:t}$RETRY_NOTE"
  exit 1
fi

log "ok: claude-run exit $RUN_RC, log ${RUN_LOG:t}$RETRY_NOTE"
if (( VERBOSE )); then
  COUNTS=(${=$(osascript -l JavaScript -e '
ObjC.import("Foundation");
function run(a) {
  var t = $.NSString.stringWithContentsOfFileEncodingError(a[0], $.NSUTF8StringEncoding, null);
  if (t.isNil()) return "";
  var s;
  try { s = JSON.parse(t.js); } catch (e) { return ""; }
  var items = (Array.isArray(s.items) ? s.items : []).filter(function (i) {
    return i && i.status !== "done" && i.status !== "cancelled";
  });
  return items.length + " " + (Array.isArray(s.meetings) ? s.meetings.length : 0);
}' $DATA/store.json 2>/dev/null)})
  if (( ${#COUNTS} == 2 )); then
    say "Done: ${COUNTS[1]} item$( (( COUNTS[1] == 1 )) || print s), ${COUNTS[2]} meeting$( (( COUNTS[2] == 1 )) || print s)."
  else
    say "Done."
  fi
fi

# ---------- learn hook (section 12): once a day, still under the run lock ----------

# A revision that died mid-way must not stay "updating" forever (skills.js recover).
if [[ -f $LIB/skills.js ]]; then
  osascript -l JavaScript $LIB/skills.js recover $BH $NOW >/dev/null 2>&1 || log "skills.js recover failed"
  # A draft stuck on "Claude is writing the draft" is released the same way (contract section 28).
  osascript -l JavaScript $LIB/store.js recover-drafts $BH $NOW >/dev/null 2>&1 || log "store.js recover-drafts failed"
fi

LEARN=$APP_DIR/bin/learn.sh
if [[ -f $LEARN ]] && osascript -l JavaScript $LIB/prep.js learn-due $BH $NOW; then
  say "Looking for work you repeat. This can take a few minutes..."
  touch -- $LOCK   # a fresh lock time, so the scan's run is not taken for a stale lock
  LEARN_ARGS=()
  (( VERBOSE )) && LEARN_ARGS=(--verbose)
  BRIEFING_RUN_LOCK_HELD=1 /bin/zsh $LEARN $LEARN_ARGS &
  RUNNER_PID=$!
  wait $RUNNER_PID
  LEARN_RC=$?
  RUNNER_PID=""
  log "learn.sh exit $LEARN_RC"
fi

exit 0
