#!/bin/zsh
# The Outlook reader (docs/contract.md sections 22, 25 and 26): reads his Outlook inbox into HOME/work/outlook.json
# (mode 600). Chrome full-message mode uses the browser directly after opt-in on the page. Otherwise:
#   1. app (lib/olk.js): only when Microsoft Outlook is already running and gives its inbox to scripts. Full text
#      of the mail received after SINCE. The reader never starts Outlook.
#   2. web (lib/owa.js): the inbox list of the Outlook tab he already has open in Safari or Google Chrome.
#      Read only when the app route is not ok; when the app route is ok the browsers are never asked.
# The file's route field says which one wrote it.
# Usage: outlook-read.sh HOME NOW
#   HOME  the briefing home ("" means BRIEFING_HOME, then the folder that contains bin/)
#   NOW   the run's time, ISO 8601 with offset; it becomes read_at, so prep.js and store.js know the file is this run's
# refresh.sh starts it when Outlook mail is on and the web override is set or no Microsoft 365 mail tool is connected.
# This wrapper removes an old file first, puts a time limit on each route (30 seconds for the app, 70 for the
# browser), and writes an "error" file when the browser route could not write one (selected and refreshed are
# null there: not known). It never prints mail text;
# it prints nothing. BRIEFING_OLK_TIMEOUT_SECS and BRIEFING_OWA_TIMEOUT_SECS (tests) override the limits.
# Exit 0 when the file is written, 2 bad arguments.

emulate -L zsh
setopt no_unset
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077

if (( $# != 2 )); then
  print -u2 "usage: outlook-read.sh HOME NOW"
  exit 2
fi
APP_DIR=${0:A:h:h}
BH=${1:-${BRIEFING_HOME:-$APP_DIR}}
BH=${BH:a}
NOW=$2
if [[ ! $NOW =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([+-][0-9]{2}:[0-9]{2}|Z)$' ]]; then
  print -u2 "outlook-read.sh: NOW must look like 2026-11-09T09:00:00+03:00"
  exit 2
fi

WORK=$BH/work
OUT=$WORK/outlook.json
mkdir -p -- $WORK && chmod 700 $WORK || exit 1
# A file left by a crashed run must never count for this one.
rm -f -- $OUT $OUT.tmp-*(N) $OUT.fallback

# App route: 30 seconds for the whole route (section 25). Browser route (section 26): selecting a background tab
# (a few seconds), one reload and up to 25 seconds for the inbox list to come back, 20 seconds of reading inside
# owa.js, plus room for osascript to start and the browser to answer.
APP_LIMIT=30
WEB_LIMIT=70
MODE=preview
if osascript -l JavaScript "$APP_DIR/lib/prep.js" outlook-web-full "$BH" < /dev/null > /dev/null 2>&1; then
  MODE=full
  WEB_LIMIT=100
fi
[[ ${BRIEFING_OLK_TIMEOUT_SECS:-} == <-> ]] && (( BRIEFING_OLK_TIMEOUT_SECS > 0 )) && APP_LIMIT=$(( 10#$BRIEFING_OLK_TIMEOUT_SECS ))
[[ ${BRIEFING_OWA_TIMEOUT_SECS:-} == <-> ]] && (( BRIEFING_OWA_TIMEOUT_SECS > 0 )) && WEB_LIMIT=$(( 10#$BRIEFING_OWA_TIMEOUT_SECS ))

pid=""; wd=""; RC=0
trap 'kill -TERM $pid $wd 2>/dev/null; rm -f -- $OUT.tmp-*(N); exit 1' TERM INT HUP

# limited SECS FILE ARGS...: runs osascript on FILE with a time limit and sets RC to its exit code (143 when
# the limit stopped it). Output and errors are dropped: nothing from his mail may reach a log.
limited() {
  local secs=$1; shift
  osascript -l JavaScript "$@" < /dev/null > /dev/null 2>&1 &
  pid=$!
  ( sleep $secs; kill -TERM $pid 2>/dev/null ) > /dev/null 2>&1 &
  wd=$!
  wait $pid
  RC=$?
  pkill -P $wd 2>/dev/null
  kill $wd 2>/dev/null
  wait $wd 2>/dev/null
  pid=""; wd=""
  rm -f -- $OUT.tmp-*(N)
}

# ---------- 1. the Outlook app (section 25) ----------
APP_STATE=""
if [[ $MODE == preview ]]; then
  limited $APP_LIMIT $APP_DIR/lib/olk.js read $BH $NOW
  if (( RC == 0 )) && [[ -s $OUT ]]; then
    chmod 600 $OUT 2>/dev/null
    exit 0
  fi
  # Not ok: olk.js wrote no file (and one left by a route stopped at its limit does not count).
  rm -f -- $OUT
  case $RC in
    (10) APP_STATE=app_closed ;;
    (11) APP_STATE=no_account ;;
    (12) APP_STATE=app_scripting_off ;;
    (*) APP_STATE=error ;;
  esac
fi

# ---------- 2. the browser (section 22) ----------
limited $WEB_LIMIT $APP_DIR/lib/owa.js read $BH $NOW "$APP_STATE" $MODE
if [[ ! -s $OUT ]]; then
  body_fields=""
  [[ $MODE == full ]] && body_fields=', "body_mode": "full", "body_complete": false, "messages": []'
  print -r -- '{"state": "error", "route": "web", "app_state": "'$APP_STATE'", "browser": null, "host": null, "read_at": "'$NOW'", "selected": null, "refreshed": null, "mails": []'$body_fields'}' > $OUT.fallback &&
    mv -f -- $OUT.fallback $OUT
fi
chmod 600 $OUT 2>/dev/null
exit 0
