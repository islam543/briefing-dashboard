#!/bin/zsh
# Installs Briefing Dashboard for the person signed in to this Mac. Asks nothing.
# Usage (from the repo folder): zsh install.sh [options]
#   --home DIR       install here instead of ~/Library/Application Support/BriefingDashboard
#   --no-probe       skip the connector check (step 5)
#   --no-helper      skip the helper app for the skill buttons (step 6)
#   --no-register    build the helper app but don't register it with macOS (tests)
#   --no-launchd     skip the schedule (step 8)
#   --no-first-run   skip the first update (step 9)
#   --no-open        don't open the app at the end
#   --print-plist    print the schedule (LaunchAgent plist) for --home and exit
# Environment: BRIEFING_APPS_DIR puts the Dock app somewhere other than ~/Applications and
# BRIEFING_SKIP_DOCK=1 leaves the Dock alone (step 7; tests always set both).
# Test hooks (environment, tests only): BRIEFING_TEST_LAUNCHCTL, BRIEFING_TEST_LSREGISTER,
# BRIEFING_TEST_AGENTS_DIR replace launchctl, lsregister and ~/Library/LaunchAgents;
# BRIEFING_TEST_PROBE_WAIT replaces the 15 s wait between connector checks;
# BRIEFING_TEST_DOCK_DOMAIN (a plist path) and BRIEFING_TEST_KILLALL replace the Dock settings and killall.
# Update files (section 24) run this same script from the update, with --no-probe --no-first-run --no-open
# (bin/apply-update.sh). app/VERSION and app/update-key.pub are copied like every other app file.
# Contract: docs/contract.md sections 1, 2, 3, 12, 14, 23 and 24.

emulate -L zsh
setopt pipe_fail extended_glob
umask 077

REPO=${0:A:h}
SRC=$REPO/app
LABEL=com.briefingdashboard.refresh
HELPER_ID=com.briefingdashboard.helper
URL_SCHEME=briefingdash
DEFAULT_HOURS=(7 9 11 13 15 17 19 21)
SYS_PATH=/usr/bin:/bin:/usr/sbin:/sbin
LAUNCHCTL=${BRIEFING_TEST_LAUNCHCTL:-/bin/launchctl}
LSREGISTER=${BRIEFING_TEST_LSREGISTER:-}
AGENTS_DIR=${BRIEFING_TEST_AGENTS_DIR:-$HOME/Library/LaunchAgents}
AGENT_PLIST=$AGENTS_DIR/$LABEL.plist
# The Dock app (section 23): built on Islam's Mac by tools/build-app.sh, shipped ready in the package.
APP_NAME="Briefing Dashboard"
APP_ID=com.briefingdashboard.app
APP_EXE=BriefingDashboard
APP_SRC="$REPO/dist/app/$APP_NAME.app"
APPS_DIR=${BRIEFING_APPS_DIR:-$HOME/Applications}
APPS_DIR=${APPS_DIR:a}
APP_DEST="$APPS_DIR/$APP_NAME.app"
DOCK_DOMAIN=${BRIEFING_TEST_DOCK_DOMAIN:-com.apple.dock}
KILLALL=${BRIEFING_TEST_KILLALL:-/usr/bin/killall}
integer SKIP_DOCK=0
[[ ${BRIEFING_SKIP_DOCK:-} == 1 ]] && SKIP_DOCK=1
DEFAULT_HOME="$HOME/Library/Application Support/BriefingDashboard"

HOME_DIR=""
integer PROBE=1 HELPER=1 REGISTER=1 LAUNCHD=1 FIRST_RUN=1 OPEN_PAGE=1 PRINT_PLIST=0
while (( $# )); do
  case $1 in
    --home)
      if (( $# < 2 )) || [[ -z $2 ]]; then print -u2 "install.sh: --home needs a folder"; exit 1; fi
      HOME_DIR=$2; shift ;;
    --no-probe) PROBE=0 ;;
    --no-helper) HELPER=0 ;;
    --no-register) REGISTER=0 ;;
    --no-launchd) LAUNCHD=0 ;;
    --no-first-run) FIRST_RUN=0 ;;
    --no-open) OPEN_PAGE=0 ;;
    --print-plist) PRINT_PLIST=1 ;;
    -h|--help) sed -n '2,13p' -- ${0:A}; exit 0 ;;
    *) print -u2 "install.sh: unknown option $1 (try --help)"; exit 1 ;;
  esac
  shift
