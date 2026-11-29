#!/bin/zsh
# Tests for app/bin/refresh.sh (docs/contract.md sections 3, 9, 12 and 13), end to end with the real
# claude-run.sh, prep.js and store.js and tests/fake-claude.sh in place of claude.
# Synthetic fixtures only (tests/fixtures/runs/refresh-*): no network, no Claude, no real mail.
# Every run uses `env -i` with a temp HOME and a system-only PATH, like launchd, so the real claude
# can't be found. Each case gets an installed-style home under ".../Application Support/...".
# Needs jq on the dev Mac. Usage: zsh tests/test-refresh.sh

emulate -L zsh
setopt pipe_fail
export LC_ALL=en_US.UTF-8

ROOT=${0:A:h:h}
APP=$ROOT/app
FIX=$ROOT/tests/fixtures/runs
# The Outlook Web reader (section 22) must never look at a real browser in tests: every run gets a fake one.
OWA_CLOSED=$ROOT/tests/fixtures/reader/closed.json
# The same for the Outlook app route (section 25): every run gets a fake Outlook that is not running.
OLK_CLOSED=$ROOT/tests/fixtures/reader/app-closed.json
export TZ=Asia/Qatar
unset BRIEFING_HOME RUN_TIMEOUT_SECONDS BRIEFING_RUN_LOCK_HELD

TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/briefing-test-refresh.XXXXXX") || exit 1
TMPROOT=${TMPROOT:A}   # resolved: refresh.sh finds its own folder with symlinks resolved
trap 'pkill -f "$TMPROOT" 2>/dev/null; chmod -R u+w "$TMPROOT" 2>/dev/null; rm -rf "$TMPROOT"' EXIT

SYS_PATH=/usr/bin:/bin:/usr/sbin:/sbin
USERHOME=$TMPROOT/user
FAKEBIN="$TMPROOT/fake bin"
mkdir -p $USERHOME "$FAKEBIN"
cp $ROOT/tests/fake-claude.sh "$FAKEBIN/claude" && chmod 700 "$FAKEBIN/claude"
G=mcp__claude_ai_Gmail__
M=mcp__claude_ai_Microsoft_365__
WRITE_RE='(send|create|update|delete|remove|reply|forward|move|draft|write|post|share|upload|download|set|add|accept|decline|respond|cancel|schedule|rule|flag|mark|archive|copy|rename|invite|patch|put)'
MSG_MISSING="Claude Code can't be found on this Mac, so nothing was updated. Ask Islam to check the setup."
MSG_SIGNED_OUT="Claude Code is signed out, so nothing was updated. Open Claude Code and sign in again."
MSG_TIMEOUT="The last update took too long and was stopped. Showing earlier data. Next try at "
MSG_INVALID="The last update didn't finish properly. Showing earlier data. Next try at "

# The search-order cases need these system places to have no claude (true on the dev Mac).
SEARCH_SAFE=1
for p in /opt/homebrew/bin/claude /usr/local/bin/claude; do [[ -e $p ]] && SEARCH_SAFE=0; done

integer PASS=0 FAIL=0 SKIP=0
typeset -a ERRS XENV WAITENV
CASE=""; H=""; S=""; TRACE=""; RC=0; RUN_HOME=""; RUN_PATH=""

