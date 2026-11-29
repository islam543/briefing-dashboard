#!/bin/zsh
# revise-skill.sh: revises one skill proposal with his feedback (docs/contract.md section 12).
# Usage: revise-skill.sh ID FEEDBACK_FILE
# Started in the background by the helper app after he confirms. It does not take the run lock.
# Steps: skills.js set-state ID revising (only from pending; else exit with its code and change nothing),
# revise-prompt, bin/claude-run.sh with prompt/revise.schema.json and 20 turns, skills.js apply-revise.
# Once the proposal is revising, apply-revise always runs (with a partial or missing log if anything
# failed), so it never stays revising. The feedback file is deleted at the end in every case.
# Exit: apply-revise's code (0 done, 2 the run didn't finish), 1 failure, 3 the proposal was not pending.
# Tests only: BRIEFING_NOW overrides the clock for NOW.

emulate -L zsh
setopt pipe_fail
umask 077

ID=${1:-}
FB=${2:-}
need_apply=0
LOG=""
PROMPT=""

APP_DIR=${0:A:h:h}
export BRIEFING_HOME=${BRIEFING_HOME:-$APP_DIR}
H=$BRIEFING_HOME
SKILLS_JS=$APP_DIR/lib/skills.js
FIXED_TOOLS="ToolSearch mcp__claude_ai_Gmail__search_threads mcp__claude_ai_Gmail__get_thread mcp__claude_ai_Gmail__get_message mcp__claude_ai_Gmail__list_labels mcp__claude_ai_Google_Calendar__list_events mcp__claude_ai_Google_Calendar__get_event mcp__claude_ai_Google_Calendar__list_calendars mcp__claude_ai_Google_Calendar__search_events"
SK=(/usr/bin/osascript -l JavaScript $SKILLS_JS)

warn() { print -r -u2 -- "revise-skill.sh: $*" }

now_iso() {
  if [[ -n ${BRIEFING_NOW:-} ]]; then print -r -- $BRIEFING_NOW; return; fi
  local s=$(/bin/date +%Y-%m-%dT%H:%M:%S%z)
  print -r -- "${s[1,-3]}:${s[-2,-1]}"
}

cleanup() {
  if (( need_apply )); then
    need_apply=0
    $SK apply-revise $H $ID ${LOG:-$H/logs/revise-not-started.jsonl} $(now_iso) >/dev/null
  fi
  [[ -n $PROMPT ]] && rm -f -- $PROMPT
  [[ -n $FB && ! -d $FB ]] && rm -f -- $FB
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

if (( $# != 2 )) || [[ -z $FB ]]; then
  print -u2 "usage: revise-skill.sh ID FEEDBACK_FILE"
  exit 1
fi
if [[ ! $ID =~ '^s_[a-z0-9]+$' ]]; then
  warn "the proposal id must look like s_abc123"
  exit 1
fi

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

mkdir -p -m 700 $H/data $H/logs $H/work || { warn "cannot create folders in $H"; exit 1; }

$SK set-state $H $ID revising $FB $(now_iso)
rc=$?
(( rc == 0 )) || exit $rc
need_apply=1

# Contract section 2: shared lookup (config CLAUDE_BIN, PATH, the usual places, newest installed copy).
source $APP_DIR/bin/claude-path.zsh
find_claude() { claude_path "$CLAUDE_BIN" "$PATH" }
claude=$(find_claude) || { warn "Claude Code can't be found (set CLAUDE_BIN in config)"; exit 1; }
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:${claude:h}"

PROMPT=$H/work/revise-$ID-$$.txt
$SK revise-prompt $H $ID $(now_iso) > $PROMPT || { warn "could not build the prompt"; exit 1; }

# The same read-only allowlist as the scheduled runs (section 5), in case the change needs his mail.
tools=""
if [[ -r $APP_DIR/lib/prep.js ]]; then
  tools=$(/usr/bin/osascript -l JavaScript $APP_DIR/lib/prep.js allowlist $H) || { warn "prep.js allowlist failed, using the fixed read tools"; tools=""; }
fi
[[ -n ${tools//[[:space:]]/} ]] || tools=$FIXED_TOOLS

# logs/revise-TS.jsonl, or revise-TS-PID.jsonl when another revision started in the same second.
TS=$(/bin/date +%Y%m%d-%H%M%S)
LOG=$H/logs/revise-$TS.jsonl
( setopt noclobber; : > $LOG ) 2>/dev/null || LOG=$H/logs/revise-$TS-$$.jsonl

export CLAUDE_BIN=$claude MODEL FALLBACK_MODEL ALLOWED_TOOLS=$tools WORK_DIR=$H/work RUN_TIMEOUT_MINUTES
zsh $APP_DIR/bin/claude-run.sh $PROMPT $APP_DIR/prompt/revise.schema.json $LOG 20
run_rc=$?
(( run_rc == 124 )) && warn "the revision took too long and was stopped"
(( run_rc != 0 && run_rc != 124 )) && warn "claude exited with $run_rc"

need_apply=0
$SK apply-revise $H $ID $LOG $(now_iso)
rc=$?

# Raw run logs contain email text: keep only the newest KEEP_RUN_LOGS (section 11).
old=($H/logs/revise-*.jsonl(N.om))
for f in ${old[$((KEEP_RUN_LOGS + 1)),-1]}; do rm -f -- $f ${f%.jsonl}.err; done

exit $rc
