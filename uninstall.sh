#!/bin/zsh
# Removes Briefing Dashboard from this Mac.
# Usage (from the repo folder): zsh uninstall.sh [--yes] [--home DIR]
#   --yes        don't ask before deleting the app folder (it holds the briefing data)
#   --home DIR   the install folder (default ~/Library/Application Support/BriefingDashboard)
# Skills you added from the dashboard stay in ~/.claude/skills: this never touches them.
# Environment: BRIEFING_APPS_DIR (default ~/Applications) and BRIEFING_SKIP_DOCK=1, as for install.sh.
# Test hooks (environment, tests only): BRIEFING_TEST_LAUNCHCTL, BRIEFING_TEST_LSREGISTER,
# BRIEFING_TEST_AGENTS_DIR replace launchctl, lsregister and ~/Library/LaunchAgents;
# BRIEFING_TEST_DOCK_DOMAIN (a plist path) and BRIEFING_TEST_KILLALL replace the Dock settings and killall.

emulate -L zsh
setopt pipe_fail extended_glob

REPO=${0:A:h}
LABEL=com.briefingdashboard.refresh
LAUNCHCTL=${BRIEFING_TEST_LAUNCHCTL:-/bin/launchctl}
LSREGISTER=${BRIEFING_TEST_LSREGISTER:-}
AGENTS_DIR=${BRIEFING_TEST_AGENTS_DIR:-$HOME/Library/LaunchAgents}
AGENT_PLIST=$AGENTS_DIR/$LABEL.plist
# The Dock app (contract section 23)
APP_NAME="Briefing Dashboard"
APP_ID=com.briefingdashboard.app
APP_EXE=BriefingDashboard
APPS_DIR=${BRIEFING_APPS_DIR:-$HOME/Applications}
APPS_DIR=${APPS_DIR:a}
APP_DEST="$APPS_DIR/$APP_NAME.app"
DOCK_DOMAIN=${BRIEFING_TEST_DOCK_DOMAIN:-com.apple.dock}
KILLALL=${BRIEFING_TEST_KILLALL:-/usr/bin/killall}
integer SKIP_DOCK=0
[[ ${BRIEFING_SKIP_DOCK:-} == 1 ]] && SKIP_DOCK=1

HOME_DIR=""
integer YES=0
while (( $# )); do
  case $1 in
    --home)
      if (( $# < 2 )) || [[ -z $2 ]]; then print -u2 "uninstall.sh: --home needs a folder"; exit 1; fi
      HOME_DIR=$2; shift ;;
    --yes|-y) YES=1 ;;
    -h|--help) sed -n '2,8p' -- ${0:A}; exit 0 ;;
    *) print -u2 "uninstall.sh: unknown option $1 (try --help)"; exit 1 ;;
  esac
  shift
done
[[ -n $HOME_DIR ]] || HOME_DIR="$HOME/Library/Application Support/BriefingDashboard"
HOME_DIR=${HOME_DIR:a}