begin() {
  CASE=$1; ERRS=()
  H="$(mktemp -d "$TMPROOT/case.XXXXXX")/Application Support/BriefingDashboard"
  mkdir -p $H
  cp -R $APP/bin $APP/lib $APP/prompt $APP/config.default $H/
  rm -f $H/bin/learn.sh $H/bin/revise-skill.sh   # learn hook cases add their own stub
  print -r -- "CLAUDE_BIN=\"$FAKEBIN/claude\"" > $H/config
  S=$H/data/store.json
  TRACE=$H/trace.log
  XENV=(FAKE_CLAUDE_TRACE=$TRACE FAKE_CLAUDE_STDIN=$H/stdin.txt FAKE_CLAUDE_LOG=$FIX/refresh-valid.jsonl)
  XENV+=(BRIEFING_OWA_FAKE=$OWA_CLOSED)
  XENV+=(BRIEFING_OLK_FAKE=$OLK_CLOSED)
  # Connector wait (section 29): off and no retry delay unless a case turns them on, so the other cases run fast.
  # WAITENV comes after XENV on every env line, so it wins; an empty WAITENV leaves refresh.sh's own defaults.
  WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=0 BRIEFING_RETRY_DELAY_SECS=0)
  RUN_HOME=$USERHOME
  RUN_PATH=$SYS_PATH
}
finish() {
  if (( ${#ERRS} == 0 )); then
    print -r -- "PASS $CASE"; (( PASS++ ))
  else
    print -r -- "FAIL $CASE"; local e; for e in "${ERRS[@]}"; do print -r -- "     $e"; done; (( FAIL++ ))
  fi
}
skip() { print -r -- "SKIP $1 ($2)"; (( SKIP++ )) }
cfg() { print -r -- "$1" >> $H/config }
# Installed layout: APP_DIR is the home itself. Minimal environment, like launchd.
# Manual start (--now): the schedule check is tested with run_scheduled.
run_refresh() {
  env -i HOME=$RUN_HOME PATH=$RUN_PATH TZ=$TZ LANG=en_US.UTF-8 $XENV $WAITENV /bin/zsh $H/bin/refresh.sh --now "$@" > $H/out.txt 2> $H/err.txt
  RC=$?
}
J() { local q=${@[-1]}; jq -e "${@[1,-2]}" "$q" $S >/dev/null 2>&1 || ERRS+=("jq false: $q") }
eq() { [[ "$1" == "$2" ]] || ERRS+=("${3:-value}: expected [$2], got [$1]") }
contains() { grep -qF -- "$2" "$1" 2>/dev/null || ERRS+=("${1:t} lacks: $2") }
lacks() { grep -qF -- "$2" "$1" 2>/dev/null && ERRS+=("${1:t} has: $2"); return 0 }
count() { grep -cF -- "$2" "$1" 2>/dev/null }
nlogs() { ls $H/logs 2>/dev/null | grep -cE "^$1-.*\\.$2\$" }
lock_gone() { [[ -e $H/data/.lock ]] && ERRS+=("run lock left behind"); return 0 }
seed_success() {   # one successful refresh to start from
  run_refresh; [[ $RC == 0 ]] || ERRS+=("seed run failed: $RC")
  rm -f $TRACE $H/stdin.txt
}

# ---------------------------------------------------------------- success

begin "success end to end: store, sources, logs, modes, lock removed, work/ left empty"
run_refresh; eq $RC 0 "exit code"
J '.status.last_run_ok == true and .status.last_run_kind == "refresh" and .status.message == null'
J '(.items | length) == 1 and (.meetings | length) == 1 and .status.runs[0].ok == true'
J '.status.sources.gmail.state == "ok" and .status.sources.google_calendar.state == "ok" and .status.sources.outlook_mail.state == "not_connected"'
J '.status.usage.five_hour == 0.42'
eq "$(nlogs run jsonl)" 1 "run logs"
eq "$(nlogs run err)" 1 "run .err files"
eq "$(stat -f %Lp $H/logs/run-*.jsonl)" 600 "run log mode"
for d in data logs work; do eq "$(stat -f %Lp $H/$d)" 700 "$d mode"; done
eq "$(ls -A $H/work)" "" "work/ contents"
lock_gone
finish

begin "claude is called through claude-run.sh: locked-down flags, read-only allowlist, own PATH, work/ as cwd"
mkdir -p $H/data && cp $FIX/prep-tools-m365.json $H/data/tools.json
run_refresh; eq $RC 0 "exit code"
contains $TRACE "auth status"
contains $TRACE "run cwd=$H/work"
contains $TRACE "path=$SYS_PATH:$FAKEBIN"
contains $TRACE "lockheld="
for f in "--permission-mode dontAsk" "--setting-sources user" "--no-session-persistence" "--tools ToolSearch" \
         "--output-format stream-json" "--model sonnet" "--fallback-model haiku" "--max-turns 60"; do
  contains $TRACE " $f"
done
lacks $TRACE "--bare"
ALLOWED=$(grep '^allowed ' $TRACE); ALLOWED=${ALLOWED#allowed }
[[ " $ALLOWED " == *" ${G}search_threads "* && " $ALLOWED " == *" ${M}list_calendar_events "* && " $ALLOWED " == *" ${M}get_meeting_transcript "* ]] || ERRS+=("allowlist lacks read tools: $ALLOWED")
for t in ${=ALLOWED}; do
  [[ $t == ToolSearch ]] && continue
  print -r -- ${t##*__} | grep -qiE $WRITE_RE && ERRS+=("write tool allowed: $t")
done
[[ " $ALLOWED " == *" ${M}read_resource "* || " $ALLOWED " == *" ${M}outlook_email_search "* ]] && ERRS+=("non-matching M365 tool allowed")
eq "$(grep -c '{{' $H/stdin.txt)" 0 "prompt lines with {{"
contains $H/stdin.txt "## CURRENT STATE"
contains $H/stdin.txt "at most 30, most important first."
finish

begin "claude-run.sh denies every Slack write tool; with Slack connected the run allows exactly the four Slack read tools"
mkdir -p $H/data && cp $FIX/slack-tools.json $H/data/tools.json
run_refresh; eq $RC 0 "exit code"
ARGS_LINE=$(grep '^args ' $TRACE)
DENIED=${ARGS_LINE#*--disallowedTools }
for t in slack_send_message slack_send_message_draft slack_schedule_message slack_add_reaction slack_create_canvas \
         slack_update_canvas slack_create_conversation slack_create_list slack_update_list slack_add_list_record \
         slack_update_list_record slack_complete_file_upload slack_get_file_upload_url; do
  [[ " $DENIED " == *" mcp__claude_ai_Slack__$t "* ]] || ERRS+=("not denied: $t")
done
ALLOWED=$(grep '^allowed ' $TRACE); ALLOWED=${ALLOWED#allowed }
eq "$(print -r -- $ALLOWED | tr ' ' '\n' | grep '^mcp__claude_ai_Slack__' | tr '\n' ' ')" \
  "mcp__claude_ai_Slack__slack_search_public_and_private mcp__claude_ai_Slack__slack_search_public mcp__claude_ai_Slack__slack_read_thread mcp__claude_ai_Slack__slack_read_user_profile " "allowed Slack tools"
for t in ${=ALLOWED}; do
  [[ $t == mcp__claude_ai_Slack__* && " $DENIED " == *" $t "* ]] && ERRS+=("allowed and denied: $t")
done
finish

begin "quiet by default: one log line, nothing else"
run_refresh; eq $RC 0 "exit code"
eq "$(wc -l < $H/out.txt | tr -d ' ')" 1 "stdout lines"
[[ $(cat $H/out.txt) =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\+03:00 refresh: ok: claude-run exit 0, log run-[0-9]{8}-[0-9]{6}\.jsonl$' ]] || ERRS+=("log line: $(cat $H/out.txt)")
eq "$(cat $H/err.txt)" "" "stderr"
finish

begin "--verbose prints plain-English progress (log line goes to launchd.log)"
run_refresh --verbose; eq $RC 0 "exit code"
eq "$(cat $H/out.txt)" $'Checking Claude Code...\nReading your mail and calendar. This takes 1 to 3 minutes...\nDone: 1 item, 1 meeting.' "stdout"
contains $H/logs/launchd.log "refresh: ok: claude-run exit 0"
finish

begin "second run: SINCE comes from the last success (normal read limit)"
seed_success
run_refresh; eq $RC 0 "exit code"
contains $H/stdin.txt "at most 15, most important first."
J '.status.runs | length == 2'
finish

begin "dev mode: the repo's refresh.sh with BRIEFING_HOME writes only into that home"
DEV_BEFORE=$( [[ -e $APP/data ]] && stat -f %m $APP/data || print none )
H=$(mktemp -d "$TMPROOT/dev home.XXXXXX"); S=$H/data/store.json; TRACE=$H/trace.log
print -r -- $'CLAUDE_BIN="'"$FAKEBIN/claude"$'"\nLEARN_AFTER_HOUR="24"' > $H/config
XENV=(FAKE_CLAUDE_TRACE=$TRACE FAKE_CLAUDE_LOG=$FIX/refresh-valid.jsonl BRIEFING_HOME=$H)
XENV+=(BRIEFING_OWA_FAKE=$OWA_CLOSED)
env -i HOME=$USERHOME PATH=$SYS_PATH TZ=$TZ $XENV $WAITENV /bin/zsh $APP/bin/refresh.sh > $H/out.txt 2> $H/err.txt; RC=$?
eq $RC 0 "exit code"
J '.status.last_run_ok == true'
eq "$( [[ -e $APP/data ]] && stat -f %m $APP/data || print none )" "$DEV_BEFORE" "repo app/data"
finish

# ---------------------------------------------------------------- scheduled start (section 17)

# Started by the schedule: no flag, so refresh.sh asks prep.js due first.
run_scheduled() {
  env -i HOME=$RUN_HOME PATH=$RUN_PATH TZ=$TZ LANG=en_US.UTF-8 $XENV $WAITENV /bin/zsh $H/bin/refresh.sh --scheduled > $H/out.txt 2> $H/err.txt
  RC=$?
}
last_run_at() { jq --arg a "$1" '.status.runs[0].at = $a' $S > $H/s.tmp && mv $H/s.tmp $S }

begin "scheduled start, not due: exits 0 quietly, claude is never called, nothing is written"
seed_success
last_run_at "2099-01-01T00:00:00+03:00"
SUM=$(shasum $S)
LOGS_BEFORE=$(ls -A $H/logs)
run_scheduled; eq $RC 0 "exit code"
[[ -e $TRACE ]] && ERRS+=("claude was called: $(cat $TRACE)")
eq "$(cat $H/out.txt)$(cat $H/err.txt)" "" "output"
eq "$(shasum $S)" "$SUM" "store.json"
eq "$(ls -A $H/logs)" "$LOGS_BEFORE" "logs"
lock_gone
finish

begin "scheduled start, due: runs like a manual start"
seed_success
last_run_at "2020-01-01T00:00:00+03:00"
run_scheduled; eq $RC 0 "exit code"
contains $TRACE "run cwd=$H/work"
J '.status.runs | length == 2'
finish

begin "manual starts (--now and --verbose) skip the schedule check"
seed_success
last_run_at "2099-01-01T00:00:00+03:00"
run_refresh; eq $RC 0 "exit code with --now"
contains $TRACE "run cwd=$H/work"
rm -f $TRACE
run_refresh --verbose; eq $RC 0 "exit code with --verbose"
contains $TRACE "run cwd=$H/work"
finish

# ---------------------------------------------------------------- finding claude

if (( SEARCH_SAFE )); then
  begin "config missing: config.default is used and claude is found on the inherited PATH"
  rm -f $H/config
  RUN_PATH="$FAKEBIN:$SYS_PATH"
  run_refresh; eq $RC 0 "exit code"
  contains $TRACE "run cwd=$H/work"
  contains $TRACE " --max-turns 60"
  finish

  begin "CLAUDE_BIN pointing at a missing file: the usual places are searched (~/.local/bin)"
  print -r -- 'CLAUDE_BIN="$HOME/gone/claude"' > $H/config
  RUN_HOME=$TMPROOT/user-local
  mkdir -p $RUN_HOME/.local/bin && cp "$FAKEBIN/claude" $RUN_HOME/.local/bin/claude
  run_refresh; eq $RC 0 "exit code"
  contains $TRACE "path=$SYS_PATH:$RUN_HOME/.local/bin"
  contains $H/out.txt "CLAUDE_BIN is not an executable file"
  finish

  begin "no claude anywhere: claude_missing status, exit 1, nothing run"
  print -r -- 'CLAUDE_BIN=""' > $H/config
  run_refresh; eq $RC 1 "exit code"
  J --arg m "$MSG_MISSING" '.status.message == $m and .status.message_level == "error"'
  J '.status.last_run_kind == "failed" and .status.last_run_ok == false and (.status.runs[0].note | startswith("claude_missing"))'
  eq "$(nlogs run jsonl)" 0 "run logs"
  lock_gone
  finish
else
  skip "claude search order cases" "a claude exists in /opt/homebrew/bin or /usr/local/bin"
fi

# ---------------------------------------------------------------- auth and usage

begin "signed out: signed_out status, exit 1, claude never asked to run"
XENV+=(FAKE_CLAUDE_LOGGED_IN=false)
run_refresh; eq $RC 1 "exit code"
J --arg m "$MSG_SIGNED_OUT" '.status.message == $m and .status.last_run_kind == "failed"'
contains $TRACE "auth status"
lacks $TRACE "run cwd="
eq "$(nlogs run jsonl)" 0 "run logs"
lock_gone
finish

begin "auth status that hangs is stopped and counts as signed out"
XENV+=(FAKE_CLAUDE_AUTH_SLEEP=30 RUN_TIMEOUT_SECONDS=2)
T0=$SECONDS
run_refresh; eq $RC 1 "exit code"
(( SECONDS - T0 < 12 )) || ERRS+=("took $(( SECONDS - T0 )) s")
J --arg m "$MSG_SIGNED_OUT" '.status.message == $m'
lock_gone
finish

begin "usage high: skipped with the percentage, data and last success kept, claude not run"
XENV=(FAKE_CLAUDE_TRACE=$TRACE FAKE_CLAUDE_LOG=$FIX/refresh-busy.jsonl)
XENV+=(BRIEFING_OWA_FAKE=$OWA_CLOSED)
seed_success   # leaves usage.json at 91% until 2100
BEFORE=$(jq -S '{items, meetings, last: .status.last_success_at}' $S)
run_refresh; eq $RC 0 "exit code"
J '.status.last_run_kind == "skipped" and .status.message_level == "info"'
J '.status.message | startswith("Skipped an update to save your Claude allowance (91% of the 5-hour limit used). Next try at ")'
J '.status.runs[0].note == "usage_high: 91"'
eq "$(jq -S '{items, meetings, last: .status.last_success_at}' $S)" "$BEFORE" "data and last success"
lacks $TRACE "run cwd="
eq "$(nlogs run jsonl)" 1 "run logs"
contains $H/out.txt "refresh: skipped: usage 91%"
cfg 'USAGE_PAUSE_AT="0.95"'
run_refresh; eq $RC 0 "exit code with a higher threshold"
J '.status.last_run_kind == "refresh"'
lock_gone
finish

# ---------------------------------------------------------------- failed runs

begin "run timeout (RUN_TIMEOUT_SECONDS=2, sleeping claude): exit 124 path, timeout status, exit 1"
seed_success
XENV+=(FAKE_CLAUDE_SLEEP=30 RUN_TIMEOUT_SECONDS=2)
LAST=$(jq -r .status.last_success_at $S)
T0=$SECONDS
run_refresh; eq $RC 1 "exit code"
(( SECONDS - T0 < 15 )) || ERRS+=("took $(( SECONDS - T0 )) s")
J --arg m "$MSG_TIMEOUT" '.status.message | startswith($m)'
J '.status.last_run_ok == false and (.status.runs[0].note | startswith("Stopped by the watchdog"))'
J --arg l "$LAST" '.status.last_success_at == $l and (.items | length) == 1'
contains $H/out.txt "claude-run exit 124"
lock_gone
finish

begin "claude exits non-zero with an error result: invalid run, data kept, exit 1"
seed_success
XENV+=(FAKE_CLAUDE_EXIT=1)
XENV[3]=FAKE_CLAUDE_LOG=$FIX/refresh-error.jsonl
run_refresh; eq $RC 1 "exit code"
J --arg m "$MSG_INVALID" '.status.message | startswith($m)'
J '.status.runs[0].ok == false and (.status.runs[0].note | contains("error_max_turns")) and (.items | length) == 1'
contains $H/out.txt "claude-run exit 1, store.js apply exit 2"
lock_gone
finish

begin "claude exits non-zero with no output: invalid run, exit 1"
XENV=(FAKE_CLAUDE_TRACE=$TRACE FAKE_CLAUDE_EXIT=3)
XENV+=(BRIEFING_OWA_FAKE=$OWA_CLOSED)
run_refresh; eq $RC 1 "exit code"
J --arg m "$MSG_INVALID" '.status.message | startswith($m)'
J '.status.runs[0].note | contains("No result event")'
finish

# ---------------------------------------------------------------- run lock

begin "run lock held by a live run: exit 0 quietly, nothing touched, lock kept"
mkdir -p $H/data/.lock
run_refresh; eq $RC 0 "exit code"
eq "$(cat $H/out.txt $H/err.txt)" "" "output"
[[ -e $S ]] && ERRS+=("store.json written")
[[ -e $TRACE ]] && ERRS+=("claude was called")
[[ -d $H/data/.lock ]] || ERRS+=("someone else's lock was removed")
run_refresh --verbose; eq $RC 0 "verbose exit code"
eq "$(cat $H/out.txt)" "Another update is running right now. Nothing to do." "verbose output"
finish

begin "run lock just under timeout + 5 min is still respected"
mkdir -p $H/data/.lock
touch -t $(date -v-19M +%Y%m%d%H%M.%S) $H/data/.lock
run_refresh; eq $RC 0 "exit code"
[[ -e $TRACE ]] && ERRS+=("claude was called")
[[ -d $H/data/.lock ]] || ERRS+=("lock removed")
finish

begin "stale run lock older than timeout + 5 min is broken and the run goes ahead"
mkdir -p $H/data/.lock
touch -t $(date -v-21M +%Y%m%d%H%M.%S) $H/data/.lock
run_refresh; eq $RC 0 "exit code"
J '.status.last_run_ok == true'
contains $H/out.txt "breaking a stale run lock"
lock_gone
finish

# ---------------------------------------------------------------- housekeeping

begin "log pruning keeps the newest KEEP_RUN_LOGS of each kind, with their .err files"
cfg 'KEEP_RUN_LOGS="3"'
mkdir -p $H/logs
for i in 1 2 3 4 5 6; do : > $H/logs/run-20260101-00000$i.jsonl; : > $H/logs/run-20260101-00000$i.err; done
for i in 1 2 3 4 5; do : > $H/logs/learn-20260101-00000$i.jsonl; : > $H/logs/learn-20260101-00000$i.err; done
: > $H/logs/revise-20260101-000001.jsonl
run_refresh; eq $RC 0 "exit code"
eq "$(nlogs run jsonl)" 3 "run logs"
eq "$(nlogs run err)" 3 "run .err files"
[[ -e $H/logs/run-20260101-000006.jsonl && -e $H/logs/run-20260101-000005.jsonl && ! -e $H/logs/run-20260101-000004.jsonl ]] || ERRS+=("wrong run logs kept: $(ls $H/logs)")
eq "$(nlogs learn jsonl)" 3 "learn logs"
[[ -e $H/logs/learn-20260101-000003.jsonl && ! -e $H/logs/learn-20260101-000002.err ]] || ERRS+=("wrong learn logs kept")
eq "$(nlogs revise jsonl)" 1 "revise logs"
finish

begin "launchd.log above 1 MB is trimmed in place to its tail; a small one is left alone"
mkdir -p $H/logs
{ head -c 1572864 /dev/zero | tr '\0' 'x' | fold -w 99; print; print -r -- "LAST LINE MARKER" } > $H/logs/launchd.log
INODE=$(stat -f %i $H/logs/launchd.log)
run_refresh; eq $RC 0 "exit code"
SIZE=$(stat -f %z $H/logs/launchd.log)
(( SIZE > 0 && SIZE <= 262144 )) || ERRS+=("size after trim: $SIZE")
eq "$(tail -n 1 $H/logs/launchd.log)" "LAST LINE MARKER" "last line kept"
eq "$(stat -f %i $H/logs/launchd.log)" "$INODE" "same file (inode)"
head -c 500000 /dev/zero | tr '\0' 'y' > $H/logs/launchd.log
run_refresh
eq "$(stat -f %z $H/logs/launchd.log)" 500000 "small log size"
finish

# ---------------------------------------------------------------- learn hook

LEARN_STUB='#!/bin/zsh
print -r -- "held=${BRIEFING_RUN_LOCK_HELD:-} home=${BRIEFING_HOME:-} lock=$([[ -d $BRIEFING_HOME/data/.lock ]] && print yes || print no) args=$*" >> "$BRIEFING_HOME/learn-called.txt"
exit 7'

begin "learn hook: due, so learn.sh runs under the run lock with BRIEFING_RUN_LOCK_HELD=1; its failure is only logged"
print -r -- $LEARN_STUB > $H/bin/learn.sh
cfg 'LEARN_AFTER_HOUR="0"'
run_refresh; eq $RC 0 "exit code"
eq "$(cat $H/learn-called.txt 2>/dev/null)" "held=1 home=$H lock=yes args=" "learn.sh saw"
contains $H/out.txt "refresh: learn.sh exit 7"
lock_gone
rm -f $H/learn-called.txt
run_refresh --verbose; eq $RC 0 "verbose exit code"
eq "$(cat $H/learn-called.txt 2>/dev/null)" "held=1 home=$H lock=yes args=--verbose" "learn.sh args with --verbose"
contains $H/out.txt "Looking for work you repeat."
finish

begin "learn hook: not before LEARN_AFTER_HOUR, not twice a day, not after a failed refresh, not when learn.sh is missing"
print -r -- $LEARN_STUB > $H/bin/learn.sh
cfg 'LEARN_AFTER_HOUR="24"'
run_refresh; eq $RC 0 "exit code"
[[ -e $H/learn-called.txt ]] && ERRS+=("ran before LEARN_AFTER_HOUR")
cfg 'LEARN_AFTER_HOUR="0"'
jq --arg t "$(date +%Y-%m-%d)T00:00:00+03:00" '.skills.last_learn_at = $t' $S > $S.new && mv $S.new $S
run_refresh; eq $RC 0 "exit code (learned today)"
[[ -e $H/learn-called.txt ]] && ERRS+=("ran twice in a day")
jq '.skills.last_learn_at = null' $S > $S.new && mv $S.new $S
XENV+=(FAKE_CLAUDE_EXIT=1)
XENV[3]=FAKE_CLAUDE_LOG=$FIX/refresh-error.jsonl
run_refresh; eq $RC 1 "exit code (failed refresh)"
[[ -e $H/learn-called.txt ]] && ERRS+=("ran after a failed refresh")
rm -f $H/bin/learn.sh
XENV=(FAKE_CLAUDE_TRACE=$TRACE FAKE_CLAUDE_LOG=$FIX/refresh-valid.jsonl)
XENV+=(BRIEFING_OWA_FAKE=$OWA_CLOSED)
run_refresh; eq $RC 0 "exit code (no learn.sh)"
lacks $H/out.txt "learn.sh"
finish

# ---------------------------------------------------------------- signals and arguments

begin "SIGTERM during the run: claude stopped, failure recorded, lock removed, exit 1"
XENV+=(FAKE_CLAUDE_SLEEP=30)
env -i HOME=$RUN_HOME PATH=$RUN_PATH TZ=$TZ $XENV $WAITENV /bin/zsh $H/bin/refresh.sh --scheduled > $H/out.txt 2> $H/err.txt &
RPID=$!
for i in {1..50}; do grep -q "run cwd" $TRACE 2>/dev/null && break; sleep 0.2; done
sleep 0.5
kill -TERM $RPID
wait $RPID; RC=$?
eq $RC 1 "exit code"
sleep 0.5
pgrep -f "$TMPROOT/fake bin/claude -p" >/dev/null && ERRS+=("claude still running")
J --arg m "$MSG_INVALID" '.status.message | startswith($m)'
J '.status.runs[0].note | contains("stopped by a signal")'
contains $H/out.txt "stopped by a signal"
lock_gone
finish

begin "unknown argument: usage on stderr, exit 1, nothing created"
run_refresh --bogus; eq $RC 1 "exit code"
contains $H/err.txt "usage: refresh.sh [--now] [--verbose] [--scheduled]"
[[ -e $H/data ]] && ERRS+=("data/ created")
finish

begin "zsh -n is clean for refresh.sh and the fake claude"
zsh -n $APP/bin/refresh.sh 2>$TMPROOT/n.err || ERRS+=("refresh.sh: $(cat $TMPROOT/n.err)")
zsh -n $ROOT/tests/fake-claude.sh 2>$TMPROOT/n.err || ERRS+=("fake-claude.sh: $(cat $TMPROOT/n.err)")
finish


begin "claude_path: a broken pin and a dangling ~/.local/bin/claude fall back to the newest installed copy"
FH=$(mktemp -d "$TMPROOT/fakehome.XXXXXX")
mkdir -p $FH/.local/bin $FH/.local/share/claude/versions "$FH/Library/Application Support/Claude/claude-code/2.1.330/abc/claude.app/Contents/MacOS"
ln -s $FH/gone/claude $FH/.local/bin/claude
for v in 2.1.9 2.1.10; do print '#!/bin/sh' > $FH/.local/share/claude/versions/$v; chmod 755 $FH/.local/share/claude/versions/$v; done
print '#!/bin/sh' > "$FH/Library/Application Support/Claude/claude-code/2.1.330/abc/claude.app/Contents/MacOS/claude"
chmod 755 "$FH/Library/Application Support/Claude/claude-code/2.1.330/abc/claude.app/Contents/MacOS/claude"
eq "$(HOME=$FH zsh -c "source $APP/bin/claude-path.zsh; claude_path /nowhere/claude ''")" "$FH/.local/share/claude/versions/2.1.10" "native versions, newest"
rm -rf $FH/.local/share/claude/versions
eq "$(HOME=$FH zsh -c "source $APP/bin/claude-path.zsh; claude_path '' ''")" "$FH/Library/Application Support/Claude/claude-code/2.1.330/abc/claude.app/Contents/MacOS/claude" "desktop app copy"
eq "$(HOME=$FH zsh -c "source $APP/bin/claude-path.zsh; claude_path '$FAKEBIN/claude' ''")" "$FAKEBIN/claude" "a working pin wins"
rm -rf "$FH/Library"
HOME=$FH zsh -c "source $APP/bin/claude-path.zsh; claude_path '' ''" >/dev/null && ERRS+=("found a claude where there is none")
finish

begin "a run passes the claude version to the store"
XENV+=(FAKE_CLAUDE_VERSION=2.1.321); run_refresh
eq $RC 0 "exit code"
J '.status.claude.version == "2.1.321"'
finish


# ---------------------------------------------------------------- connector wait and one retry (section 29)

# Floats for the timing checks. The cases use waits of 1 to 3 seconds (the real default is 12).
zmodload zsh/datetime
CALLS() { cat $H/calls.txt 2>/dev/null || print 0 }
no_leftovers() {   # nothing of the case's runner, claude or feeder is still alive
  sleep 0.5
  pgrep -f "$H/bin/claude-run.sh" >/dev/null && ERRS+=("claude-run.sh processes left behind")
  pgrep -f "$TMPROOT/fake bin/claude -p" >/dev/null && ERRS+=("claude still running")
  return 0
}
ge() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a >= b) }' }

begin "connector wait: the prompt arrives after the wait as one stream-json message; flags and allowlist are those of wait 0"
run_refresh; eq $RC 0 "exit code (wait 0)"
cp $TRACE $H/trace-0.log; rm -f $TRACE
contains $H/trace-0.log "stdin-mode plain"
lacks $H/trace-0.log "--input-format"
WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=2 BRIEFING_RETRY_DELAY_SECS=0)
float T0=$EPOCHREALTIME
run_refresh; eq $RC 0 "exit code (wait 2)"
ge $(( EPOCHREALTIME - T0 )) 1.9 || ERRS+=("run took $(( EPOCHREALTIME - T0 )) s, less than the wait")
contains $TRACE "stdin-mode stream-json"
contains $TRACE "stream-json lines=1 valid=yes"
contains $TRACE " --input-format stream-json"
W=$(grep '^stdin-wait ' $TRACE | cut -d' ' -f2)
ge ${W:-0} 1.9 || ERRS+=("the prompt arrived after ${W:-?} s")
A0=$(grep '^args ' $H/trace-0.log); A2=$(grep '^args ' $TRACE)
eq "${A2/ --input-format stream-json/}" "$A0" "flags apart from --input-format"
eq "$(grep '^allowed ' $TRACE)" "$(grep '^allowed ' $H/trace-0.log)" "allowlist"
contains $H/stdin.txt "## CURRENT STATE"
contains $H/stdin.txt "at most 15, most important first."   # the second run: SINCE comes from the first
J '.status.last_run_ok == true and .status.sources.gmail.state == "ok" and (.items | length) == 1'
eq "$(nlogs run jsonl)" 2 "run logs (one per run)"
eq "$(ls -A $H/work)" "" "work/ contents"
lock_gone; no_leftovers
finish

begin "refresh.sh sets the wait to 12 s by default (a stray CONNECTOR_WAIT_SECS is ignored); the test override takes whole numbers only"
cat > $H/bin/claude-run.sh <<'STUB'
#!/bin/zsh
print -r -- "wait=${CONNECTOR_WAIT_SECS-unset}" >> "$RUNNER_OUT"
cp "$RUNNER_FIXTURE" "$3"
STUB
XENV+=(RUNNER_OUT=$H/runner.txt RUNNER_FIXTURE=$FIX/refresh-valid.jsonl CONNECTOR_WAIT_SECS=99)
WAITENV=();                                       run_refresh; eq $RC 0 "exit code (default)"
WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=5);         run_refresh; eq $RC 0 "exit code (5)"
WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=abc);       run_refresh; eq $RC 0 "exit code (abc)"
WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=0);         run_refresh; eq $RC 0 "exit code (0)"
eq "$(tr '\n' ' ' < $H/runner.txt)" "wait=12 wait=5 wait=12 wait=0 " "wait seen by claude-run.sh"
finish

begin "learn.sh sets the wait to 12 s by default and takes the same test override"
cp $APP/bin/learn.sh $H/bin/learn.sh
cat > $H/bin/claude-run.sh <<'STUB'
#!/bin/zsh
print -r -- "wait=${CONNECTOR_WAIT_SECS-unset}" >> "$RUNNER_OUT"
cp "$RUNNER_FIXTURE" "$3"
STUB
LRUN() { env -i HOME=$USERHOME PATH=$SYS_PATH TZ=$TZ BRIEFING_HOME=$H BRIEFING_NOW=2026-11-09T09:00:00+03:00 RUNNER_OUT=$H/runner.txt RUNNER_FIXTURE=$FIX/learn-valid.jsonl CONNECTOR_WAIT_SECS=99 "$@" /bin/zsh $H/bin/learn.sh > $H/out.txt 2> $H/err.txt; RC=$? }
LRUN; eq $RC 0 "exit code (default)"
LRUN BRIEFING_CONNECTOR_WAIT_SECS=3; eq $RC 0 "exit code (3)"
LRUN BRIEFING_CONNECTOR_WAIT_SECS=x1; eq $RC 0 "exit code (x1)"
eq "$(tr '\n' ' ' < $H/runner.txt)" "wait=12 wait=3 wait=12 " "wait seen by claude-run.sh"
finish

# One retry. CALLS counts the claude -p calls; the late fixtures show connectors still loading and no tool calls.
retry_case() {   # TITLE LOGS EXPECTED_CALLS EXPECTED_RC [SETTINGS_JSON] [extra env words...]
  begin "$1"
  XENV+=(FAKE_CLAUDE_COUNT_FILE=$H/calls.txt "FAKE_CLAUDE_LOGS=$2")
  [[ -n ${6:-} ]] && XENV+=(${@[6,-1]})
  WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=0 BRIEFING_RETRY_DELAY_SECS=0)
  if [[ -n ${5:-} ]]; then mkdir -p $H/data; print -r -- $5 > $H/data/settings.json; fi
  run_refresh --verbose
  eq $RC $4 "exit code"
  eq "$(CALLS)" $3 "claude -p calls"
  lock_gone; no_leftovers
}
OFF_ALL='{"sources":{"gmail":false,"google_calendar":false,"outlook_mail":false,"outlook_calendar":false,"slack":false}}'
GMAIL_ONLY='{"sources":{"gmail":true,"google_calendar":false,"outlook_mail":false,"outlook_calendar":false,"slack":false}}'

begin "late connectors: the run is repeated once after the delay, only the second run is merged, the first log is kept"
XENV+=(FAKE_CLAUDE_COUNT_FILE=$H/calls.txt "FAKE_CLAUDE_LOGS=$FIX/refresh-late.jsonl $FIX/refresh-valid.jsonl")
WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=0 BRIEFING_RETRY_DELAY_SECS=2)
float T0=$EPOCHREALTIME
run_refresh --verbose; eq $RC 0 "exit code"
ge $(( EPOCHREALTIME - T0 )) 1.9 || ERRS+=("no delay before the retry: $(( EPOCHREALTIME - T0 )) s")
eq "$(CALLS)" 2 "claude -p calls"
eq "$(nlogs run jsonl)" 2 "run logs"
eq "$(ls $H/logs | grep -cE '^run-[0-9]{8}-[0-9]{6}\.jsonl$')" 1 "first log"
eq "$(ls $H/logs | grep -cE '^run-[0-9]{8}-[0-9]{6}-retry\.jsonl$')" 1 "retry log"
grep -q '"status":"pending"' $H/logs/run-[0-9]*[0-9].jsonl || ERRS+=("the first log is not the late one")
grep -q '"status":"connected"' $H/logs/run-*-retry.jsonl || ERRS+=("the retry log is not the second run")
J '(.status.runs | length) == 1 and .status.runs[0].ok == true and .status.last_run_ok == true'
J '.status.sources.gmail.state == "ok" and .status.sources.google_calendar.state == "ok" and (.items | length) == 1'
contains $H/logs/launchd.log "refresh: connectors not ready (gmail,google_calendar): reading once more after 2 s, first log run-"
contains $H/logs/launchd.log ", after one retry (first log run-"
eq "$(count $H/logs/launchd.log 'reading once more')" 1 "retry lines"
eq "$(cat $H/out.txt)" $'Checking Claude Code...\nReading your mail and calendar. This takes 1 to 3 minutes...\nClaude had not finished connecting to your accounts, so nothing was read. Trying once more in 2 seconds...\nDone: 1 item, 1 meeting.' "stdout"
contains $H/stdin.txt "## CURRENT STATE"
eq "$(ls -A $H/work)" "" "work/ contents"
lock_gone; no_leftovers
finish

retry_case "late connectors again on the retry: still only one retry, the unread second run is recorded as it is" \
  "$FIX/refresh-late.jsonl" 2 0
J '(.status.runs | length) == 1 and .status.sources.gmail.state == "error" and .status.sources.google_calendar.state == "error"'
J '.status.sources.gmail.detail == "Not read in this run"'
eq "$(count $H/logs/launchd.log "reading once more")" 1 "retry lines"
finish

retry_case "no retry when the first run read something (Gmail read, Calendar late)" "$FIX/refresh-late-partial.jsonl" 1 0
J '.status.sources.gmail.state == "ok"'
finish

retry_case "no retry when the connectors were ready but the model read nothing" "$FIX/refresh-unread.jsonl" 1 0
J '.status.sources.gmail.state == "error"'
finish

retry_case "no retry when the connectors need signing in (only he can fix that)" "$FIX/refresh-late-needsauth.jsonl" 1 0
finish

retry_case "no retry when every connector source is switched off" "$FIX/refresh-late.jsonl" 1 0 "$OFF_ALL"
J '.status.sources.gmail.state == "off" and .status.sources.google_calendar.state == "off"'
finish

retry_case "a switched-off source is left out of the check: the one still on is late, so the run is repeated once" \
  "$FIX/refresh-late.jsonl $FIX/refresh-valid.jsonl" 2 0 "$GMAIL_ONLY"
J '.status.sources.gmail.state == "ok" and .status.sources.google_calendar.state == "off"'
finish

retry_case "no connector listed at all counts as late: the run is repeated once" \
  "$FIX/refresh-late-absent.jsonl $FIX/refresh-valid.jsonl" 2 0
J '.status.sources.gmail.state == "ok"'
finish

retry_case "no retry after a failed run, even with late connectors in its log (exit code 1 and an error result)" \
  "$FIX/refresh-late.jsonl" 1 0 "" FAKE_CLAUDE_EXIT=1
finish

begin "usage skip still applies with the connector wait: the skipped run never starts claude or waits"
XENV=(FAKE_CLAUDE_TRACE=$TRACE FAKE_CLAUDE_LOG=$FIX/refresh-busy.jsonl BRIEFING_OWA_FAKE=$OWA_CLOSED BRIEFING_OLK_FAKE=$OLK_CLOSED)
WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=1 BRIEFING_RETRY_DELAY_SECS=0)
seed_success
float T0=$EPOCHREALTIME
run_refresh; eq $RC 0 "exit code"
J '.status.last_run_kind == "skipped" and (.status.message | startswith("Skipped an update to save your Claude allowance (91%"))'
lacks $TRACE "run cwd="
ge 0.9 $(( EPOCHREALTIME - T0 )) || ERRS+=("the skipped run waited: $(( EPOCHREALTIME - T0 )) s")
lock_gone
finish

