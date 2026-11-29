#!/bin/zsh
# learn.sh: the daily repeated-work scan (docs/contract.md sections 12 and 13).
# Usage: learn.sh [--verbose]
# refresh.sh starts it after a successful refresh, still under its run lock, with BRIEFING_RUN_LOCK_HELD=1.
# It can also be run by hand; then it takes the run lock itself (and exits 0 quietly if a run holds it).
# Steps: load config, find claude, run lock, tool allowlist, skills.js learn-prompt (exit 4 = no slots:
# record it and stop), bin/claude-run.sh with prompt/learn.schema.json and 50 turns, skills.js apply-learn.
# Exit 0 success or nothing to do, 1 failure. Quiet unless --verbose (launchd log).
# Tests only: BRIEFING_NOW overrides the clock for NOW.

emulate -L zsh
setopt pipe_fail
umask 077

verbose=0
for a in "$@"; do
  case $a in
    --verbose) verbose=1 ;;
    *) print -u2 "usage: learn.sh [--verbose]"; exit 1 ;;
  esac
done
say() { if (( verbose )); then print -r -- "$*"; fi }
warn() { print -r -u2 -- "learn.sh: $*" }

APP_DIR=${0:A:h:h}
export BRIEFING_HOME=${BRIEFING_HOME:-$APP_DIR}
H=$BRIEFING_HOME
SKILLS_JS=$APP_DIR/lib/skills.js
FIXED_TOOLS="ToolSearch mcp__claude_ai_Gmail__search_threads mcp__claude_ai_Gmail__get_thread mcp__claude_ai_Gmail__get_message mcp__claude_ai_Gmail__list_labels mcp__claude_ai_Google_Calendar__list_events mcp__claude_ai_Google_Calendar__get_event mcp__claude_ai_Google_Calendar__list_calendars mcp__claude_ai_Google_Calendar__search_events"

# Settings are read, never sourced (as refresh.sh): only these keys, quotes stripped, $HOME expanded.
# config.default first, then his config on top.
CLAUDE_BIN="" MODEL="" FALLBACK_MODEL="" RUN_TIMEOUT_MINUTES="" KEEP_RUN_LOGS=""
read_config() {
  setopt local_options extended_glob
  local file=$1 line key val
  [[ -f $file && -r $file ]] || return 0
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
      (CLAUDE_BIN|MODEL|FALLBACK_MODEL|RUN_TIMEOUT_MINUTES|KEEP_RUN_LOGS) typeset -g $key=$val ;;
    esac
  done < $file
}
read_config $APP_DIR/config.default
read_config $H/config
[[ $RUN_TIMEOUT_MINUTES == <1-> ]] || RUN_TIMEOUT_MINUTES=15
[[ $KEEP_RUN_LOGS == <1-> ]] || KEEP_RUN_LOGS=5
[[ -n $MODEL ]] || MODEL=sonnet

now_iso() {
  if [[ -n ${BRIEFING_NOW:-} ]]; then print -r -- $BRIEFING_NOW; return; fi
  local s=$(/bin/date +%Y-%m-%dT%H:%M:%S%z)
  print -r -- "${s[1,-3]}:${s[-2,-1]}"
}

# Contract section 2: shared lookup (config CLAUDE_BIN, PATH, the usual places, newest installed copy).
source $APP_DIR/bin/claude-path.zsh
find_claude() { claude_path "$CLAUDE_BIN" "$PATH" }
claude=$(find_claude) || { warn "Claude Code can't be found (set CLAUDE_BIN in config)"; exit 1; }
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:${claude:h}"
SK=(/usr/bin/osascript -l JavaScript $SKILLS_JS)

mkdir -p -m 700 $H/data $H/logs $H/work || { warn "cannot create folders in $H"; exit 1; }

# Run lock (section 13): held for the whole run so scheduled runs never overlap.
LOCK=$H/data/.lock
own_lock=0
PROMPT=$H/work/learn-prompt.txt
cleanup() {
  rm -f -- $PROMPT
  if (( own_lock )); then rm -rf -- $LOCK; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

if [[ ${BRIEFING_RUN_LOCK_HELD:-} != 1 ]]; then
  if mkdir $LOCK 2>/dev/null; then
    own_lock=1
  else
    mtime=$(stat -f %m $LOCK 2>/dev/null) || mtime=$(/bin/date +%s)
    if (( $(/bin/date +%s) - mtime > (RUN_TIMEOUT_MINUTES + 5) * 60 )); then
      rm -rf -- $LOCK
      mkdir $LOCK 2>/dev/null && own_lock=1
    fi
    if (( ! own_lock )); then
      say "Another update is running. Try again in a few minutes."
      exit 0
    fi
  fi
fi

NOW=$(now_iso)

# Read-only tool allowlist from prep.js (section 5); the fixed Gmail and Calendar read tools without it.
tools=""
if [[ -r $APP_DIR/lib/prep.js ]]; then
  tools=$(/usr/bin/osascript -l JavaScript $APP_DIR/lib/prep.js allowlist $H) || { warn "prep.js allowlist failed, using the fixed read tools"; tools=""; }
fi
[[ -n ${tools//[[:space:]]/} ]] || tools=$FIXED_TOOLS

$SK learn-prompt $H $NOW > $PROMPT
rc=$?
if (( rc == 4 )); then
  $SK learn-skipped $H $NOW || { warn "could not record the skipped scan"; exit 1; }
  say "Skipped: there is no room for new skill suggestions today."
  exit 0
elif (( rc != 0 )); then
  warn "could not build the prompt (skills.js exit $rc)"
  exit 1
fi

TS=$(/bin/date +%Y%m%d-%H%M%S)
LOG=$H/logs/learn-$TS.jsonl
# Connector wait (section 29): the prompt reaches claude 12 s after it starts, so the connectors have loaded.
# Tests only: BRIEFING_CONNECTOR_WAIT_SECS overrides it. No retry here: a scan that read nothing is recorded as it is.
wait_secs=${BRIEFING_CONNECTOR_WAIT_SECS:-}
[[ $wait_secs == <-> ]] || wait_secs=12
export CLAUDE_BIN=$claude MODEL FALLBACK_MODEL ALLOWED_TOOLS=$tools WORK_DIR=$H/work RUN_TIMEOUT_MINUTES CONNECTOR_WAIT_SECS=$(( 10#$wait_secs ))
say "Looking for work you repeat in your sent mail and meetings. This takes 2 to 5 minutes..."
zsh $APP_DIR/bin/claude-run.sh $PROMPT $APP_DIR/prompt/learn.schema.json $LOG 50
run_rc=$?
(( run_rc == 124 )) && warn "the scan took too long and was stopped"
(( run_rc != 0 && run_rc != 124 )) && warn "claude exited with $run_rc"
rm -f -- $PROMPT

# apply-learn also records an invalid or partial run, so the page knows the scan happened.
summary=$($SK apply-learn $H $LOG $NOW)
rc=$?

# Raw run logs contain email text: keep only the newest KEEP_RUN_LOGS (section 11).
old=($H/logs/learn-*.jsonl(N.om))
for f in ${old[$((KEEP_RUN_LOGS + 1)),-1]}; do rm -f -- $f ${f%.jsonl}.err; done

if (( rc == 0 )); then
  say "Done: ${summary}."
  exit 0
fi
warn "the scan didn't finish properly (skills.js exit $rc)"
say "The scan didn't finish properly. It will try again tomorrow."
exit 1