# Same reading rules as install.sh: nothing in the config is executed.
cfg_get() {
  local key=$1 val="" f line v
  for f in "$HOME_DIR/config.default" "$HOME_DIR/config"; do
    [[ -r $f ]] || continue
    while IFS= read -r line || [[ -n $line ]]; do
      line=${line##[[:space:]]#}
      [[ $line == "export "* ]] && line=${line#export }
      [[ $line == ${key}=* ]] || continue
      v=${line#${key}=}
      if [[ $v == \"* ]]; then v=${v#\"}; v=${v%%\"*}
      elif [[ $v == \'* ]]; then v=${v#\'}; v=${v%%\'*}
      else v=${v%%[[:space:]]##\#*}; v=${v%%[[:space:]]#}; fi
      val=$v
    done < $f
  done
  val=${val//\$\{HOME\}/$HOME}
  val=${val//\$HOME/$HOME}
  print -r -- $val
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

file_url() {
  osascript -l JavaScript -e 'function run(a) { return $.NSURL.fileURLWithPath(a[0]).absoluteString.js }' "$1" 2>/dev/null \
    || print -r -- "file://${1// /%20}"
}

# Same as install.sh: stops this user's processes whose program is exactly this copy's. Arg: the .app path.
stop_app() {
  local exe="$1/Contents/MacOS/$APP_EXE" line p
  local -a pids alive
  for line in ${(f)"$(ps -U $UID -o pid= -o comm= 2>/dev/null)"}; do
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

# Same as install.sh: indexes of our Dock entries (bundle id or file URL); 1 when unreadable.
dock_indexes() {
  local want=${1%/} f=$2 n i id u
  defaults export $DOCK_DOMAIN $f >/dev/null 2>&1 || return 1
  n=$(plutil -extract persistent-apps raw -o - $f 2>/dev/null) || return 0
  [[ $n == <-> ]] || return 1
  for (( i = 0; i < n; i++ )); do
    id=$(plutil -extract persistent-apps.$i.tile-data.bundle-identifier raw -o - $f 2>/dev/null)
    u=$(plutil -extract persistent-apps.$i.tile-data.file-data._CFURLString raw -o - $f 2>/dev/null)
    [[ $id == "$APP_ID" || ${u%/} == "$want" ]] && print -r -- $i
  done
  return 0
}

# Takes our tiles out of the Dock's apps and leaves every other tile as it was, then restarts the Dock.
# Arg: app file URL. Returns 0 removed, 1 nothing to remove, 2 failed (nothing written).
dock_remove() {
  local tmp f out xml i
  integer n
  local -a idx
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/briefing-dock.XXXXXX") || return 2
  f=$tmp/dock.plist
  if ! out=$(dock_indexes $1 $f); then rm -rf -- $tmp; return 2; fi
  idx=(${(f)out})
  if (( ! ${#idx} )); then rm -rf -- $tmp; return 1; fi
  n=$(plutil -extract persistent-apps raw -o - $f)
  for i in ${(On)idx}; do
    plutil -remove persistent-apps.$i $f >/dev/null 2>&1 || { rm -rf -- $tmp; return 2; }
  done
  if [[ $(plutil -extract persistent-apps raw -o - $f 2>/dev/null) != $(( n - ${#idx} )) ]] \
     || ! xml=$(plutil -extract persistent-apps xml1 -o - $f 2>/dev/null); then
    rm -rf -- $tmp; return 2
  fi
  rm -rf -- $tmp
  defaults write $DOCK_DOMAIN persistent-apps "$xml" >/dev/null 2>&1 || return 2
  $KILLALL Dock >/dev/null 2>&1
  return 0
}

# Refuse anything that isn't clearly a Briefing Dashboard install folder.
if [[ -e $HOME_DIR ]]; then
  if [[ $HOME_DIR == / || $HOME_DIR == ${HOME:a} || $HOME_DIR == $REPO || $HOME_DIR == $REPO/app || $REPO == $HOME_DIR/* ]] \
     || [[ ! -d $HOME_DIR || ! -f $HOME_DIR/config.default || ! -d $HOME_DIR/dashboard || ! -d $HOME_DIR/bin ]]; then
    print -r -- "Problem: $HOME_DIR doesn't look like a Briefing Dashboard install folder, so nothing was removed."
    exit 1
  fi
fi

print -r -- "Removing Briefing Dashboard."

# 1. Schedule
$LAUNCHCTL bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1
rm -f -- $AGENT_PLIST
print -r -- "Stopped the scheduled updates."

# 2. Helper app
app="$HOME_DIR/helper/Briefing Helper.app"
if [[ -d $app ]]; then
  if lsreg=$(find_lsregister); then
    $lsreg -u $app >/dev/null 2>&1
  fi
  print -r -- "Turned off the skill buttons."
fi

# 3. Dock app: its Dock entry, then the app copy (only when it really is ours).
app_url=$(file_url $APP_DEST)
if (( ! SKIP_DOCK )); then
  dock_remove $app_url
  case $? in
    0) print -r -- "Took Briefing Dashboard out of the Dock." ;;
    2) print -r -- "Couldn't take Briefing Dashboard out of the Dock. Right-click it in the Dock, then Options, then Remove from Dock." ;;
  esac
fi
if [[ -d $APP_DEST ]]; then
  if [[ $(plutil -extract CFBundleIdentifier raw -o - "$APP_DEST/Contents/Info.plist" 2>/dev/null) == "$APP_ID" ]]; then
    stop_app $APP_DEST
    rm -rf -- $APP_DEST
    if [[ -e $APP_DEST ]]; then
      print -r -- "Problem: couldn't delete $APP_DEST. Delete it in Finder."
    else
      print -r -- "Deleted the Briefing Dashboard app."
    fi
  else
    print -r -- "Left $APP_DEST alone: it isn't the Briefing Dashboard app."
  fi
fi

# 4. Skills he added stay. List them, never touch them.
skills_dir=$(cfg_get SKILLS_DIR)
[[ -n $skills_dir ]] || skills_dir="$HOME/.claude/skills"
typeset -a ours
for m in $skills_dir/*/.briefing-dashboard(N); do ours+=(${m:h:t}); done
if (( ${#ours} )); then
  print -r -- "These skills you added stay in Claude: ${(j:, :)ours}."
  print -r -- "They are in ${skills_dir/#$HOME/~}. Delete a folder there to remove one."
fi

# 5. App folder (with the briefing data and logs)
if [[ ! -e $HOME_DIR ]]; then
  print -r -- "There was no app folder at $HOME_DIR."
  print -r -- "Done."
  exit 0
fi
if (( ! YES )); then
  print -rn -- "Delete $HOME_DIR and the briefing data in it? [y/N] "
  answer=""
  read -r answer
  if [[ ${answer:l} != (y|yes) ]]; then
    print -r -- "Kept $HOME_DIR."
    print -r -- "Done."
    exit 0
  fi
fi
chmod -R u+w -- $HOME_DIR 2>/dev/null
rm -rf -- $HOME_DIR
if [[ -e $HOME_DIR ]]; then
  print -r -- "Problem: couldn't delete $HOME_DIR completely. Delete it in Finder."
  exit 1
fi
print -r -- "Deleted $HOME_DIR."
print -r -- "Done."
exit 0