begin "claude exits during the wait: the runner returns at once with claude's exit code, no feeder is left, no retry"
XENV+=(FAKE_CLAUDE_DIE_EARLY=1 FAKE_CLAUDE_EXIT=3 FAKE_CLAUDE_COUNT_FILE=$H/calls.txt)
WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=6 BRIEFING_RETRY_DELAY_SECS=0)
float T0=$EPOCHREALTIME
run_refresh; eq $RC 1 "exit code"
ge 4 $(( EPOCHREALTIME - T0 )) || ERRS+=("waited for the feeder: $(( EPOCHREALTIME - T0 )) s")
contains $TRACE "died early"
contains $H/out.txt "claude-run exit 3"
J --arg m "$MSG_INVALID" '.status.message | startswith($m)'
eq "$(nlogs run jsonl)" 1 "run logs (no retry)"
lock_gone; no_leftovers
finish

begin "watchdog during the wait: claude is stopped, exit 124 path, timeout status, no feeder left"
XENV+=(RUN_TIMEOUT_SECONDS=2)
WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=8 BRIEFING_RETRY_DELAY_SECS=0)
float T0=$EPOCHREALTIME
run_refresh; eq $RC 1 "exit code"
ge 7 $(( EPOCHREALTIME - T0 )) || ERRS+=("not stopped by the watchdog: $(( EPOCHREALTIME - T0 )) s")
lacks $TRACE "stdin-wait"
contains $H/out.txt "claude-run exit 124"
J --arg m "$MSG_TIMEOUT" '.status.message | startswith($m)'
lock_gone; no_leftovers
finish

