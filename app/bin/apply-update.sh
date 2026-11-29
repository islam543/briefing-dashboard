#!/bin/zsh
# Checks and installs a Briefing Dashboard update file (docs/contract.md section 24).
# Usage: apply-update.sh check FILE     prints one line, "ok <version>" or "refused <reason>"
#        apply-update.sh install FILE   checks again, then installs it (the Dock app starts this detached)
# A .bdupdate file is a zip that holds exactly payload.zip, payload.sig and version. payload.sig is an RSA
# SHA-256 signature over payload.zip. It is checked against BRIEFING_HOME/update-key.pub (installed with the
# app) before anything in payload.zip is read, unpacked or run. Only zsh, /usr/bin/openssl, /usr/bin/unzip
# and /usr/bin/ditto touch the file. Every check works on a private copy, so the bytes checked are the bytes used.
# install: one update at a time (lock updates/.lock). It keeps a copy of the installed program files and
# the Dock app, runs the payload's install.sh --home BRIEFING_HOME --no-probe --no-first-run --no-open
# (the next scheduled update picks up the new version; this script reopens the app), puts the old files back
# when that fails, writes one line to logs/update.log and the result to updates/last-result, then reopens
# the Dock app. Data, settings, the page token and the schedule are kept: install.sh never replaces config,
# data/, logs/ or work/, and this script never writes there except logs/update.log.
# Exit: 0 ok or installed, 1 refused or failed, 2 wrong usage.
# Environment: BRIEFING_HOME (default: the folder that holds bin/), BRIEFING_APPS_DIR (default
# ~/Applications), as for install.sh, which gets the rest of the environment unchanged.
# Tests only: BRIEFING_TEST_OPEN replaces /usr/bin/open, BRIEFING_TEST_LSREGISTER replaces lsregister,
# BRIEFING_TEST_KEEP_WORK=1 keeps the private temp folder and prints its path on stderr.

emulate -L zsh
setopt pipe_fail extended_glob
zmodload -F zsh/stat b:zstat || exit 2
zmodload zsh/datetime || exit 2
umask 077

ORIG_PATH=${PATH:-}
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