done
[[ -n $HOME_DIR ]] || HOME_DIR=$DEFAULT_HOME
HOME_DIR=${HOME_DIR:a}

# ---------- output ----------

integer STEP=0
TOTAL=10
step() { (( STEP++ )); print -rn -- "[$STEP/$TOTAL] $1... " }
ok() { print -r -- "${1:-done}" }
note() { print -r -- "      $1" }
fail() {
  print -r -- "stopped"
  print -r -- ""
  print -r -- "Problem: $1"
  [[ -n ${2:-} ]] && print -r -- "$2"
  exit 1
}

# ---------- helpers ----------

# KEY -> value from HOME_DIR/config over config.default (same rules as common.js, nothing executed).
cfg_get() {
  local key=$1 val="" f line v def=$HOME_DIR/config.default
  [[ -r $def ]] || def=$SRC/config.default
  for f in $def "$HOME_DIR/config"; do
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

# Replace (or add) KEY="value" in a config file, keeping every other line as it is.
cfg_set() {
  local f=$1 key=$2 val=$3 line found=0
  local -a out
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line == ${key}=* ]]; then out+=("$key=\"$val\""); found=1
    else out+=("$line"); fi
  done < $f
  (( found )) || out+=("$key=\"$val\"")
  print -rl -- "${out[@]}" > "$f.tmp" && chmod 600 "$f.tmp" && mv -f "$f.tmp" $f
}