begin "SIGTERM during the wait: claude and the feeder are stopped, failure recorded, lock removed"
WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=15 BRIEFING_RETRY_DELAY_SECS=0)
env -i HOME=$RUN_HOME PATH=$RUN_PATH TZ=$TZ $XENV $WAITENV /bin/zsh $H/bin/refresh.sh --scheduled > $H/out.txt 2> $H/err.txt &
RPID=$!
for i in {1..50}; do grep -q "run cwd" $TRACE 2>/dev/null && break; sleep 0.2; done
sleep 0.5
float T0=$EPOCHREALTIME
kill -TERM $RPID
wait $RPID; RC=$?
eq $RC 1 "exit code"
ge 5 $(( EPOCHREALTIME - T0 )) || ERRS+=("took $(( EPOCHREALTIME - T0 )) s to stop")
J '.status.runs[0].note | contains("stopped by a signal")'
lacks $TRACE "stdin-wait"
lock_gone; no_leftovers
finish

begin "SIGTERM during the retry delay: the wait for the retry ends, failure recorded, lock removed"
cat > $H/bin/claude-run.sh <<'STUB'
#!/bin/zsh
cp "$RUNNER_FIXTURE" "$3"
STUB
XENV+=(RUNNER_FIXTURE=$FIX/refresh-late.jsonl)
WAITENV=(BRIEFING_CONNECTOR_WAIT_SECS=0)   # the retry delay stays at its default of 20 s
env -i HOME=$RUN_HOME PATH=$RUN_PATH TZ=$TZ $XENV $WAITENV /bin/zsh $H/bin/refresh.sh --scheduled > $H/out.txt 2> $H/err.txt &
RPID=$!
for i in {1..60}; do grep -q "reading once more after 20 s" $H/out.txt 2>/dev/null && break; sleep 0.2; done
contains $H/out.txt "refresh: connectors not ready (gmail,google_calendar): reading once more after 20 s"
sleep 0.5
float T0=$EPOCHREALTIME
kill -TERM $RPID
wait $RPID; RC=$?
eq $RC 1 "exit code"
ge 5 $(( EPOCHREALTIME - T0 )) || ERRS+=("took $(( EPOCHREALTIME - T0 )) s to stop")
J '.status.runs[0].note | contains("stopped by a signal")'
eq "$(nlogs run jsonl)" 1 "run logs (the retry never started)"
lock_gone
sleep 0.5; pgrep -f "$H/bin/refresh.sh" >/dev/null && ERRS+=("refresh.sh processes left behind")
finish