CMD=${1:-}
FILE=${2:-}
if [[ $CMD != (check|install) || -z $FILE || $# -ne 2 ]]; then
  print -u2 "usage: apply-update.sh check|install FILE"
  exit 2
fi
FILE=${FILE:a}

# Reasons he reads (the Dock app shows them as they are).
NOT_OURS="This file is not a Briefing Dashboard update from Islam."
OLDER="This update is older than the version you have."
DAMAGED="This update file is damaged."
BUSY="An update is already being installed. Wait a minute, then try again."

integer MAX_FILE_BYTES=$(( 50 * 1024 * 1024 ))       # the .bdupdate file (the app refuses more too)
integer MAX_PAYLOAD_BYTES=$(( 200 * 1024 * 1024 ))   # everything in payload.zip, unpacked
integer LOCK_MAX_AGE=1800                            # a lock older than 30 minutes is a leftover
VERSION_RE='^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$'
SAFE_NAME='[A-Za-z0-9 ._()+,@=/-]##'                 # allowed characters in payload entry names
KEEP=(config data logs work updates)                 # never copied, replaced or put back here

APP_DIR=${0:A:h:h}
BH=${BRIEFING_HOME:-$APP_DIR}
BH=${BH:a}
export BRIEFING_HOME=$BH
UPD=$BH/updates
LOCK=$UPD/.lock
PUB=$BH/update-key.pub
APP_NAME="Briefing Dashboard"
APP_EXE=BriefingDashboard
APPS_DIR=${BRIEFING_APPS_DIR:-$HOME/Applications}
APPS_DIR=${APPS_DIR:a}
APP_DEST="$APPS_DIR/$APP_NAME.app"
DEFAULT_HOME="$HOME/Library/Application Support/BriefingDashboard"
OPEN=${BRIEFING_TEST_OPEN:-/usr/bin/open}
LSREGISTER=${BRIEFING_TEST_LSREGISTER:-}

WORK=""
integer LOCKED=0
cleanup() {
  if [[ -n $WORK ]]; then
    if [[ ${BRIEFING_TEST_KEEP_WORK:-} == 1 ]]; then print -u2 -r -- "apply-update: work folder $WORK"
    else /bin/rm -rf -- $WORK; fi
    WORK=""
  fi
  (( LOCKED )) && /bin/rm -rf -- $LOCK
  LOCKED=0
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

now_iso() {
  local s=$(/bin/date +%Y-%m-%dT%H:%M:%S%z)
  print -r -- "${s[1,-3]}:${s[-2,-1]}"
}

new_work() {
  WORK=$(/usr/bin/mktemp -d "${${TMPDIR:-/tmp}%/}/briefing-update.XXXXXX") || { WORK=""; return 1 }
}

# ---------- lock: one update at a time ----------

# 0 when another update holds the lock: a live process, or a lock made in the last minute with no pid yet.
lock_held() {
  [[ -d $LOCK ]] || return 1
  local -a mt
  local pid=""
  zstat -A mt +mtime -- $LOCK 2>/dev/null || return 1
  (( EPOCHSECONDS - mt[1] <= LOCK_MAX_AGE )) || return 1
  [[ -f $LOCK/pid ]] && pid=$(/bin/cat -- $LOCK/pid 2>/dev/null)
  [[ $pid == <1-> ]] || { (( EPOCHSECONDS - mt[1] <= 60 )); return }
  kill -0 $pid 2>/dev/null
}

take_lock() {
  /bin/mkdir -p -- $UPD && /bin/chmod 700 $UPD || return 1
  if ! /bin/mkdir -- $LOCK 2>/dev/null; then
    lock_held && return 1
    /bin/rm -rf -- $LOCK
    /bin/mkdir -- $LOCK 2>/dev/null || return 1
  fi
  LOCKED=1
  print -r -- $$ > $LOCK/pid
}

# ---------- reading a zip without unpacking it ----------

# Fills NAMES (one per entry), TYPES (first letter of each entry's mode: - file, d folder, l link...)
# and TOTAL (bytes once unpacked). Fails when the listing can't be read or doesn't add up.
typeset -a NAMES TYPES
integer TOTAL=0
zip_entries() {
  local z=$1 names long line
  local -a lines
  integer n
  NAMES=() TYPES=() TOTAL=0
  names=$(/usr/bin/unzip -Z1 $z 2>/dev/null) || return 1
  long=$(/usr/bin/unzip -Z -s $z 2>/dev/null) || return 1
  NAMES=("${(@f)names}")
  lines=("${(@f)long}")
  # "Archive: ...", "Zip file size: N bytes, number of entries: K", K entry lines, "K files, T bytes uncompressed, ..."
  [[ ${lines[2]:-} =~ 'number of entries: ([0-9]+)$' ]] || return 1
  n=$match[1]
  (( n >= 1 && ${#NAMES} == n && ${#lines} == n + 3 )) || return 1
  for line in "${(@)lines[3,n+2]}"; do TYPES+=(${line[1]}); done
  [[ ${lines[-1]} =~ '^([0-9]+) files?, ([0-9]+) bytes? uncompressed' ]] || return 1
  (( match[1] == n )) || return 1
  TOTAL=$match[2]
}

# A payload entry name: relative, plain characters, no "." or ".." part.
safe_name() {
  local n=${1%/} part
  [[ -n $n && $n != /* && $n != *//* && $n == ${~SAFE_NAME} ]] || return 1
  for part in ${(s:/:)n}; do [[ $part == (.|..) ]] && return 1; done
  return 0
}

# A one-line version file: "1.2.3" with or without a newline.
read_version() {
  local raw
  raw=$(/bin/cat -- $1 2>/dev/null; print -n x) || return 1
  raw=${raw%x}
  raw=${raw%$'\n'}
  [[ $raw =~ $VERSION_RE ]] || return 1
  print -r -- $raw
}

# 0 when version $1 is lower than $2.
version_lower() {
  local -a a b
  integer i
  a=(${(s:.:)1}) b=(${(s:.:)2})
  for i in 1 2 3; do
    (( 10#${a[i]} < 10#${b[i]} )) && return 0
    (( 10#${a[i]} > 10#${b[i]} )) && return 1
  done
  return 1
}

# ---------- the check ----------

# FILE -> 0 with VERSION set, or 1 with REASON set. Works on a copy inside WORK; unpacks nothing.
VERSION="" REASON=""
refuse() { REASON=$1; return 1 }
verify() {
  local f=$1 v inner out installed
  local -a st
  integer i
  [[ $f == *.bdupdate && -f $f ]] || { refuse $NOT_OURS; return }
  zstat -A st +size -- $f 2>/dev/null || { refuse $DAMAGED; return }
  (( st[1] <= MAX_FILE_BYTES )) || { refuse $NOT_OURS; return }
  [[ -f $PUB && -r $PUB ]] || { refuse $NOT_OURS; return }

  # The private copy: from here on only this copy is read.
  /bin/cp -- $f $WORK/update.zip 2>/dev/null || { refuse $DAMAGED; return }
  zstat -A st +size -- $WORK/update.zip 2>/dev/null && (( st[1] <= MAX_FILE_BYTES )) || { refuse $NOT_OURS; return }
  /usr/bin/unzip -tqq $WORK/update.zip >/dev/null 2>&1 || { refuse $DAMAGED; return }
  zip_entries $WORK/update.zip || { refuse $DAMAGED; return }
  # Exactly these three plain files, nothing else.
  [[ ${#NAMES} == 3 && ${(j: :)${(o)NAMES}} == "payload.sig payload.zip version" && ${(j::)TYPES} == --- ]] \
    || { refuse $NOT_OURS; return }
  (( TOTAL <= MAX_FILE_BYTES + 65536 )) || { refuse $NOT_OURS; return }
  for out in payload.zip payload.sig version; do
    /usr/bin/unzip -p $WORK/update.zip $out > $WORK/$out 2>/dev/null || { refuse $DAMAGED; return }
  done
  zstat -A st +size -- $WORK/payload.sig 2>/dev/null && (( st[1] > 0 && st[1] <= 2048 )) || { refuse $NOT_OURS; return }
  zstat -A st +size -- $WORK/version 2>/dev/null && (( st[1] <= 64 )) || { refuse $NOT_OURS; return }
  v=$(read_version $WORK/version) || { refuse $NOT_OURS; return }

  # The signature, before anything inside payload.zip is looked at.
  out=$(/usr/bin/openssl dgst -sha256 -verify $PUB -signature $WORK/payload.sig $WORK/payload.zip 2>/dev/null)
  [[ $? -eq 0 && $out == "Verified OK" ]] || { refuse $NOT_OURS; return }

  # Signed by Islam. Still checked: every entry, the size, and that it says the same version.
  /usr/bin/unzip -tqq $WORK/payload.zip >/dev/null 2>&1 || { refuse $DAMAGED; return }
  zip_entries $WORK/payload.zip || { refuse $DAMAGED; return }
  (( TOTAL <= MAX_PAYLOAD_BYTES )) || { refuse $NOT_OURS; return }
  for (( i = 1; i <= ${#NAMES}; i++ )); do
    [[ ${TYPES[i]} == (-|d) ]] || { refuse $NOT_OURS; return }   # no links or devices
    safe_name ${NAMES[i]} || { refuse $NOT_OURS; return }
  done
  (( ${NAMES[(Ie)install.sh]} && ${NAMES[(Ie)app/VERSION]} )) || { refuse $NOT_OURS; return }
  /usr/bin/unzip -p $WORK/payload.zip app/VERSION > $WORK/inner-version 2>/dev/null || { refuse $DAMAGED; return }
  zstat -A st +size -- $WORK/inner-version 2>/dev/null && (( st[1] <= 64 )) || { refuse $NOT_OURS; return }
  inner=$(read_version $WORK/inner-version) || { refuse $NOT_OURS; return }
  [[ $inner == $v ]] || { refuse $NOT_OURS; return }

  # Not older than what is installed (the same version is allowed).
  installed=$(read_version $BH/VERSION 2>/dev/null)
  if [[ -n $installed ]] && version_lower $v $installed; then refuse $OLDER; return; fi
  VERSION=$v
  return 0
}

cmd_check() {
  if lock_held; then print -r -- "refused $BUSY"; return 1; fi
  new_work || { print -r -- "refused $DAMAGED"; return 1 }
  if verify $FILE; then print -r -- "ok $VERSION"; return 0; fi
  print -r -- "refused $REASON"
  return 1
}

# ---------- install ----------

log_line() {   # VERSION RESULT
  /bin/mkdir -p -- $BH/logs 2>/dev/null && /bin/chmod 700 $BH/logs
  print -r -- "$(now_iso) version ${1:-unknown} $2" >> $BH/logs/update.log
  /bin/chmod 600 $BH/logs/update.log 2>/dev/null
}

find_lsregister() {
  [[ -n $LSREGISTER ]] && { print -r -- $LSREGISTER; return 0; }
  local c
  for c in /System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister \
           /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister; do
    [[ -x $c ]] && { print -r -- $c; return 0; }
  done
  return 1
}

# Same as install.sh: stops this user's processes whose program is exactly this copy's. Arg: the .app path.
stop_app() {
  local exe="$1/Contents/MacOS/$APP_EXE" line p
  local -a pids alive
  for line in ${(f)"$(/bin/ps -U $UID -o pid= -o comm= 2>/dev/null)"}; do
    line=${line##[[:space:]]#}
    [[ ${line#*[[:space:]]} == "$exe" ]] && pids+=(${line%%[[:space:]]*})
  done
  (( ${#pids} )) || return 0
  kill -TERM $pids 2>/dev/null
  integer i
  for i in {1..25}; do
    alive=()
    for p in $pids; do kill -0 $p 2>/dev/null && alive+=($p); done
    (( ${#alive} )) || return 0
    sleep 0.2
  done
  kill -KILL $alive 2>/dev/null
  return 0
}

# A copy of what install.sh may replace: the program files in BRIEFING_HOME (not KEEP) and the Dock app.
backup() {
  local e name
  /bin/mkdir -p -- $WORK/backup/home || return 1
  for e in $BH/*(DN); do
    name=${e:t}
    (( ${KEEP[(Ie)$name]} )) && continue
    [[ $name == *.(new|restore) ]] && continue
    /usr/bin/ditto --noqtn $e "$WORK/backup/home/$name" || return 1
  done
  if [[ -d $APP_DEST ]]; then
    /usr/bin/ditto --noqtn $APP_DEST "$WORK/backup/$APP_NAME.app" || return 1
  fi
  return 0
}

# Puts the copy back after a failed install. Each part is copied next to the current one, then swapped in.
restore() {
  local b name lsreg old="$WORK/backup/$APP_NAME.app"
  for b in $WORK/backup/home/*(DN); do
    name=${b:t}
    /bin/rm -rf -- "$BH/$name.restore"
    /usr/bin/ditto --noqtn $b "$BH/$name.restore" || continue
    /bin/rm -rf -- "$BH/$name"
    /bin/mv -- "$BH/$name.restore" "$BH/$name"
  done
  # The page reads dashboard/data.js, a copy of data/data.js: put the current one back (as install.sh does).
  if [[ -f $BH/data/data.js && -d $BH/dashboard ]]; then /bin/cp -p -- $BH/data/data.js $BH/dashboard/data.js; fi
  lsreg=$(find_lsregister)
  if [[ -n $lsreg && -d "$BH/helper/Briefing Helper.app" ]]; then $lsreg -f "$BH/helper/Briefing Helper.app" >/dev/null 2>&1; fi
  # The Dock app, only when install.sh replaced it.
  if [[ -d $old ]] && ! { /usr/bin/cmp -s "$old/Contents/MacOS/$APP_EXE" "$APP_DEST/Contents/MacOS/$APP_EXE" \
                          && /usr/bin/cmp -s "$old/Contents/Info.plist" "$APP_DEST/Contents/Info.plist"; }; then
    stop_app $APP_DEST
    /bin/rm -rf -- $APP_DEST
    /usr/bin/ditto --noqtn $old $APP_DEST
    [[ -n $lsreg ]] && $lsreg -f $APP_DEST >/dev/null 2>&1
  fi
  return 0
}

# Opens the Dock app again (with BRIEFING_HOME when this install is not in the normal place, as install.sh).
reopen() {
  [[ -d $APP_DEST ]] || return 0
  if [[ $BH == ${DEFAULT_HOME:a} ]]; then
    $OPEN $APP_DEST >/dev/null 2>&1
  else
    $OPEN --env "BRIEFING_HOME=$BH" $APP_DEST >/dev/null 2>&1
  fi
  return 0
}

# Records the result for the app (updates/last-result, read at its next open) and the log, prints the
# result line, then reopens the app.
finish_install() {   # RESULT VERSION LOG_TEXT [PRINTED_LINE]
  print -r -- "$1 ${2:-unknown}" > $UPD/last-result
  /bin/chmod 600 $UPD/last-result 2>/dev/null
  log_line "$2" "$3"
  print -r -- "${4:-$1 ${2:-unknown}}"
  reopen
}

cmd_install() {
  local inst
  local -a links
  integer code
  # Only into an install folder, and never into the source folder (dev mode): the payload would
  # overwrite the repo's app/.
  if [[ ! -f $BH/config.default ]]; then print -u2 -r -- "apply-update: $BH is not an install folder"; return 2; fi
  if [[ -e ${BH:h}/tools/build-app.sh ]]; then print -u2 -r -- "apply-update: $BH is the source folder"; return 2; fi
  if ! take_lock; then
    log_line "" "refused (another update was being installed)"
    print -r -- "refused $BUSY"
    return 1
  fi
  if ! new_work; then finish_install failed "" "failed (no temp folder)"; return 1; fi
  verify $FILE
  code=$?
  # The app's copy is no longer needed: the private copy is the one installed.
  [[ $FILE == $UPD/incoming.bdupdate ]] && /bin/rm -f -- $FILE
  if (( code != 0 )); then finish_install failed "" "refused ($REASON)" "refused $REASON"; return 1; fi

  # Signature checked on this copy: now unpack it, privately, outside BRIEFING_HOME.
  /bin/mkdir -- $WORK/payload || { finish_install failed $VERSION "failed (no temp folder)"; return 1 }
  if ! /usr/bin/ditto -x -k --noqtn $WORK/payload.zip $WORK/payload 2>/dev/null; then
    finish_install failed $VERSION "failed (could not unpack)"; return 1
  fi
  inst=$WORK/payload/install.sh
  links=($WORK/payload/**/*(@DN))
  if (( ${#links} )) || [[ ! -f $inst || -L $inst ]]; then
    finish_install failed $VERSION "failed (unexpected files in the update)"; return 1
  fi
  if ! backup; then finish_install failed $VERSION "failed (could not keep a copy of the current version)"; return 1; fi

  cd -- $WORK || { finish_install failed $VERSION "failed (no temp folder)"; return 1 }
  PATH=${ORIG_PATH:-$PATH} /bin/zsh $inst --home $BH --no-probe --no-first-run --no-open </dev/null >$UPD/last-install.log 2>&1
  code=$?
  /bin/chmod 600 $UPD/last-install.log 2>/dev/null
  if (( code == 0 )); then
    finish_install installed $VERSION installed
    return 0
  fi
  restore
  finish_install failed $VERSION "failed (the installer stopped with code $code; details in updates/last-install.log)"
  return 1
}

case $CMD in
  check) cmd_check ;;
  install) cmd_install ;;
esac
exit $?