# Section 2: the same lookup the job uses (config CLAUDE_BIN, PATH, the usual places, newest copy).
source $SRC/bin/claude-path.zsh
find_claude() { claude_path "$(cfg_get CLAUDE_BIN)" "$PATH" }
# What goes in config CLAUDE_BIN: nothing for a versioned copy (Claude Code deletes old versions when
# it updates itself, so the job looks it up again each run), else the path found.
pin_for() {
  if [[ $1 == $HOME/.local/share/claude/versions/* || $1 == "$HOME/Library/Application Support/Claude/claude-code/"* ]]; then
    print -r -- ""
  else
    print -r -- $1
  fi
}

# REFRESH_HOURS -> sorted unique hours 0..23 (same rules as common.js parseHours).
refresh_hours() {
  local -a raw out
  local -A seen
  local x
  raw=(${=$(cfg_get REFRESH_HOURS)//,/ })
  for x in $raw; do
    [[ $x == <0-23> && ${#x} -le 2 ]] || continue
    x=$(( 10#$x ))
    [[ -n ${seen[$x]:-} ]] && continue
    seen[$x]=1; out+=($x)
  done
  out=(${(n)out})
  (( ${#out} )) || out=($DEFAULT_HOURS)
  print -r -- ${(j: :)out}
}

xml_escape() {
  local s=$1
  s=${s//&/&amp;}; s=${s//</&lt;}; s=${s//>/&gt;}
  print -r -- $s
}

# The LaunchAgent plist (step 7) on stdout. Args: claude path.
make_plist() {
  local claude=$1 h path_env
  local home_x=$(xml_escape $HOME_DIR)
  path_env=$SYS_PATH
  [[ -n $claude && ${claude:h} != (/usr/bin|/bin|/usr/sbin|/sbin) ]] && path_env="${claude:h}:$SYS_PATH"
  print -r -- '<?xml version="1.0" encoding="UTF-8"?>'
  print -r -- '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
  print -r -- '<plist version="1.0">'
  print -r -- '<dict>'
  print -r -- "  <key>Label</key><string>$LABEL</string>"
  print -r -- '  <key>ProgramArguments</key>'
  print -r -- "  <array><string>/bin/zsh</string><string>$home_x/bin/refresh.sh</string><string>--scheduled</string></array>"
  print -r -- '  <key>StartCalendarInterval</key>'
  print -r -- '  <array>'
  # Every hour, minute 0 (section 17): refresh.sh itself decides whether one of his update times is due,
  # so changing the times on the page needs no launchd change.
  for h in {0..23}; do
    print -r -- "    <dict><key>Hour</key><integer>$h</integer><key>Minute</key><integer>0</integer></dict>"
  done
  print -r -- '  </array>'
  print -r -- '  <key>EnvironmentVariables</key>'
  print -r -- '  <dict>'
  print -r -- "    <key>BRIEFING_HOME</key><string>$home_x</string>"
  print -r -- "    <key>PATH</key><string>$(xml_escape $path_env)</string>"
  print -r -- '    <key>LANG</key><string>en_US.UTF-8</string>'
  print -r -- '  </dict>'
  print -r -- "  <key>StandardOutPath</key><string>$home_x/logs/launchd.log</string>"
  print -r -- "  <key>StandardErrorPath</key><string>$home_x/logs/launchd.log</string>"
  print -r -- '  <key>LowPriorityIO</key><true/>'
  print -r -- '</dict>'
  print -r -- '</plist>'
}

# Copies app/ into HOME_DIR. Keeps config, data/, logs/, work/, updates/ and the compiled helper.
# Each part is copied next to the old one and then swapped in, so a running job keeps its files.
copy_app() {
  local e name f
  mkdir -p -- $HOME_DIR || return 1
  for e in $SRC/*(N); do
    name=${e:t}
    case $name in
      config|data|logs|work|updates) continue ;;
      helper)
        mkdir -p -- $HOME_DIR/helper || return 1
        for f in $e/*.applescript(N); do
          rm -f -- "$HOME_DIR/helper/${f:t}"
          ditto --norsrc --noextattr --noqtn --noacl $f "$HOME_DIR/helper/${f:t}" || return 1
        done
        continue ;;
    esac
    rm -rf -- "$HOME_DIR/$name.new"
    ditto --norsrc --noextattr --noqtn --noacl $e "$HOME_DIR/$name.new" || return 1
    rm -rf -- "$HOME_DIR/$name"
    mv -- "$HOME_DIR/$name.new" "$HOME_DIR/$name" || return 1
  done
  mkdir -p -- $HOME_DIR/data $HOME_DIR/logs $HOME_DIR/work || return 1
  # The page reads dashboard/data.js (Safari won't load ../data/ from file://).
  # The swap above replaced dashboard/, so put the current data back next to the page.
  rm -f -- $HOME_DIR/dashboard/data.js
  if [[ -f $HOME_DIR/data/data.js ]]; then
    cp -p -- $HOME_DIR/data/data.js $HOME_DIR/dashboard/data.js || return 1
  fi
}

# Folders 700, files 600, bin/*.sh 700. App bundles keep their own modes.
fix_perms() {
  find $HOME_DIR -name '*.app' -prune -o -type d -exec chmod 700 {} + || return 1
  find $HOME_DIR -name '*.app' -prune -o -type f -exec chmod 600 {} + || return 1
  local f
  for f in $HOME_DIR/bin/*.sh(N); do chmod 700 $f || return 1; done
}

file_url() {
  osascript -l JavaScript -e 'function run(a) { return $.NSURL.fileURLWithPath(a[0]).absoluteString.js }' "$1" 2>/dev/null \
    || print -r -- "file://${1// /%20}"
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

# Stops our running copy of the Dock app so the new one starts. It holds no data (the page and its data
# are on disk). Only this user's processes whose program is exactly this copy's. Arg: the .app path.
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

# Step 7: copies the app next to the old one, removes the quarantine mark from this copy only, checks
# the signature, then swaps it in. Returns 2 when the app in this copy is damaged.
install_app() {
  local stage new
  mkdir -p -- $APPS_DIR || return 1
  stage=$(mktemp -d "$APPS_DIR/.briefing-app.XXXXXX") || return 1
  new="$stage/$APP_NAME.app"
  if ! ditto --norsrc --noextattr --noqtn --noacl $APP_SRC $new; then rm -rf -- $stage; return 1; fi
  xattr -dr com.apple.quarantine $new 2>/dev/null
  if ! codesign --verify --strict $new >/dev/null 2>&1; then rm -rf -- $stage; return 2; fi
  stop_app $APP_DEST
  rm -rf -- $APP_DEST
  mv -- $new $APP_DEST || { rm -rf -- $stage; return 1; }
  rmdir -- $stage 2>/dev/null
  return 0
}

# Dock entries (persistent-apps) that are this app: our bundle id, or our file URL (a tile the Dock has
# not filled in yet). Prints their indexes. Returns 1 when the Dock settings can't be read.
# Args: app file URL, a temp file for the exported settings.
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

# Adds one tile at the end of the Dock's apps, then restarts the Dock so it shows. Arg: app file URL.
dock_add() {
  local u=$(xml_escape $1)
  defaults write $DOCK_DOMAIN persistent-apps -array-add "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>$u</string><key>_CFURLStringType</key><integer>15</integer></dict></dict><key>tile-type</key><string>file-tile</string></dict>" >/dev/null 2>&1 || return 1
  $KILLALL Dock >/dev/null 2>&1
  return 0
}

# The app, with BRIEFING_HOME when this install is not in the normal place (the Dock icon itself always
# opens the normal place).
open_app() {
  if [[ $HOME_DIR == ${DEFAULT_HOME:a} ]]; then
    open $APP_DEST >/dev/null 2>&1
  else
    open --env "BRIEFING_HOME=$HOME_DIR" $APP_DEST >/dev/null 2>&1
  fi
}

# ---------- --print-plist ----------

if (( PRINT_PLIST )); then
  make_plist "$(find_claude)"
  exit 0
fi

print -r -- "Installing Briefing Dashboard. This takes a few minutes and asks nothing."
print -r -- ""

# ---------- 1. Mac check ----------

step "Checking this Mac"
[[ $(uname -s) == Darwin ]] || fail "This installer only works on a Mac."
(( EUID != 0 )) || fail "Don't use sudo. Run it again as: zsh install.sh"
[[ $HOME_DIR != / && $HOME_DIR != ${HOME:a} ]] || fail "That install folder can't be used. Leave out --home to use the normal place."
[[ $HOME_DIR != $SRC && $HOME_DIR != $SRC/* && $REPO != $HOME_DIR/* ]] || fail "The install folder can't contain or be inside the app folder. Leave out --home to use the normal place."
# The installer sets permissions on everything in the folder, so never use one that holds other files.
if [[ -n $HOME_DIR(#qN/F) && ! -f $HOME_DIR/config.default ]]; then
  fail "The folder $HOME_DIR already has other files in it." "Leave out --home to use the normal place, or choose an empty folder."
fi
for f in bin/claude-run.sh lib/common.js lib/store.js dashboard/index.html config.default; do
  [[ -f $SRC/$f ]] || fail "This copy of the app is incomplete (app/$f is missing)." "Ask Islam for a fresh copy, then run this again."
done
(( PROBE )) && [[ ! -f $SRC/lib/prep.js ]] && fail "This copy of the app is incomplete (app/lib/prep.js is missing)." "Ask Islam for a fresh copy, then run this again."
(( HELPER )) && for f in helper/BriefingHelper.applescript lib/skills.js bin/revise-skill.sh; do
  [[ -f $SRC/$f ]] || fail "This copy of the app is incomplete (app/$f is missing)." "Ask Islam for a fresh copy, then run this again."
done
(( LAUNCHD || FIRST_RUN )) && [[ ! -f $SRC/bin/refresh.sh ]] && fail "This copy of the app is incomplete (app/bin/refresh.sh is missing)." "Ask Islam for a fresh copy, then run this again."
if [[ ! -x "$APP_SRC/Contents/MacOS/$APP_EXE" || ! -f "$APP_SRC/Contents/Info.plist" ]]; then
  # In the repo the app is built here; the package always has it (tools/make-package.sh checks).
  [[ -f $REPO/tools/build-app.sh ]] && fail "The Briefing Dashboard app isn't built yet." "Run zsh tools/build-app.sh, then run this again."
  fail "This copy of the app is incomplete (the Briefing Dashboard app is missing)." "Ask Islam for a fresh copy, then run this again."
fi
ok "ok"

# ---------- 2. Claude Code ----------

step "Finding Claude Code"
CLAUDE=$(find_claude) || fail "Claude Code isn't installed. Install it from https://claude.com/download, sign in, then run this again."
[[ $CLAUDE != *[\"\$\`\\]* && $CLAUDE != *$'\n'* ]] || fail "Claude Code is in a folder with unusual characters in its name ($CLAUDE)." "Reinstall it from https://claude.com/download, then run this again."
ok "found"

# ---------- 3. Signed in ----------

step "Checking Claude Code is signed in"
AUTH=$("$CLAUDE" auth status 2>/dev/null)
if [[ ! $AUTH =~ '"loggedIn"[[:space:]]*:[[:space:]]*true' ]]; then
  fail "Claude Code is signed out." "Open Terminal, type claude and press Return, sign in with your Claude account, type /exit, then run this again."
fi
if [[ ! $AUTH =~ '"authMethod"[[:space:]]*:[[:space:]]*"claude\.ai"' ]]; then
  fail "Claude Code is signed in with an API key, not with a Claude account." "Open Terminal, type claude, then /login, and choose your Claude account. If ANTHROPIC_API_KEY is set in this Terminal, remove it. Then run this again."
fi
unset AUTH
ok "signed in"

# ---------- 4. Copy the app ----------

step "Copying the app to ${HOME_DIR/#$HOME/~}"
copy_app || fail "Couldn't copy the app into $HOME_DIR." "Check the Mac has free disk space, then run this again."
if [[ ! -f $HOME_DIR/config ]]; then
  cp -- $HOME_DIR/config.default $HOME_DIR/config || fail "Couldn't create the settings file in $HOME_DIR." "Run this again."
  cfg_set $HOME_DIR/config CLAUDE_BIN "$(pin_for $CLAUDE)" || fail "Couldn't write the settings file in $HOME_DIR." "Run this again."
else
  current=$(cfg_get CLAUDE_BIN)
  if [[ $current != "$(pin_for $CLAUDE)" ]]; then
    cfg_set $HOME_DIR/config CLAUDE_BIN "$(pin_for $CLAUDE)" || fail "Couldn't update the settings file in $HOME_DIR." "Run this again."
  fi
fi
fix_perms || fail "Couldn't set the folder permissions in $HOME_DIR." "Run this again."
ok "done"
# Update files are checked against this key (section 24). Without it the app refuses every update file.
[[ -f $HOME_DIR/update-key.pub ]] || note "Update files won't work on this Mac yet: app/update-key.pub is missing in this copy."
export BRIEFING_HOME=$HOME_DIR

# ---------- 5. Connectors ----------

step "Checking Gmail, Google Calendar and Outlook in Claude (about 30 seconds)"
if (( PROBE )); then
  probe_dir=$(mktemp -d "${TMPDIR:-/tmp}/briefing-probe.XXXXXX") || fail "Couldn't make a temporary folder." "Run this again."
  print -r -- "Reply with ok true." > $probe_dir/prompt.txt
  print -r -- '{"type":"object","properties":{"ok":{"type":"boolean"}},"required":["ok"]}' > $probe_dir/schema.json
  # Connectors load in the background when Claude starts; with many of them, Gmail or Calendar can
  # still be "pending" when this short run begins. Then wait and look again (3 tries in all).
  integer attempt
  for attempt in 1 2 3; do
    rm -f -- $HOME_DIR/logs/probe-*.jsonl(N) $HOME_DIR/logs/probe-*.err(N)
    probe_log=$HOME_DIR/logs/probe-$(date +%Y%m%d-%H%M%S).jsonl
    CLAUDE_BIN=$CLAUDE MODEL=haiku FALLBACK_MODEL="" ALLOWED_TOOLS="" WORK_DIR=$HOME_DIR/work \
      RUN_TIMEOUT_SECONDS=180 PATH="${CLAUDE:h}:$SYS_PATH" \
      /bin/zsh $HOME_DIR/bin/claude-run.sh $probe_dir/prompt.txt $probe_dir/schema.json $probe_log 2
    probe_code=$?
    # prep.js discover prints "<connector> <status>" lines (gmail, google_calendar, microsoft_365, slack;
    # connected, needs-auth, failed, pending, absent) and exits 1 when the run never started.
    discovered=$(osascript -l JavaScript $HOME_DIR/lib/prep.js discover $HOME_DIR $probe_log 2>/dev/null)
    discover_code=$?
    [[ $discovered == *(gmail|google_calendar)' pending'* ]] || break
    (( attempt < 3 )) && sleep ${BRIEFING_TEST_PROBE_WAIT:-15}
  done
  rm -rf -- $probe_dir
  integer gmail=0 gcal=0 m365=0 slack=0 seen=0 flaky=0
  for line in ${(f)discovered}; do
    line=${${line##[[:space:]]#}%%[[:space:]]#}
    [[ $line == *[[:space:]]* ]] || continue
    state=${${line##*[[:space:]]}:l}
    name=${${line%[[:space:]]*}:l}
    [[ $state == unknown ]] && continue
    case $name in
      *gmail*) seen=1; [[ $state == connected ]] && gmail=1 ;;
      *google*calendar*) seen=1; [[ $state == connected ]] && gcal=1 ;;
      *microsoft*|*365*|*outlook*|*teams*) seen=1; [[ $state == connected ]] && m365=1 ;;
      slack) [[ $state == connected ]] && slack=1; continue ;; # optional: never a retry or a failure
      *) continue ;;
    esac
    [[ $state == (failed|pending) ]] && flaky=1
  done
  if (( discover_code != 0 || ! seen )); then
    fail "Claude Code couldn't finish a short test run (code $probe_code)." "Check the internet connection, then run this again. Details: ${probe_log%.jsonl}.err"
  fi
  if (( ! (gmail || m365) || ! (gcal || m365) )); then
    if (( flaky )); then
      fail "Connect Gmail and Google Calendar in Claude: Settings, then Connectors. For Outlook, connect Microsoft 365." "If they already show as connected there, Claude couldn't reach them just now: check the internet connection, then run this again."
    fi
    fail "Connect Gmail and Google Calendar in Claude: Settings, then Connectors. For Outlook, connect Microsoft 365." "Then run this again."
  fi
  found=()
  (( gmail )) && found+=("Gmail")
  (( gcal )) && found+=("Google Calendar")
  (( m365 )) && found+=("Outlook")
  (( slack )) && found+=("Slack")
  ok "${(j:, :)found} connected"
  (( m365 )) || note "Outlook isn't connected. That's fine: it joins automatically once Microsoft 365 is connected in Claude."
else
  ok "skipped"
fi

# ---------- 6. Helper app ----------

step "Setting up the Briefing Dashboard buttons"
if (( HELPER )); then
  app="$HOME_DIR/helper/Briefing Helper.app"
  plist="$app/Contents/Info.plist"
  rm -rf -- $app
  osacompile -o $app "$HOME_DIR/helper/BriefingHelper.applescript" >/dev/null 2>&1 \
    || fail "Couldn't build the helper app." "Run this again. If it keeps failing, send Islam a photo of this window."
  plutil -replace CFBundleIdentifier -string $HELPER_ID $plist \
    && plutil -replace LSUIElement -bool true $plist \
    && plutil -replace NSAppleEventsUsageDescription -string "Briefing Helper uses automation to read Outlook when you refresh your dashboard." $plist \
    && plutil -replace CFBundleURLTypes -json "[{\"CFBundleURLName\":\"$HELPER_ID\",\"CFBundleURLSchemes\":[\"$URL_SCHEME\"]}]" $plist \
    || fail "Couldn't set up the helper app." "Run this again."
  codesign --force --sign - $app >/dev/null 2>&1 || fail "Couldn't sign the helper app." "Run this again."
  if (( REGISTER )); then
    lsreg=$(find_lsregister) || fail "Couldn't find the macOS tool that links the buttons to the helper." "Send Islam a photo of this window."
    $lsreg -f $app >/dev/null 2>&1 || fail "Couldn't link the dashboard buttons to the helper app." "Run this again."
    ok "done"
  else
    ok "built (not registered)"
  fi
else
  ok "skipped"
fi

# ---------- 7. Dock app ----------

step "Adding Briefing Dashboard to your Dock"
install_app
case $? in
  0) ;;
  2) fail "The Briefing Dashboard app in this copy is damaged." "Ask Islam for a fresh copy, then run this again." ;;
  *) fail "Couldn't copy Briefing Dashboard to ${APPS_DIR/#$HOME/~}." "Check the Mac has free disk space, then run this again." ;;
esac
app_url=$(file_url $APP_DEST)
integer IN_DOCK=0
if (( SKIP_DOCK )); then
  ok "copied, Dock skipped"
else
  dock_tmp=$(mktemp -d "${TMPDIR:-/tmp}/briefing-dock.XXXXXX") || fail "Couldn't make a temporary folder." "Run this again."
  dock_note="Couldn't add it to the Dock. It is in ${APPS_DIR/#$HOME/~}: drag it to the Dock from there."
  if ! dock_idx=$(dock_indexes $app_url $dock_tmp/dock.plist); then
    ok "copied"; note $dock_note
  elif [[ -n $dock_idx ]]; then
    IN_DOCK=1; ok "already in the Dock"
  elif dock_add $app_url; then
    IN_DOCK=1; ok "done"
  else
    ok "copied"; note $dock_note
  fi
  rm -rf -- $dock_tmp
fi

# ---------- 8. Schedule ----------

hour_list=$(printf '%02d:00, ' ${=$(refresh_hours)})
step "Scheduling updates at ${hour_list%, }"
if (( LAUNCHD )); then
  mkdir -p -- $AGENTS_DIR || fail "Couldn't create $AGENTS_DIR." "Run this again."
  make_plist $CLAUDE > "$AGENT_PLIST.tmp" || fail "Couldn't write the schedule." "Run this again."
  chmod 644 "$AGENT_PLIST.tmp"
  plutil -lint -s "$AGENT_PLIST.tmp" || { rm -f -- "$AGENT_PLIST.tmp"; fail "The schedule file isn't valid." "Send Islam a photo of this window."; }
  mv -f -- "$AGENT_PLIST.tmp" $AGENT_PLIST || fail "Couldn't save the schedule." "Run this again."
  domain="gui/$(id -u)"
  $LAUNCHCTL bootout "$domain/$LABEL" >/dev/null 2>&1
  integer tries=0
  until $LAUNCHCTL bootstrap $domain $AGENT_PLIST >/dev/null 2>&1; do
    (( ++tries >= 3 )) && fail "Couldn't turn on the schedule." "Restart the Mac, then run this again."
    sleep 2
  done
  ok "done"
else
  ok "skipped"
fi

# ---------- 9. First update ----------

integer first_failed=0
if (( FIRST_RUN )); then
  print -r -- "[$(( ++STEP ))/$TOTAL] Running the first update. This takes 1 to 3 minutes."
  /bin/zsh $HOME_DIR/bin/refresh.sh --verbose || first_failed=1
else
  step "Running the first update"
  ok "skipped"
fi

# ---------- 10. The app ----------

page=$HOME_DIR/dashboard/index.html
url=$(file_url $page)
step "Opening Briefing Dashboard"
if (( OPEN_PAGE )); then
  if open_app; then ok "done"
  elif open $page >/dev/null 2>&1; then ok "opened the page in the browser instead"
  else ok "open it by hand with the address below"; fi
else
  ok "skipped"
fi
print -r -- ""
if (( IN_DOCK )); then
  print -r -- "Briefing Dashboard is in your Dock. Click it any time to see your page."
else
  print -r -- "Briefing Dashboard is in ${APPS_DIR/#$HOME/~}. Double-click it there to see your page."
fi
[[ $HOME_DIR == ${DEFAULT_HOME:a} ]] || print -r -- "Note: from the Dock it opens the normal install folder, not $HOME_DIR."
print -r -- "If the app won't open, this address shows the page in a browser: $url"
if (( first_failed )); then
  print -r -- ""
  print -r -- "Problem: the first update didn't finish. The line at the top of the page says why."
  print -r -- "Fix that, then run: zsh '$HOME_DIR/bin/refresh.sh' --verbose"
  print -r -- "Scheduled updates keep trying on their own."
  exit 1
fi
print -r -- "All set."
exit 0