# The message on stdin, built by claude-run.sh itself (docs/contract.md section 29).
run_runner() {   # PROMPT_FILE LOG_FILE [VAR=value ...]: claude-run.sh straight, in the wait mode unless a VAR says otherwise
  local p=$1 l=$2; shift 2
  mkdir -p $H/work $H/logs
  ( cd $H/work && env -i HOME=$USERHOME PATH=$SYS_PATH CLAUDE_BIN="$FAKEBIN/claude" MODEL=sonnet FALLBACK_MODEL=haiku \
      "ALLOWED_TOOLS=ToolSearch ${G}search_threads" WORK_DIR=$H/work RUN_TIMEOUT_MINUTES=1 CONNECTOR_WAIT_SECS=1 \
      FAKE_CLAUDE_TRACE=$TRACE FAKE_CLAUDE_STDIN=$H/decoded.txt FAKE_CLAUDE_STDIN_RAW=$H/raw.txt FAKE_CLAUDE_LOG=$FIX/refresh-valid.jsonl \
      "$@" /bin/zsh $H/bin/claude-run.sh $p $H/prompt/output.schema.json $l 5 2> $H/runner.err )
  RC=$?
}

begin "the stream-json message is one ASCII line that decodes to exactly the prompt, whatever it holds (quotes, backslashes, newlines, Arabic, emoji, \$(...))"
cat > $H/tricky.txt <<'TXT'
He said "hi" and \ back\slash \n literal A not an escape
$(touch PWNED) `touch PWNED` %s ${HOME} $HOME !history
عربي: مرحبا بالعالم، اجتماع الإدارة يوم الخميس
--dash -p --allowedTools Bash
emoji 😀 end
TXT
printf 'tab\there\r\nCRLF line\n\001 control and a line separator\xe2\x80\xa8 inside\n' >> $H/tricky.txt
printf 'no newline at the end' >> $H/tricky.txt
run_runner $H/tricky.txt $H/logs/t.jsonl; eq $RC 0 "exit code"
eq "$(wc -l < $H/raw.txt | tr -d ' ')" 1 "message lines"
LC_ALL=C grep -q '[^[:print:]]' <(tr -d '\n' < $H/raw.txt) && ERRS+=("the message is not plain ASCII")
cmp -s $H/decoded.txt $H/tricky.txt || ERRS+=("the decoded text differs from the prompt file")
contains $TRACE "stream-json lines=1 valid=yes"
[[ -e $H/work/PWNED ]] && ERRS+=("a command inside the prompt ran")
eq "$(cat $H/runner.err)" "" "stderr"
finish

