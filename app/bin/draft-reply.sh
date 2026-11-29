#!/bin/zsh
# draft-reply.sh: writes one reply draft on request (docs/contract.md section 28).
# Usage: draft-reply.sh HOME ITEM_ID
# Started in the background by the helper app after he confirmed a draft_request: store.js change has already
# set the item's reply_draft to "drafting". Steps: prep.js draft-prompt (exit 4: the item is gone or not
# drafting, so there is nothing to do), bin/claude-run.sh with NO tools (ALLOWED_TOOLS empty), prompt/draft.md
# and prompt/draft.schema.json, then store.js apply-draft. apply-draft always runs once the item is known
# (with a partial or missing log if anything failed), so a draft never stays "drafting" because of this script.
# It does not take the run lock. The prompt file (it holds mail text) is deleted at the end in every case.
# Exit: apply-draft's code (0 saved, 2 the draft was not usable and the item says so, 3 nothing to do), 1 failure.
# Tests only: BRIEFING_NOW overrides the clock for NOW; BRIEFING_DRAFT_TIMEOUT_SECONDS the watchdog (default 300,
# below the 10 minutes after which store.js calls a draft stuck).

emulate -L zsh
setopt pipe_fail
umask 077

APP_DIR=${0:A:h:h}
H=${1:-${BRIEFING_HOME:-$APP_DIR}}
ID=${2:-}
export BRIEFING_HOME=$H
STORE_JS=$APP_DIR/lib/store.js
PREP_JS=$APP_DIR/lib/prep.js
need_apply=0
timed_out=0
LOG=""
PROMPT=""

warn() { print -r -u2 -- "draft-reply.sh: $*" }

now_iso() {
  if [[ -n ${BRIEFING_NOW:-} ]]; then print -r -- $BRIEFING_NOW; return; fi
  local s=$(/bin/date +%Y-%m-%dT%H:%M:%S%z)
  print -r -- "${s[1,-3]}:${s[-2,-1]}"
}

cleanup() {
  if (( need_apply )); then
    need_apply=0
    local extra=()
    (( timed_out )) && extra=(timeout)
    /usr/bin/osascript -l JavaScript $STORE_JS apply-draft $H $ID ${LOG:-$H/logs/draft-not-started.jsonl} $(now_iso) $extra >/dev/null
  fi
  [[ -n $PROMPT ]] && rm -f -- $PROMPT
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

if (( $# != 2 )); then
  print -u2 "usage: draft-reply.sh HOME ITEM_ID"
  exit 1
fi
if [[ ! $ID =~ '^[iu]_[a-z0-9]{1,40}$' ]]; then
  warn "the item id must look like i_abc123"
  exit 1
fi
[[ -d $H ]] || { warn "$H is not a folder"; exit 1; }

# Settings are read, never sourced (as refresh.sh): only these keys, quotes stripped, $HOME expanded.
# config.default first, then his config on top.
CLAUDE_BIN="" MODEL="" FALLBACK_MODEL="" KEEP_RUN_LOGS=""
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
      (CLAUDE_BIN|MODEL|FALLBACK_MODEL|KEEP_RUN_LOGS) typeset -g $key=$val ;;
    esac
  done < $file
}
read_config $APP_DIR/config.default
read_config $H/config
[[ $KEEP_RUN_LOGS == <1-> ]] || KEEP_RUN_LOGS=5
[[ -n $MODEL ]] || MODEL=sonnet

mkdir -p -m 700 $H/data $H/logs $H/work || { warn "cannot create folders in $H"; exit 1; }

need_apply=1

# The prompt: the item, his answers, his instruction and his saved details, as marked data (prep.js).
PROMPT=$H/work/draft-$ID-$$.txt
/usr/bin/osascript -l JavaScript $PREP_JS draft-prompt $H $ID $(now_iso) > $PROMPT
rc=$?
if (( rc == 4 )); then
  # Nothing to write. apply-draft still runs (exit trap): it changes nothing for an item that is not drafting, and
  # deletes his request file.
  warn "$ID is gone or is not waiting for a draft"
  exit 3
fi
(( rc == 0 )) || { warn "could not build the prompt (prep.js exit $rc)"; exit 1; }

source $APP_DIR/bin/claude-path.zsh
find_claude() { claude_path "$CLAUDE_BIN" "$PATH" }
claude=$(find_claude) || { warn "Claude Code can't be found (set CLAUDE_BIN in config)"; exit 1; }
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:${claude:h}"

# logs/draft-TS.jsonl, or draft-TS-PID.jsonl when another draft started in the same second.
TS=$(/bin/date +%Y%m%d-%H%M%S)
LOG=$H/logs/draft-$TS.jsonl
( setopt noclobber; : > $LOG ) 2>/dev/null || LOG=$H/logs/draft-$TS-$$.jsonl

# No tools at all (ALLOWED_TOOLS empty), no connector wait (section 29), a watchdog that ends the run
# before store.js would call the draft stuck.
export CLAUDE_BIN=$claude MODEL FALLBACK_MODEL WORK_DIR=$H/work
export ALLOWED_TOOLS=""
export CONNECTOR_WAIT_SECS=0
export RUN_TIMEOUT_SECONDS=${BRIEFING_DRAFT_TIMEOUT_SECONDS:-300}
zsh $APP_DIR/bin/claude-run.sh $PROMPT $APP_DIR/prompt/draft.schema.json $LOG 8
run_rc=$?
if (( run_rc == 124 )); then timed_out=1; warn "the draft took too long and was stopped"; fi
(( run_rc != 0 && run_rc != 124 )) && warn "claude exited with $run_rc"

need_apply=0
extra=()
(( timed_out )) && extra=(timeout)
/usr/bin/osascript -l JavaScript $STORE_JS apply-draft $H $ID $LOG $(now_iso) $extra
rc=$?

# Raw run logs contain email text: keep only the newest KEEP_RUN_LOGS (section 11).
old=($H/logs/draft-*.jsonl(N.om))
for f in ${old[$((KEEP_RUN_LOGS + 1)),-1]}; do rm -f -- $f ${f%.jsonl}.err; done

exit $rc