begin "a 300 KB prompt goes through the pipe intact"
{ head -c 300000 /dev/zero | tr '\0' 'x' | fold -w 99; cat $H/config; print 'مرحبا "quoted" \ done'; } > $H/big.txt
run_runner $H/big.txt $H/logs/t.jsonl; eq $RC 0 "exit code"
cmp -s $H/decoded.txt $H/big.txt || ERRS+=("the decoded text differs from the prompt file")
eq "$(wc -l < $H/raw.txt | tr -d ' ')" 1 "message lines"
finish

begin "a prompt that is not valid UTF-8 cannot be encoded: it goes in at start, without the wait, with a warning"
printf '\xff\xfe not text\n' > $H/bad.txt
float T0=$EPOCHREALTIME
run_runner $H/bad.txt $H/logs/t.jsonl CONNECTOR_WAIT_SECS=5; eq $RC 0 "exit code"
ge 3 $(( EPOCHREALTIME - T0 )) || ERRS+=("still waited: $(( EPOCHREALTIME - T0 )) s")
contains $H/runner.err "could not build the stream-json message"
contains $TRACE "stdin-mode plain"
lacks $TRACE "--input-format"
cmp -s $H/decoded.txt $H/bad.txt || ERRS+=("the prompt did not arrive unchanged")
finish

begin "CONNECTOR_WAIT_SECS that is empty, 0, negative, fractional or not a number means no wait and the plain prompt on stdin"
print -r -- 'plain prompt' > $H/plain.txt
for v in "" 0 -3 1.5 abc; do
  rm -f $TRACE
  float T0=$EPOCHREALTIME
  run_runner $H/plain.txt $H/logs/t.jsonl "CONNECTOR_WAIT_SECS=$v"; eq $RC 0 "exit code [$v]"
  contains $TRACE "stdin-mode plain"
  lacks $TRACE "--input-format"
  ge 0.9 $(( EPOCHREALTIME - T0 )) || ERRS+=("[$v] took $(( EPOCHREALTIME - T0 )) s")
  eq "$(cat $H/decoded.txt)" "plain prompt" "stdin text [$v]"
done
finish

begin "wait mode changes no tool flag: allowlist, deny list, permission mode, setting sources and tools are as without it"
print -r -- 'plain prompt' > $H/plain.txt
run_runner $H/plain.txt $H/logs/t.jsonl CONNECTOR_WAIT_SECS=0; eq $RC 0 "exit code (wait 0)"
A0=$(grep '^args ' $TRACE); AL0=$(grep '^allowed ' $TRACE); rm -f $TRACE
run_runner $H/plain.txt $H/logs/t.jsonl; eq $RC 0 "exit code (wait 1)"
A1=$(grep '^args ' $TRACE); AL1=$(grep '^allowed ' $TRACE)
eq "${A1/ --input-format stream-json/}" "$A0" "flags apart from --input-format"
eq "$AL1" "$AL0" "allowlist"
for f in "--tools ToolSearch" "--permission-mode dontAsk" "--setting-sources user" "--no-session-persistence" "--disallowedTools"; do contains $TRACE " $f"; done
lacks $TRACE "--bare"
finish

print
print -r -- "test-refresh: $PASS passed, $FAIL failed, $SKIP skipped"
(( FAIL == 0 ))
