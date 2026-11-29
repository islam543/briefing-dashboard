#!/bin/zsh
# Tests for install.sh, uninstall.sh and app/helper/BriefingHelper.applescript
# (docs/contract.md sections 1, 2, 3, 12, 14 and 23).
# Safe by construction: every run uses a temp HOME, a fake claude, and fake launchctl, lsregister
# and killall (BRIEFING_TEST_* hooks), always with --no-open. Nothing is loaded into the real
# launchd, nothing is registered with LaunchServices, the real claude never runs, and the real
# ~/Library/LaunchAgents and ~/.claude/skills are never touched. The Dock app goes to a temp
# BRIEFING_APPS_DIR with BRIEFING_SKIP_DOCK=1; the Dock cases use a temp plist file in place of the
# Dock settings (BRIEFING_TEST_DOCK_DOMAIN), so the real Dock and ~/Applications are never touched.
# The installer runs from a temp copy of the repo. Files other tickets haven't delivered yet
# are replaced there by stubs (listed at the start); refresh.sh and prep.js are always stubbed
# for the installer-logic cases, and the real prep.js is used in its own case when it exists.
# The Dock app in the temp copy is a fake: a tiny signed program that only waits (built with cc).
# Usage: zsh tests/test-install.sh

emulate -L zsh
setopt pipe_fail extended_glob
export LC_ALL=en_US.UTF-8   # Arabic and emoji test values must survive

ROOT=${0:A:h:h}
TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/briefing-test-install.XXXXXX") || exit 1
TMPROOT=${TMPROOT:A}
typeset -a BG_PIDS   # fake app processes started by the "running app" cases
trap 'kill ${BG_PIDS[@]} 2>/dev/null; chmod -R u+w "$TMPROOT" 2>/dev/null; rm -rf "$TMPROOT"' EXIT

U=$TMPROOT/user                 # the fake HOME for every run
FB=$TMPROOT/fakebin
CALLS=$TMPROOT/calls
RT=$TMPROOT/repo                # temp repo copy with stubs
LABEL=com.briefingdashboard.refresh
UID_NOW=$(id -u)
mkdir -p $U $FB $CALLS $TMPROOT/tmp $RT/app

integer PASS=0 FAIL=0 SKIP=0
typeset -a ERRS
CASE=""
begin() { CASE=$1; ERRS=(); rm -f $CALLS/*(N) }
finish() {
  if (( ${#ERRS} == 0 )); then
    print -r -- "PASS $CASE"; (( PASS++ ))
  else
    print -r -- "FAIL $CASE"; local e; for e in "${ERRS[@]}"; do print -r -- "     $e"; done; (( FAIL++ ))
  fi
}
skip() { print -r -- "SKIP $1 ($2)"; (( SKIP++ )) }
eq() { [[ "$1" == "$2" ]] || ERRS+=("${3:-value}: expected [$2], got [$1]") }
has() { [[ "$1" == *"$2"* ]] || ERRS+=("${3:-output} should contain [$2]") }
hasnt() { [[ "$1" != *"$2"* ]] || ERRS+=("${3:-output} should not contain [$2]") }
ok() { "$@" >/dev/null 2>&1 || ERRS+=("failed: $*") }
plx() { plutil -extract "$2" raw -o - "$1" 2>/dev/null }   # FILE KEYPATH -> raw value
mode() { stat -f %Lp "$1" 2>/dev/null }
no_dash() { [[ "$1" != *$'\xe2\x80\x94'* ]] || ERRS+=("output has an em-dash") }

# ---------------------------------------------------------------- fakes

cat > $FB/claude <<'EOF'
#!/bin/zsh
print -r -- "$*" >> "$FAKE_CALLS/claude.log"
if [[ $1 == auth && $2 == status ]]; then
  case ${FAKE_AUTH:-in} in
    in)  print -r -- $'{\n  "loggedIn": true,\n  "authMethod": "claude.ai",\n  "apiProvider": "firstParty"\n}'; exit 0 ;;
    api) print -r -- '{"loggedIn": true, "authMethod": "api_key", "apiProvider": "firstParty"}'; exit 0 ;;
    *)   print -r -- '{"loggedIn": false, "authMethod": "none"}'; exit 1 ;;
  esac
fi
if [[ $1 == -p ]]; then
  cat > "$FAKE_CALLS/claude-stdin.txt"
  [[ -n ${FAKE_PROBE_LOG:-} ]] && cat -- "$FAKE_PROBE_LOG"
  exit ${FAKE_CLAUDE_EXIT:-0}
fi
exit 0
EOF
for t in launchctl lsregister killall; do
  print -r -- "#!/bin/zsh
print -r -- \"\${(j:|:)@}\" >> \"\$FAKE_CALLS/$t.log\"
exit 0" > $FB/fake-$t
done
chmod 700 $FB/*

# ---------------------------------------------------------------- temp repo

cp $ROOT/install.sh $ROOT/uninstall.sh $RT/
for e in $ROOT/app/*(N); do
  case ${e:t} in config|data|logs|work|updates) continue ;; esac   # never copy dev runtime state
  ditto $e $RT/app/${e:t}
done
# Dev-mode leftovers in app/ that the installer must not copy.
mkdir -p $RT/app/data $RT/app/logs $RT/app/work $RT/app/updates
print -r -- 'MODEL="dev"' > $RT/app/config
print -r -- '{"dev":true}' > $RT/app/data/store.json
print -r -- 'dev log' > $RT/app/logs/run-dev.jsonl
print -r -- 'dev work' > $RT/app/work/dev.txt
print -r -- 'dev update' > $RT/app/updates/incoming.bdupdate
print -r -- 'window.BRIEFING = {dev:true};' > $RT/app/dashboard/data.js
# The public key for update files (section 24): always a temp one here, never the real key.
mkdir -p $TMPROOT/keys && chmod 700 $TMPROOT/keys
/usr/bin/openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out $TMPROOT/keys/test.pem >/dev/null 2>&1
/usr/bin/openssl pkey -in $TMPROOT/keys/test.pem -pubout -out $RT/app/update-key.pub 2>/dev/null \
  || print -r -- "note: couldn't make a temp public key"

typeset -a STUBBED
[[ -f $RT/app/lib/skills.js ]] || { STUBBED+=(lib/skills.js); print -r -- 'function run(argv) { return "" }' > $RT/app/lib/skills.js }
[[ -f $RT/app/bin/revise-skill.sh ]] || { STUBBED+=(bin/revise-skill.sh); print -r -- '#!/bin/zsh
exit 0' > $RT/app/bin/revise-skill.sh }
[[ -f $ROOT/app/bin/refresh.sh ]] || STUBBED+=(bin/refresh.sh)
[[ -f $ROOT/app/lib/prep.js ]] || STUBBED+=(lib/prep.js)
# Always stubbed for the installer-logic cases (the real one is used in its own case).
cat > $RT/app/bin/refresh.sh <<'EOF'
#!/bin/zsh
print -r -- "refresh $* home=$BRIEFING_HOME" >> "$FAKE_CALLS/refresh.log"
print -r -- "Stub refresh."
exit ${FAKE_REFRESH_EXIT:-0}
EOF
cat > $RT/app/lib/prep.js <<'EOF'
ObjC.import('stdlib');
function run(argv) {
  var env = $.NSProcessInfo.processInfo.environment;
  var v = env.objectForKey('FAKE_DISCOVER'), e = env.objectForKey('FAKE_DISCOVER_EXIT');
  var out = v.isNil() ? '' : v.js;
  // "first||second||...": one answer per call, the last one repeats (connector check retries).
  var calls = env.objectForKey('FAKE_CALLS'), n = 0;
  if (!calls.isNil()) {
    var f = calls.js + '/discover.n', t = $.NSString.stringWithContentsOfFileEncodingError(f, $.NSUTF8StringEncoding, null);
    n = t.isNil() ? 0 : parseInt(t.js, 10) || 0;
    $(String(n + 1)).writeToFileAtomicallyEncodingError(f, true, $.NSUTF8StringEncoding, null);
  }
  var parts = out.split('||');
  out = parts[Math.min(n, parts.length - 1)];
  if (out) $.NSFileHandle.fileHandleWithStandardOutput.writeData($(out + '\n').dataUsingEncoding($.NSUTF8StringEncoding));
  $.exit(e.isNil() ? 0 : parseInt(e.js, 10));
}
EOF
(( ${#STUBBED} )) && print -r -- "note: not in the repo yet, stubbed in the temp copy: ${(j:, :)STUBBED}"

# The Dock app as tools/build-app.sh leaves it in dist/app, faked: same name, bundle id and program
# name, ad hoc signed, and a program that only waits, so a case can run it like an open app.
print -r -- '#include <unistd.h>
int main(void) { sleep(120); return 0; }' > $TMPROOT/fakeapp.c
make_fake_app() { # FOLDER [BUNDLE_ID]
  local a="$1/Briefing Dashboard.app"
  mkdir -p "$a/Contents/MacOS" "$a/Contents/Resources" || return 1
  print -r -- '<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>'${2:-com.briefingdashboard.app}'</string>
<key>CFBundleExecutable</key><string>BriefingDashboard</string>
<key>CFBundleName</key><string>Briefing Dashboard</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>' > "$a/Contents/Info.plist"
  print -r -- 'fake resource' > "$a/Contents/Resources/note.txt"
  cc -o "$a/Contents/MacOS/BriefingDashboard" $TMPROOT/fakeapp.c 2>/dev/null || return 1
  codesign --force --sign - "$a" >/dev/null 2>&1
}
FAKE_APP="$RT/dist/app/Briefing Dashboard.app"
make_fake_app $RT/dist/app || print -r -- "note: couldn't build the fake Dock app (is cc missing?): the install cases will fail"

# Runs a command with a clean environment: temp HOME, fake claude first on PATH, fake launchd tools,
# the Dock app into a temp folder with the Dock skipped (or a temp Dock settings file, never the real one).
run_env() {
  env -i HOME=$U USER=${USER:-tester} LOGNAME=${LOGNAME:-tester} TMPDIR=$TMPROOT/tmp/ LANG=en_US.UTF-8 \
    PATH=${TEST_PATH:-$FB:/usr/bin:/bin:/usr/sbin:/sbin} \
    BRIEFING_TEST_LAUNCHCTL=$FB/fake-launchctl BRIEFING_TEST_LSREGISTER=$FB/fake-lsregister \
    BRIEFING_TEST_AGENTS_DIR=$U/Library/LaunchAgents \
    BRIEFING_APPS_DIR=${TEST_APPS_DIR:-$U/Applications} BRIEFING_SKIP_DOCK=${TEST_SKIP_DOCK:-1} \
    BRIEFING_TEST_DOCK_DOMAIN=${TEST_DOCK:-$TMPROOT/dock-unused/com.apple.dock} BRIEFING_TEST_KILLALL=$FB/fake-killall \
    FAKE_CALLS=$CALLS FAKE_AUTH=${FAKE_AUTH:-in} FAKE_PROBE_LOG=${FAKE_PROBE_LOG:-} \
    FAKE_DISCOVER=${FAKE_DISCOVER:-} FAKE_DISCOVER_EXIT=${FAKE_DISCOVER_EXIT:-0} BRIEFING_TEST_PROBE_WAIT=0 \
    FAKE_REFRESH_EXIT=${FAKE_REFRESH_EXIT:-0} FAKE_CLAUDE_EXIT=${FAKE_CLAUDE_EXIT:-0} \
    "$@"
}
inst() { run_env /bin/zsh ${INSTALLER:-$RT/install.sh} "$@" }
uninst() { run_env /bin/zsh $RT/uninstall.sh "$@" }
QUIET=(--no-probe --no-helper --no-launchd --no-first-run --no-open)
AGENT=$U/Library/LaunchAgents/$LABEL.plist

# Lists permission problems under an install home (bundles excluded: they keep their own modes).
perm_errors() {
  local h=$1 f m
  m=$(mode $h); [[ $m == 700 ]] || print -r -- "home is $m, want 700"
  for f in $h/**/*(DN^@); do
    [[ $f == *.app || $f == *.app/* ]] && continue
    m=$(mode $f)
    if [[ -d $f ]]; then [[ $m == 700 ]] || print -r -- "${f#$h/} is $m, want 700"
    elif [[ $f == $h/bin/*.sh ]]; then [[ $m == 700 ]] || print -r -- "${f#$h/} is $m, want 700"
    else [[ $m == 600 ]] || print -r -- "${f#$h/} is $m, want 600"; fi
  done
}

# ---------------------------------------------------------------- syntax

begin "zsh -n install.sh and uninstall.sh"
ok zsh -n $ROOT/install.sh
ok zsh -n $ROOT/uninstall.sh
finish

begin "osacompile builds the helper source"
mkdir -p $TMPROOT/compiled
ok osacompile -o "$TMPROOT/compiled/Briefing Helper.app" $ROOT/app/helper/BriefingHelper.applescript
[[ -f "$TMPROOT/compiled/Briefing Helper.app/Contents/Resources/Scripts/main.scpt" ]] || ERRS+=("main.scpt missing")
finish

# ---------------------------------------------------------------- fresh install

H="$TMPROOT/Application Support/BriefingDashboard"
APP="$H/helper/Briefing Helper.app"
begin "fresh install (--no-probe --no-launchd --no-first-run --no-open) copies the app, config, permissions, helper"
out=$(inst --home $H --no-probe --no-launchd --no-first-run --no-open 2>&1); code=$?
eq $code 0 "exit code"
for f in bin/claude-run.sh bin/refresh.sh lib/common.js lib/store.js lib/prep.js lib/skills.js dashboard/index.html \
         dashboard/app.js prompt/output.schema.json config.default config helper/BriefingHelper.applescript; do
  [[ -f $H/$f ]] || ERRS+=("missing $f")
done
for d in data logs work; do [[ -d $H/$d ]] || ERRS+=("missing $d/"); done
for f in $RT/app/**/*(D.N); do
  r=${f#$RT/app/}
  [[ $r == (config|data/*|logs/*|work/*|updates/*|dashboard/data.js) ]] && continue
  cmp -s $f $H/$r || ERRS+=("$r differs from app/$r")
done
leftover=($H/data/*(DN) $H/logs/*(DN) $H/work/*(DN))
(( ${#leftover} == 0 )) || ERRS+=("dev runtime files were copied: ${leftover[*]}")
[[ ! -e $H/updates ]] || ERRS+=("the dev updates/ folder was copied")
[[ ! -e $H/dashboard/data.js ]] || ERRS+=("the dev dashboard data was copied")
# Update files (section 24): the version and the public key are installed, the updater is runnable.
ok cmp $H/VERSION $RT/app/VERSION
ok cmp $H/update-key.pub $RT/app/update-key.pub
eq "$(mode $H/VERSION) $(mode $H/update-key.pub) $(mode $H/bin/apply-update.sh)" "600 600 700" "VERSION, key and updater modes"
hasnt "$out" "Update files won't work"
perms=$(perm_errors $H); [[ -z $perms ]] || ERRS+=("${(f)perms}")
eq "$(grep '^CLAUDE_BIN=' $H/config)" "CLAUDE_BIN=\"$FB/claude\"" "config CLAUDE_BIN"
eq "$(grep -v '^CLAUDE_BIN=' $H/config)" "$(grep -v '^CLAUDE_BIN=' $H/config.default)" "config other lines"
has "$out" "[1/10] Checking this Mac... ok"
has "$out" "[3/10] Checking Claude Code is signed in... signed in"
has "$out" "file://${H// /%20}/dashboard/index.html"
has "$out" "If the app won't open, this address shows the page in a browser: file://"
no_dash "$out"
# Dock app (section 23): copied to BRIEFING_APPS_DIR (created, it didn't exist), Dock left alone
DA="$U/Applications/Briefing Dashboard.app"
ok cmp "$DA/Contents/MacOS/BriefingDashboard" "$FAKE_APP/Contents/MacOS/BriefingDashboard"
ok codesign --verify --strict $DA
has "$out" "[7/10] Adding Briefing Dashboard to your Dock... copied, Dock skipped"
has "$out" "Briefing Dashboard is in ~/Applications. Double-click it there to see your page."
has "$out" "[10/10] Opening Briefing Dashboard... skipped"
[[ ! -e $CALLS/killall.log && ! -e $TMPROOT/dock-unused ]] || ERRS+=("Dock touched despite BRIEFING_SKIP_DOCK=1")
leftover=($U/Applications/.briefing-app.*(DN))
(( ${#leftover} == 0 )) || ERRS+=("left-over staging folder in Applications")
eq "$(cat $CALLS/claude.log)" "auth status" "claude calls"
[[ ! -e $CALLS/launchctl.log && ! -e $U/Library/LaunchAgents ]] || ERRS+=("schedule touched despite --no-launchd")
[[ ! -e $CALLS/refresh.log ]] || ERRS+=("refresh ran despite --no-first-run")
# helper app
P="$APP/Contents/Info.plist"
eq "$(plx $P CFBundleIdentifier)" com.briefingdashboard.helper "CFBundleIdentifier"
eq "$(plx $P LSUIElement)" true "LSUIElement"
has "$(plx $P NSAppleEventsUsageDescription)" "read Outlook" "automation permission explanation"
eq "$(plx $P CFBundleURLTypes.0.CFBundleURLSchemes.0)" briefingdash "URL scheme"
eq "$(plx $P CFBundleURLTypes.0.CFBundleURLSchemes)" 1 "URL scheme count"
ok codesign --verify "$APP"
[[ -x "$APP/Contents/MacOS/applet" ]] || ERRS+=("applet is not executable")
eq "$(cat $CALLS/lsregister.log 2>/dev/null)" "-f|$APP" "lsregister call (fake)"
finish

# ---------------------------------------------------------------- helper app logic

SCPT="$APP/Contents/Resources/Scripts/main.scpt"
cat > $TMPROOT/parse.applescript <<'EOF'
on run argv
	set s to load script POSIX file (item 1 of argv)
	set out to {}
	repeat with i from 2 to count of argv
		set r to missing value
		try
			tell s to set r to parseRequest(item i of argv)
		on error e
			set r to "error"
		end try
		if r is missing value then
			set end of out to "none"
		else if class of r is list then
			set AppleScript's text item delimiters to " "
			set end of out to (r as text)
			set AppleScript's text item delimiters to ""
		else
			set end of out to r
		end if
	end repeat
	set AppleScript's text item delimiters to linefeed
	return out as text
end run
EOF
TOK=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
begin "helper acts only on briefingdash://accept|edit|dismiss?t=<token>&id=s_[a-z0-9]+"
typeset -a urls want
urls=(
  'briefingdash://accept?t=@T@&id=s_abc123' 'briefingdash://edit?t=@T@&id=s_x9' 'briefingdash://dismiss?t=@T@&id=s_k' 'briefingdash://edit/?t=@T@&id=s_x9'
  'BRIEFINGDASH://accept?t=@T@&id=s_abc' 'briefingdash://Accept?t=@T@&id=s_abc' 'briefingdash://accept?t=@T@&id=S_abc' 'briefingdash://accept?t=@T@&id=s_ABC'
  'briefingdash://accept?t=@T@&id=s_abc&x=1' "briefingdash://accept?t=@T@&id=s_a'b" 'briefingdash://accept?t=@T@&id=s_' 'briefingdash://run?t=@T@&id=s_abc'
  'briefingdash://accept?t=@T@&id=s_ab c' $'briefingdash://accept?t=@T@&id=s_\xef\xbd\x81bc' $'briefingdash://accept?t=@T@&id=s_\xc3\xa9' $'briefingdash://accept?t=@T@&id=s_a\xf0\x9f\x98\x80'
  'briefingdash://accept' 'briefingdash://' 'http://accept?t=@T@&id=s_abc' 'briefingdash://accept?t=@T@&ID=s_abc' 'briefingdash://accept?t=@T@&id=s_abc;touch'
  'briefingdash://accept??t=@T@&id=s_abc' 'briefingdash:///?t=@T@&id=s_abc' 'briefingdash://acceptx?t=@T@&id=s_abc' 'briefingdash://accept?t=@T@&id=s_abc%0a'
  "briefingdash://accept?t=@T@&id=s_$(printf 'a%.0s' {1..70})"
)
want=(
  'accept s_abc123 @T@' 'edit s_x9 @T@' 'dismiss s_k @T@' 'edit s_x9 @T@'
  none none none none none none none none none none none none none none none none none none none none none none
)
urls=("${(@)urls//@T@/$TOK}"); want=("${(@)want//@T@/$TOK}")
got=("${(@f)$(osascript $TMPROOT/parse.applescript $SCPT "${urls[@]}" 2>&1)}")
eq ${#got} ${#urls} "result count"
for (( i = 1; i <= ${#urls}; i++ )); do eq "${got[i]}" "${want[i]}" "parseRequest(${urls[i]})"; done
finish

begin "helper acts only on exact briefingdash://source?t=<token>&name=<four names>&on=0|1 (contract sections 15 and 16)"
urls=(
  'briefingdash://source?t=@T@&name=gmail&on=0' 'briefingdash://source?t=@T@&name=google_calendar&on=1'
  'briefingdash://source?t=@T@&name=outlook_mail&on=0' 'briefingdash://source?t=@T@&name=outlook_calendar&on=1'
  'briefingdash://source?t=@T@&name=slack&on=0' 'briefingdash://source?t=@T@&name=slack&on=1'
  'briefingdash://source/?t=@T@&name=gmail&on=1'
  'briefingdash://source?t=@T@&name=teams&on=0' 'briefingdash://source?t=@T@&name=calendar&on=0' 'briefingdash://source?t=@T@&name=gmail2&on=0'
  'briefingdash://source?t=@T@&name=gmail&on=2' 'briefingdash://source?t=@T@&name=gmail&on=01' 'briefingdash://source?t=@T@&name=gmail&on=' 'briefingdash://source?t=@T@&name=gmail&on=true'
  'briefingdash://source?t=@T@&name=gmail&on=0&x=1' 'briefingdash://source?t=@T@&name=gmail&x=1&on=0' 'briefingdash://source?t=@T@&on=0&name=gmail'
  'briefingdash://source?t=@T@&name=gmail&on=0&on=1' 'briefingdash://source?t=@T@&name=gmail&on=0#x'
  'briefingdash://source?t=@T@&name=Gmail&on=0' 'briefingdash://source?t=@T@&name=GMAIL&on=0' 'briefingdash://Source?t=@T@&name=gmail&on=0'
  'briefingdash://source?t=@T@&Name=gmail&on=0' 'briefingdash://source?t=@T@&name=gmail&ON=0' 'BRIEFINGDASH://source?t=@T@&name=gmail&on=0'
  'briefingdash://source?t=@T@&name=gmail' 'briefingdash://source?t=@T@&name=gmail&' 'briefingdash://source?t=@T@&name=&on=0' 'briefingdash://source'
  'briefingdash://source?t=@T@&name=gmail%26on=0' 'briefingdash://source?t=@T@&name=gmail&on=0;touch' "briefingdash://source?t=@T@&name=gmail'&on=0"
  'briefingdash://source?t=@T@&name=gmail &on=0' 'briefingdash://source??t=@T@&name=gmail&on=0' 'briefingdash://source?t=@T@&id=s_abc'
  $'briefingdash://source?t=@T@&name=gmail\xef\xbc\x86on=0' $'briefingdash://source?t=@T@&name=gmail&on=\xef\xbc\x90' $'briefingdash://source?t=@T@&name=gm\xc3\xa1il&on=0'
  'briefingdash://accept?t=@T@&name=gmail&on=0'
  'briefingdash://source?t=@T@&name=Slack&on=0' 'briefingdash://source?t=@T@&name=slack2&on=0' 'briefingdash://source?t=@T@&name=slack_dm&on=0'
)
want=(
  'source gmail 0 @T@' 'source google_calendar 1 @T@' 'source outlook_mail 0 @T@' 'source outlook_calendar 1 @T@' 'source slack 0 @T@' 'source slack 1 @T@' 'source gmail 1 @T@'
  none none none none none none none none none none none none none none none none none none none none none none
  none none none none none none none none none none none none none
)
urls=("${(@)urls//@T@/$TOK}"); want=("${(@)want//@T@/$TOK}")
got=("${(@f)$(osascript $TMPROOT/parse.applescript $SCPT "${urls[@]}" 2>&1)}")
eq ${#got} ${#urls} "result count"
eq ${#want} ${#urls} "expected count"
for (( i = 1; i <= ${#urls}; i++ )); do eq "${got[i]}" "${want[i]}" "parseRequest(${urls[i]})"; done
finish

begin "helper rejects a missing, wrong, misplaced, short, long or uppercase token for every action (section 16)"
BAD1=${TOK:0:63}                       # 63 characters
BAD2=${TOK}0                           # 65 characters
BAD3=${(U)TOK}                         # uppercase
BAD4=${TOK:0:63}g                      # not hex
urls=(
  "briefingdash://accept?id=s_abc123" "briefingdash://accept?t=&id=s_abc123" "briefingdash://accept?t=$BAD1&id=s_abc123"
  "briefingdash://accept?t=$BAD2&id=s_abc123" "briefingdash://accept?t=$BAD3&id=s_abc123" "briefingdash://accept?t=$BAD4&id=s_abc123"
  "briefingdash://accept?id=s_abc123&t=$TOK" "briefingdash://accept?T=$TOK&id=s_abc123" "briefingdash://accept?t=$TOK&t=$TOK&id=s_abc123"
  "briefingdash://accept?t=$TOK id=s_abc123" "briefingdash://accept?t=$TOK" "briefingdash://accept?t=$TOK&"
  "briefingdash://edit?id=s_x9" "briefingdash://dismiss?id=s_k" "briefingdash://dismiss?t=$BAD3&id=s_k"
  "briefingdash://source?name=gmail&on=0" "briefingdash://source?name=gmail&on=0&t=$TOK" "briefingdash://source?t=$BAD3&name=gmail&on=0"
  "briefingdash://source?t=$BAD1&name=gmail&on=0"
  "briefingdash://change?d=%7B%7D" "briefingdash://change?t=$BAD3&d=%7B%7D" "briefingdash://change?t=$BAD1&d=%7B%7D"
  "briefingdash://change?d=%7B%7D&t=$TOK" "briefingdash://change?t=$TOK" "briefingdash://change?t=$TOK&d=" "briefingdash://change?t=$TOK&x=%7B%7D"
)
got=("${(@f)$(osascript $TMPROOT/parse.applescript $SCPT "${urls[@]}" 2>&1)}")
eq ${#got} ${#urls} "result count"
for (( i = 1; i <= ${#urls}; i++ )); do eq "${got[i]}" none "parseRequest(${urls[i]})"; done
finish

begin "helper acts only on briefingdash://change?t=<token>&d=<text>, at most 16000 characters in all (section 16)"
D='%7B%22op%22%3A%22remove_item%22%2C%22id%22%3A%22i_abc%22%7D'
LONGD=$(printf 'a%.0s' {1..5000})
TOOLONG=$(printf 'a%.0s' {1..16000})
urls=(
  "briefingdash://change?t=$TOK&d=$D" "briefingdash://change/?t=$TOK&d=$D" "briefingdash://change?t=$TOK&d=$LONGD"
  "briefingdash://change?t=$TOK&d=$TOOLONG" "briefingdash://Change?t=$TOK&d=$D" "briefingdash://change?t=$TOK&D=$D"
  "BRIEFINGDASH://change?t=$TOK&d=$D" "briefingdash://changes?t=$TOK&d=$D"
)
want=("change $D $TOK" "change $D $TOK" "change $LONGD $TOK" none none none none none)
got=("${(@f)$(osascript $TMPROOT/parse.applescript $SCPT "${urls[@]}" 2>&1)}")
eq ${#got} ${#urls} "result count"
for (( i = 1; i <= ${#urls}; i++ )); do eq "${got[i]}" "${want[i]}" "parseRequest(${urls[i][1,90]})"; done
finish

begin "helper accepts refresh only with the exact action and one valid token"
urls=(
  "briefingdash://refresh?t=$TOK" "briefingdash://refresh/?t=$TOK"
  "briefingdash://Refresh?t=$TOK" "briefingdash://refresh?t=${TOK:0:63}" "briefingdash://refresh?t=${(U)TOK}"
  "briefingdash://refresh?t=$TOK&arg=--scheduled" "briefingdash://refresh?t=$TOK#fragment"
)
got=("${(@f)$(osascript $TMPROOT/parse.applescript $SCPT "${urls[@]}" 2>&1)}")
eq "${(j:|:)got}" "refresh $TOK|refresh $TOK|none|none|none|none|none" "parsed requests"
finish

# Home path full of shell metacharacters: every value must arrive intact and nothing may run.
cat > $TMPROOT/commands.applescript <<'EOF'
on run argv
	set s to load script POSIX file (item 1 of argv)
	set homeDir to item 2 of argv
	tell s to set c1 to skillsCommand(homeDir, "accept", "s_abc1")
	do shell script c1
	tell s to set c2 to reviseCommand(homeDir, "s_abc1", item 3 of argv)
	do shell script c2
	tell s to doRefresh(homeDir)
	tell s to writeUtf8(item 4 of argv, item 5 of argv)
	tell s to set t to trimText(item 6 of argv)
	return t
end run
EOF
begin "helper passes paths and ids to the shell only through quoted form"
QH="$TMPROOT/q h it's \"x\" \$(touch PWNED1) \`touch PWNED2\`; touch PWNED3 & y"
mkdir -p "$QH/lib" "$QH/bin" "$QH/logs" "$QH/data"
cat > "$QH/lib/skills.js" <<'EOF'
function run(argv) {
  var s = $.NSString.alloc.initWithUTF8String(argv.join('\n'));
  s.writeToFileAtomicallyEncodingError(argv[1] + '/skills-args.txt', true, 4, null);
  return '';
}
EOF
cat > "$QH/bin/revise-skill.sh" <<'EOF'
#!/bin/zsh
print -rl -- "$BRIEFING_HOME" "$1" "$2" > "$BRIEFING_HOME/revise-args.txt"
EOF
cat > "$QH/bin/refresh.sh" <<'EOF'
#!/bin/zsh
print -rl -- "$BRIEFING_HOME" "$@" > "$BRIEFING_HOME/refresh-args.txt"
EOF
ARABIC='اعتماد الخطة "quoted" $(x)'
trimmed=$(cd $TMPROOT && osascript $TMPROOT/commands.applescript $SCPT "$QH" "$QH/data/.feedback.test" "$QH/data/fb.txt" "$ARABIC" $'  \n hello there \t\n' 2>&1)
for (( i = 0; i < 50; i++ )); do [[ -f "$QH/revise-args.txt" && -f "$QH/refresh-args.txt" ]] && break; sleep 0.1; done
eq "$(cat "$QH/skills-args.txt" 2>/dev/null)" "accept"$'\n'"$QH"$'\n'"s_abc1" "skills.js args"
eq "$(cat "$QH/revise-args.txt" 2>/dev/null)" "$QH"$'\n'"s_abc1"$'\n'"$QH/data/.feedback.test" "revise-skill.sh args"
eq "$(cat "$QH/refresh-args.txt" 2>/dev/null)" "$QH"$'\n'"--now"$'\n'"--verbose" "refresh.sh args"
eq "$(mode "$QH/logs/helper.log")" 600 "helper.log mode"
eq "$(cat "$QH/data/fb.txt" 2>/dev/null)" "$ARABIC" "feedback text written as UTF-8"
eq "$trimmed" "hello there" "trimText"
pwned=($TMPROOT/**/PWNED*(DN) /PWNED*(N))
(( ${#pwned} == 0 )) || ERRS+=("shell injection ran: ${pwned[*]}")
finish

cat > $TMPROOT/skills.applescript <<'EOF'
on run argv
	set s to load script POSIX file (item 1 of argv)
	set homeDir to item 2 of argv
	tell s to set t to skillTitle(homeDir, "s_wbu")
	tell s to set u to skillTitle(homeDir, "s_nope")
	if u is missing value then set u to "missing"
	tell s to set c to skillsCommand(homeDir, "accept", "s_wbu")
	set p to do shell script c
	return t & linefeed & u & linefeed & p
end run
EOF
if (( ${STUBBED[(Ie)lib/skills.js]} == 0 )); then
  begin "helper commands drive the real skills.js: Arabic title, unknown id, accept into a temp SKILLS_DIR"
  IH="$TMPROOT/Application Support/Integ"
  inst --home $IH $QUIET >/dev/null 2>&1 || ERRS+=("setup install failed")
  print -r -- "SKILLS_DIR=\"$TMPROOT/skills-int\"" >> $IH/config
  TITLE='تحديث المجلس الأسبوعي "weekly"'
  cat > $IH/data/store.json <<'EOF'
{"schema_version":1,"skills":{"last_learn_at":null,"last_learn_ok":null,"proposals":[{"id":"s_wbu","name":"weekly-board-update","title":"تحديث المجلس الأسبوعي \"weekly\"","noticed":"n","frequency":"f","occurrences":2,"learned":["a"],"steps":["b"],"needs_from_you":[],"skill_description":"Use when he asks for the weekly board update.","skill_body":"## Steps\n1. Draft it.","evidence":[],"state":"pending","version":1,"feedback":[],"message":null,"proposed_at":"2026-11-08T13:05:00+03:00","updated_at":"2026-11-08T13:05:00+03:00","accepted_at":null,"installed_path":null}]}}
EOF
  got=("${(@f)$(run_env osascript $TMPROOT/skills.applescript "$H/helper/Briefing Helper.app/Contents/Resources/Scripts/main.scpt" $IH 2>&1)}")
  eq "${got[1]}" "$TITLE" "title through do shell script"
  eq "${got[2]}" missing "unknown id"
  eq "${got[3]}" "$TMPROOT/skills-int/weekly-board-update" "accept output"
  [[ -f $TMPROOT/skills-int/weekly-board-update/SKILL.md ]] || ERRS+=("SKILL.md not written")
  eq "$(cat $TMPROOT/skills-int/weekly-board-update/.briefing-dashboard 2>/dev/null)" s_wbu "marker"
  [[ ! -e $U/.claude/skills/weekly-board-update ]] || ERRS+=("wrote into the default skills folder")
  finish
else
  skip "helper commands with the real skills.js" "app/lib/skills.js isn't in the repo yet (T4)"
fi

ISO_NOW='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$'
cat > $TMPROOT/source.applescript <<'EOF'
on run argv
	set s to load script POSIX file (item 1 of argv)
	tell s to set c to sourceCommand(item 2 of argv, item 3 of argv, item 4 of argv)
	do shell script c
	tell s to set l to sourceLabel(item 3 of argv)
	return l
end run
EOF
begin "helper source command passes the home, source and switch only through quoted form; NOW is +HH:MM"
cat > "$QH/lib/store.js" <<'EOF'
function run(argv) {
  var s = $.NSString.alloc.initWithUTF8String(argv.join('\n'));
  s.writeToFileAtomicallyEncodingError(argv[1] + '/store-args.txt', true, 4, null);
  return '';
}
EOF
label=$(cd $TMPROOT && osascript $TMPROOT/source.applescript $SCPT "$QH" outlook_calendar off 2>&1)
eq "$label" "Outlook calendar" "sourceLabel"
args=("${(@f)$(cat "$QH/store-args.txt" 2>/dev/null)}")
eq "${(j:|:)args[1,4]}" "set-source|$QH|outlook_calendar|off" "store.js args"
[[ ${args[5]} =~ $ISO_NOW ]] || ERRS+=("NOW is not local ISO with +HH:MM: [${args[5]}]")
eq ${#args} 5 "argument count"
pwned=($TMPROOT/**/PWNED*(DN) /PWNED*(N))
(( ${#pwned} == 0 )) || ERRS+=("shell injection ran: ${pwned[*]}")
finish

begin "helper source command drives the real store.js: settings.json and both data.js copies in an installed home"
SH="$TMPROOT/Application Support/Switch"
inst --home $SH $QUIET >/dev/null 2>&1 || ERRS+=("setup install failed")
eq "$(run_env osascript $TMPROOT/source.applescript $SCPT $SH gmail off 2>&1)" "Gmail" "turn off"
jq -e '. == {"sources":{"gmail":false,"google_calendar":true,"outlook_mail":true,"outlook_calendar":true,"slack":true}}' $SH/data/settings.json >/dev/null 2>&1 || ERRS+=("settings.json after off")
jq -e '.status.sources.gmail | .state == "off" and .detail == "Turned off on the page"' $SH/data/store.json >/dev/null 2>&1 || ERRS+=("store.json gmail not off")
now=$(jq -r '.status.sources.gmail.checked_at' $SH/data/store.json 2>/dev/null)
[[ $now =~ $ISO_NOW ]] || ERRS+=("checked_at is not local ISO: [$now]")
cmp -s $SH/data/data.js $SH/dashboard/data.js || ERRS+=("dashboard/data.js differs from data/data.js")
grep -q '"state": "off"' $SH/dashboard/data.js || ERRS+=("dashboard/data.js does not show off")
eq "$(run_env osascript $TMPROOT/source.applescript $SCPT $SH gmail on 2>&1)" "Gmail" "turn on"
jq -e '.sources.gmail == true' $SH/data/settings.json >/dev/null 2>&1 || ERRS+=("settings.json after on")
jq -e '.status.sources.gmail | .state == "unknown" and .detail == "Turned on. The next update reads it."' $SH/data/store.json >/dev/null 2>&1 || ERRS+=("store.json gmail not back on")
perms=$(perm_errors $SH); [[ -z $perms ]] || ERRS+=("${(f)perms}")
finish

cat > $TMPROOT/token.applescript <<'EOF'
on run argv
	set s to load script POSIX file (item 1 of argv)
	tell s to set ok to tokenMatches(item 2 of argv, item 3 of argv)
	return ok as text
end run
EOF
begin "helper compares the token with data/page-token exactly; a missing or malformed file never matches (section 16)"
TH="$TMPROOT/Application Support/Token"
mkdir -p "$TH/data"
eq "$(osascript $TMPROOT/token.applescript $SCPT $TH $TOK 2>&1)" false "no page-token file"
print -rn -- $TOK > "$TH/data/page-token"
eq "$(osascript $TMPROOT/token.applescript $SCPT $TH $TOK 2>&1)" true "right token"
eq "$(osascript $TMPROOT/token.applescript $SCPT $TH ${TOK:0:63}e 2>&1)" false "one character different"
eq "$(osascript $TMPROOT/token.applescript $SCPT $TH ${(U)TOK} 2>&1)" false "uppercase"
print -r -- $TOK > "$TH/data/page-token"
eq "$(osascript $TMPROOT/token.applescript $SCPT $TH $TOK 2>&1)" true "trailing newline in the file"
print -rn -- ${(U)TOK} > "$TH/data/page-token"
eq "$(osascript $TMPROOT/token.applescript $SCPT $TH ${(U)TOK} 2>&1)" false "uppercase file"
print -rn -- ${TOK:0:40} > "$TH/data/page-token"
eq "$(osascript $TMPROOT/token.applescript $SCPT $TH ${TOK:0:40} 2>&1)" false "short file"
finish

cat > $TMPROOT/change.applescript <<'EOF'
on run argv
	set s to load script POSIX file (item 1 of argv)
	tell s to set c to changeCommand(item 2 of argv, item 3 of argv, item 4 of argv)
	set p to ""
	try
		set out to do shell script c
		set p to out
	on error errMsg
		set out to "ERR:" & errMsg
		tell s to set p to changeProblem(errMsg)
	end try
	return out & linefeed & p
end run
EOF
begin "helper change command passes home, file and NOW only through quoted form; NOW is +HH:MM"
cat > "$QH/lib/store.js" <<'EOF'
function run(argv) {
  var s = $.NSString.alloc.initWithUTF8String(argv.join('\n'));
  s.writeToFileAtomicallyEncodingError(argv[1] + '/store-args.txt', true, 4, null);
  return '';
}
EOF
print -rn -- > "$QH/store-args.txt"
(cd $TMPROOT && osascript $TMPROOT/change.applescript $SCPT "$QH" change-preview "$QH/data/.change.x y" >/dev/null 2>&1)
args=("${(@f)$(cat "$QH/store-args.txt" 2>/dev/null)}")
eq "${(j:|:)args[1,3]}" "change-preview|$QH|$QH/data/.change.x y" "store.js args"
[[ ${args[4]} =~ $ISO_NOW ]] || ERRS+=("NOW is not local ISO with +HH:MM: [${args[4]}]")
eq ${#args} 4 "argument count"
pwned=($TMPROOT/**/PWNED*(DN) /PWNED*(N))
(( ${#pwned} == 0 )) || ERRS+=("shell injection ran: ${pwned[*]}")
finish

begin "helper change command drives the real store.js: preview text, save, and a plain reason when refused"
CH="$TMPROOT/Application Support/Change"
inst --home $CH $QUIET >/dev/null 2>&1 || ERRS+=("setup install failed")
cp $ROOT/tests/fixtures/edit-store.json $CH/data/store.json
CF=$CH/data/.change.test
print -rn -- '%7B%22op%22%3A%22remove_item%22%2C%22id%22%3A%22i_edit01%22%7D' > $CF; chmod 600 $CF
got=("${(@f)$(run_env osascript $TMPROOT/change.applescript $SCPT $CH change-preview $CF 2>&1)}")
eq "${got[1]}" 'Remove "Approve vendor shortlist" from your page?' "preview"
eq "${got[2]}" 'Remove "Approve vendor shortlist" from your page?' "changeProblem leaves a normal line alone"
eq "$(jq -r '.edit_seq' $CH/data/store.json)" 0 "preview changes nothing"
got=("${(@f)$(run_env osascript $TMPROOT/change.applescript $SCPT $CH change $CF 2>&1)}")
eq "$(jq -r '[.edit_seq, (.items[] | select(.id == "i_edit01") | .status)] | join(" ")' $CH/data/store.json)" "1 removed" "saved"
cmp -s $CH/data/data.js $CH/dashboard/data.js || ERRS+=("dashboard/data.js differs from data/data.js")
grep -q '"page_token"' $CH/dashboard/data.js || ERRS+=("data.js has no page_token")
print -rn -- '%7B%22op%22%3A%22remove_item%22%2C%22id%22%3A%22i_nope%22%7D' > $CF; chmod 600 $CF
got=("${(@f)$(run_env osascript $TMPROOT/change.applescript $SCPT $CH change-preview $CF 2>&1)}")
[[ ${got[1]} == ERR:* ]] || ERRS+=("a refused change did not raise an error: [${got[1]}]")
eq "${got[-1]}" "That item is not on your page any more." "refusal reason shown to him"
perms=$(perm_errors $CH); [[ -z $perms ]] || ERRS+=("${(f)perms}")
finish

# ---------------------------------------------------------------- reply drafts (section 28)

cat > $TMPROOT/draft.applescript <<'EOF'
on run argv
	set s to load script POSIX file (item 1 of argv)
	set out to {}
	repeat with i from 2 to count of argv
		set r to missing value
		try
			tell s to set r to draftMarker(item i of argv)
		on error e
			set r to "error"
		end try
		if r is missing value then set r to "none"
		set end of out to r
	end repeat
	set AppleScript's text item delimiters to linefeed
	return out as text
end run
EOF
begin "helper starts a draft only for a line draft:<item id> in what store.js printed (i_ or u_, lowercase letters and digits)"
typeset -a outs
outs=(
  'draft:i_abc123' $'draft:u_k3j9x2m1q8z7\r\n' $'warning: something\ndraft:i_x1\n' $'  draft:i_x1  ' $'draft:i_a1\ndraft:i_b2'
  'draft:../x' 'draft:i_ABC' 'draft:s_abc' 'draft:i_' 'draft:i_a b' 'draft:' 'draft' '' 'xdraft:i_abc' 'draft: i_abc' 'DRAFT:i_abc'
  "draft:i_a'b" 'draft:i_a;touch' 'draft:i_$(x)' $'draft:i_a\xc3\xa9' $'draft:i_\xef\xbd\x81bc' "draft:i_$(printf 'a%.0s' {1..41})"
  $'Saved.\nstore.js: warning: x' 'draft:i_abc draft:i_def'
)
got=("${(@f)$(osascript $TMPROOT/draft.applescript $SCPT "${outs[@]}" 2>&1)}")
eq ${#got} ${#outs} "result count"
want=(i_abc123 u_k3j9x2m1q8z7 i_x1 i_x1 i_a1 none none none none none none none none none none none none none none none none none none none none)
for (( i = 1; i <= ${#outs}; i++ )); do eq "${got[i]}" "${want[i]}" "draftMarker(${outs[i]})"; done
finish

cat > $TMPROOT/draftcmd.applescript <<'EOF'
on run argv
	set s to load script POSIX file (item 1 of argv)
	tell s to set c to draftCommand(item 2 of argv, item 3 of argv)
	do shell script c
	return c
end run
EOF
begin "helper draft command passes home and item id only through quoted form, in the background, with a private log"
QH="$TMPROOT/d h it's \"x\" \$(touch PWNED1) \`touch PWNED2\`; touch PWNED3 & y"
mkdir -p "$QH/bin" "$QH/logs" "$QH/data"
cat > "$QH/bin/draft-reply.sh" <<'EOF'
#!/bin/zsh
print -rl -- "$BRIEFING_HOME" "$1" "$2" "$#" > "$BRIEFING_HOME/draft-args.txt"
print -r -- "noise from the script"
EOF
cmd=$(cd $TMPROOT && osascript $TMPROOT/draftcmd.applescript $SCPT "$QH" "u_k3j9x2m1q8z7" 2>&1)
for (( i = 0; i < 50; i++ )); do [[ -f "$QH/draft-args.txt" ]] && break; sleep 0.1; done
eq "$(cat "$QH/draft-args.txt" 2>/dev/null)" "$QH"$'\n'"$QH"$'\n'"u_k3j9x2m1q8z7"$'\n'"2" "draft-reply.sh args (env, HOME, ITEM_ID, count)"
eq "$(mode "$QH/logs/helper.log")" 600 "helper.log mode"
for (( i = 0; i < 30; i++ )); do grep -q "noise from the script" "$QH/logs/helper.log" 2>/dev/null && break; sleep 0.1; done
has "$(cat "$QH/logs/helper.log" 2>/dev/null)" "noise from the script" "script output goes to the log"
has "$cmd" "/usr/bin/nohup /bin/zsh" "started with nohup in the background"
has "$cmd" "</dev/null" "stdin closed"
pwned=($TMPROOT/**/PWNED*(DN) /PWNED*(N))
(( ${#pwned} == 0 )) || ERRS+=("shell injection ran: ${pwned[*]}")
finish

begin "a saved draft_request: store.js prints draft:<id>, the helper's change command returns it, and the page data says drafting"
DH="$TMPROOT/Application Support/Drafts"
inst --home $DH $QUIET >/dev/null 2>&1 || ERRS+=("setup install failed")
cp $ROOT/tests/fixtures/drafts/store-drafts.json $DH/data/store.json
DF=$DH/data/.change.test
print -rn -- "$(jq -rn --arg j '{"op":"draft_request","id":"i_drauto","instruction":"Be warm"}' '$j|@uri')" > $DF; chmod 600 $DF
got=("${(@f)$(run_env osascript $TMPROOT/change.applescript $SCPT $DH change-preview $DF 2>&1)}")
eq "${got[1]}" 'Ask Claude to write a reply for "Item with an auto draft"?' "preview"
eq "$(jq -r '.items[] | select(.id == "i_drauto") | .reply_draft.state' $DH/data/store.json)" ready "preview changes nothing"
got=("${(@f)$(run_env osascript $TMPROOT/change.applescript $SCPT $DH change $DF 2>&1)}")
eq "${got[1]}" "draft:i_drauto" "what the change command returned"
eq "$(osascript $TMPROOT/draft.applescript $SCPT "${got[1]}" 2>&1)" i_drauto "the helper reads it"
eq "$(jq -r '.items[] | select(.id == "i_drauto") | .reply_draft.state + " " + .reply_draft.source' $DH/data/store.json)" "drafting asked" "state"
cmp -s $DH/data/data.js $DH/dashboard/data.js || ERRS+=("dashboard/data.js differs from data/data.js")
grep -q '"draft_memory"' $DH/dashboard/data.js || ERRS+=("data.js has no draft_memory")
eq "$(mode $DH/data/.draft-i_drauto.json)" 600 "request file mode"
print -rn -- "$(jq -rn --arg j '{"op":"draft_request","id":"i_drauto"}' '$j|@uri')" > $DF; chmod 600 $DF
got=("${(@f)$(run_env osascript $TMPROOT/change.applescript $SCPT $DH change $DF 2>&1)}")
[[ ${got[1]} == ERR:* ]] || ERRS+=("a second request while drafting did not raise an error: [${got[1]}]")
eq "${got[-1]}" "Claude is already writing a reply for this item." "refusal reason shown to him"
perms=$(perm_errors $DH); [[ -z $perms ]] || ERRS+=("${(f)perms}")
finish

begin "an installed home carries draft-reply.sh, the draft prompt and its schema with the right modes"
DI="$TMPROOT/Application Support/DraftFiles"
inst --home $DI $QUIET >/dev/null 2>&1 || ERRS+=("setup install failed")
eq "$(mode $DI/bin/draft-reply.sh)" 700 "draft-reply.sh"
eq "$(mode $DI/prompt/draft.md)" 600 "draft.md"
eq "$(mode $DI/prompt/draft.schema.json)" 600 "draft.schema.json"
ok zsh -n $DI/bin/draft-reply.sh
perms=$(perm_errors $DI); [[ -z $perms ]] || ERRS+=("${(f)perms}")
finish

# ---------------------------------------------------------------- reinstall

begin "reinstall keeps an edited config, data/ and logs/, restores app files"
cat >> $H/config <<'EOF'
# my own note
MODEL="opus"
REFRESH_HOURS="8, 12 16 16 25 x"
EOF
cp $H/config $TMPROOT/config.edited
print -r -- '{"keep":true}' > $H/data/store.json
print -r -- 'old run' > $H/logs/run-20261109-090000.jsonl
print -r -- 'junk' >> $H/lib/store.js
print -r -- 'stale' > $H/lib/stale.js
out=$(inst --home $H --no-probe --no-launchd --no-first-run --no-open 2>&1); code=$?
eq $code 0 "exit code"
ok cmp $H/config $TMPROOT/config.edited
eq "$(cat $H/data/store.json)" '{"keep":true}' "data/store.json"
eq "$(cat $H/logs/run-20261109-090000.jsonl)" 'old run' "logs/run log"
ok cmp $H/lib/store.js $RT/app/lib/store.js
[[ ! -e $H/lib/stale.js ]] || ERRS+=("stale lib file survived")
leftover=($H/*.new(DN))
(( ${#leftover} == 0 )) || ERRS+=("left-over .new folders")
perms=$(perm_errors $H); [[ -z $perms ]] || ERRS+=("${(f)perms}")
[[ -x "$APP/Contents/MacOS/applet" ]] || ERRS+=("helper app missing after reinstall")
has "$out" "Scheduling updates at 08:00, 12:00, 16:00... skipped"
no_dash "$out"
finish

begin "reinstall repairs a CLAUDE_BIN that no longer exists and keeps the other lines"
sed -i '' 's|^CLAUDE_BIN=.*|CLAUDE_BIN="/nowhere/claude"|' $H/config
out=$(inst --home $H $QUIET 2>&1); code=$?
eq $code 0 "exit code"
eq "$(grep '^CLAUDE_BIN=' $H/config)" "CLAUDE_BIN=\"$FB/claude\"" "config CLAUDE_BIN"
eq "$(grep -v '^CLAUDE_BIN=' $H/config)" "$(grep -v '^CLAUDE_BIN=' $TMPROOT/config.edited)" "other config lines"
eq "$(mode $H/config)" 600 "config mode"
finish

# ---------------------------------------------------------------- LaunchAgent

begin "--print-plist builds a valid LaunchAgent that fires every hour (the times are checked by refresh.sh), without loading it"
inst --home $H --print-plist > $TMPROOT/agent.plist 2>&1; code=$?
eq $code 0 "exit code"
ok plutil -lint $TMPROOT/agent.plist
A=$TMPROOT/agent.plist
eq "$(plx $A Label)" $LABEL "Label"
eq "$(plx $A ProgramArguments.0)" /bin/zsh "ProgramArguments.0"
eq "$(plx $A ProgramArguments.1)" "$H/bin/refresh.sh" "ProgramArguments.1"
eq "$(plx $A ProgramArguments.2)" --scheduled "ProgramArguments.2"
eq "$(plx $A ProgramArguments)" 3 "ProgramArguments count"
eq "$(plx $A StartCalendarInterval)" 24 "StartCalendarInterval count"
eq "$(plx $A StartCalendarInterval.0.Hour) $(plx $A StartCalendarInterval.1.Hour) $(plx $A StartCalendarInterval.23.Hour)" "0 1 23" "hours"
eq "$(plx $A StartCalendarInterval.0.Minute)$(plx $A StartCalendarInterval.23.Minute)" "00" "minutes"
eq "$(plx $A EnvironmentVariables.BRIEFING_HOME)" "$H" "BRIEFING_HOME"
eq "$(plx $A EnvironmentVariables.PATH)" "$FB:/usr/bin:/bin:/usr/sbin:/sbin" "PATH (claude folder first)"
eq "$(plx $A EnvironmentVariables.LANG)" en_US.UTF-8 "LANG"
eq "$(plx $A StandardOutPath)" "$H/logs/launchd.log" "StandardOutPath"
eq "$(plx $A StandardErrorPath)" "$H/logs/launchd.log" "StandardErrorPath"
eq "$(plx $A LowPriorityIO)" true "LowPriorityIO"
[[ ! -e $CALLS/launchctl.log && ! -e $AGENT ]] || ERRS+=("--print-plist touched the schedule")
finish

begin "--print-plist escapes XML and also fires every hour for a new home"
XH="$TMPROOT/R&D <x>/Briefing"
inst --home $XH --print-plist > $TMPROOT/agent2.plist 2>&1
ok plutil -lint $TMPROOT/agent2.plist
eq "$(plx $TMPROOT/agent2.plist EnvironmentVariables.BRIEFING_HOME)" "$XH" "BRIEFING_HOME"
eq "$(plx $TMPROOT/agent2.plist StartCalendarInterval)" 24 "hour count"
eq "$(plx $TMPROOT/agent2.plist StartCalendarInterval.0.Hour) $(plx $TMPROOT/agent2.plist StartCalendarInterval.23.Hour)" "0 23" "first and last hour"
[[ ! -e $XH ]] || ERRS+=("--print-plist created the home")
finish

begin "schedule step writes the agent and calls launchctl bootout then bootstrap (fake launchctl)"
H2="$TMPROOT/Application Support/Sched"
out=$(inst --home $H2 --no-probe --no-helper --no-first-run --no-open 2>&1); code=$?
eq $code 0 "exit code"
ok plutil -lint $AGENT
eq "$(mode $AGENT)" 644 "agent plist mode"
eq "$(plx $AGENT ProgramArguments.1)" "$H2/bin/refresh.sh" "agent ProgramArguments.1"
eq "$(cat $CALLS/launchctl.log 2>/dev/null)" "bootout|gui/$UID_NOW/$LABEL"$'\n'"bootstrap|gui/$UID_NOW|$AGENT" "launchctl calls (fake)"
has "$out" "Scheduling updates at 07:00, 09:00, 11:00, 13:00, 15:00, 17:00, 19:00, 21:00... done"
[[ ! -e "$H2/helper/Briefing Helper.app" ]] || ERRS+=("helper built despite --no-helper")
finish

# ---------------------------------------------------------------- connector check (step 5)

probe_case() { # NAME DISCOVER_OUTPUT WANT_EXIT [DISCOVER_EXIT]
  begin "connector check: $1"
  local h="$TMPROOT/Application Support/Probe$RANDOM"
  out=$(FAKE_DISCOVER=$2 FAKE_DISCOVER_EXIT=${4:-0} inst --home $h --no-helper --no-launchd --no-first-run --no-open 2>&1); code=$?
  eq $code $3 "exit code"
  local c=$(grep -- '^-p ' $CALLS/claude.log 2>/dev/null)
  has "$c" "--model haiku" "probe claude call"
  has "$c" "--max-turns 2" "probe claude call"
  has "$c" "--allowedTools ToolSearch --disallowedTools" "probe claude call"; has "$c" "--permission-mode dontAsk" "probe claude call"
  has "$c" '"required":["ok"]' "probe claude call"
  hasnt "$c" "--fallback-model" "probe claude call"
  eq "$(cat $CALLS/claude-stdin.txt 2>/dev/null)" "Reply with ok true." "probe prompt"
  local logs=($h/logs/probe-*.jsonl(N))
  (( ${#logs} == 1 )) && eq "$(mode $logs[1])" 600 "probe log mode" || ERRS+=("expected one probe log")
  no_dash "$out"
}
probe_case "Gmail and Calendar connected, Microsoft 365 not: a note only" \
  $'gmail connected\ngoogle_calendar connected\nmicrosoft_365 needs-auth' 0
has "$out" "Gmail, Google Calendar connected"
has "$out" "Outlook isn't connected. That's fine: it joins automatically once Microsoft 365 is connected in Claude."
finish
probe_case "all three connected" $'gmail connected\ngoogle_calendar connected\nmicrosoft_365 connected' 0
has "$out" "Gmail, Google Calendar, Outlook connected"
hasnt "$out" "Outlook isn't connected"
finish
probe_case "Gmail, Calendar and Slack connected: Slack is listed" $'gmail connected\ngoogle_calendar connected\nmicrosoft_365 absent\nslack connected' 0
has "$out" "Gmail, Google Calendar, Slack connected"
finish
probe_case "Slack not connected: no Slack text, no failure" $'gmail connected\ngoogle_calendar connected\nmicrosoft_365 absent\nslack needs-auth' 0
hasnt "$out" "Slack"
has "$out" "Gmail, Google Calendar connected"
finish
probe_case "Slack alone never counts as a mail or calendar connection" $'gmail needs-auth\ngoogle_calendar needs-auth\nmicrosoft_365 absent\nslack connected' 1
hasnt "$out" "Slack connected"
finish
probe_case "Microsoft 365 alone covers mail and calendar" $'gmail needs-auth\ngoogle_calendar failed\nmicrosoft_365 connected' 0
has "$out" "Outlook connected"
finish
probe_case "Calendar missing stops with what to do" $'gmail connected\ngoogle_calendar needs-auth' 1
has "$out" "Problem: Connect Gmail and Google Calendar in Claude: Settings, then Connectors. For Outlook, connect Microsoft 365."
finish
probe_case "Gmail failed to connect: says to connect, hints at the internet" $'gmail failed\ngoogle_calendar connected\nmicrosoft_365 absent' 1
has "$out" "Problem: Connect Gmail and Google Calendar in Claude: Settings, then Connectors. For Outlook, connect Microsoft 365."
has "$out" "If they already show as connected there, Claude couldn't reach them just now"
finish
probe_case "no connector lines stops with what to do" '' 1
has "$out" "Problem: Claude Code couldn't finish a short test run"
has "$out" "Check the internet connection, then run this again."
finish
probe_case "run never started (discover prints unknown, exits 1) stops with what to do" \
  $'gmail unknown\ngoogle_calendar unknown\nmicrosoft_365 unknown' 1 1
has "$out" "Problem: Claude Code couldn't finish a short test run"
hasnt "$out" "Connect Gmail"
finish

if [[ -f $ROOT/app/lib/prep.js ]]; then
  RR=$TMPROOT/repo-real
  ditto $RT $RR
  cp $ROOT/app/lib/prep.js $RR/app/lib/prep.js
  INIT_OK='{"type":"system","subtype":"init","cwd":"/w","session_id":"t","tools":["ToolSearch","mcp__claude_ai_Gmail__search_threads","mcp__claude_ai_Google_Calendar__list_events"],"mcp_servers":[{"name":"claude.ai Gmail","status":"connected"},{"name":"claude.ai Google Calendar","status":"connected"},{"name":"claude.ai Microsoft 365","status":"needs-auth"}],"model":"claude-haiku-4-5","apiKeySource":"none"}'
  RESULT='{"type":"result","subtype":"success","is_error":false,"num_turns":1,"duration_ms":900,"structured_output":{"ok":true},"usage":{"output_tokens":5},"modelUsage":{"claude-haiku-4-5":{}}}'
  print -rl -- $INIT_OK $RESULT > $TMPROOT/probe-ok.jsonl
  print -rl -- ${INIT_OK/'"claude.ai Google Calendar","status":"connected"'/'"claude.ai Google Calendar","status":"needs-auth"'} $RESULT > $TMPROOT/probe-nocal.jsonl

  begin "connector check with the real prep.js discover: Gmail and Calendar ok, Outlook note"
  out=$(FAKE_PROBE_LOG=$TMPROOT/probe-ok.jsonl INSTALLER=$RR/install.sh inst --home "$TMPROOT/Application Support/Real1" --no-helper --no-launchd --no-first-run --no-open 2>&1); code=$?
  eq $code 0 "exit code"
  has "$out" "Gmail, Google Calendar connected"
  has "$out" "Outlook isn't connected."
  [[ -f "$TMPROOT/Application Support/Real1/data/tools.json" ]] || ERRS+=("discover didn't write data/tools.json")
  finish

  begin "connector check with the real prep.js discover: Calendar needs sign-in stops"
  out=$(FAKE_PROBE_LOG=$TMPROOT/probe-nocal.jsonl INSTALLER=$RR/install.sh inst --home "$TMPROOT/Application Support/Real2" --no-helper --no-launchd --no-first-run --no-open 2>&1); code=$?
  eq $code 1 "exit code"
  has "$out" "Connect Gmail and Google Calendar in Claude: Settings, then Connectors."
  finish

  begin "connector check with the real prep.js discover: claude fails before init stops with what to do"
  : > $TMPROOT/probe-empty.jsonl
  out=$(FAKE_PROBE_LOG=$TMPROOT/probe-empty.jsonl FAKE_CLAUDE_EXIT=1 INSTALLER=$RR/install.sh inst --home "$TMPROOT/Application Support/Real3" --no-helper --no-launchd --no-first-run --no-open 2>&1); code=$?
  eq $code 1 "exit code"
  has "$out" "Problem: Claude Code couldn't finish a short test run (code 1)."
  hasnt "$out" "Connect Gmail"
  finish
else
  skip "connector check with the real prep.js discover" "app/lib/prep.js isn't in the repo yet (T3)"
fi

# ---------------------------------------------------------------- first run and page

begin "first update runs refresh.sh --verbose with BRIEFING_HOME"
H3="$TMPROOT/Application Support/First"
out=$(inst --home $H3 --no-probe --no-helper --no-launchd --no-open 2>&1); code=$?
eq $code 0 "exit code"
eq "$(cat $CALLS/refresh.log 2>/dev/null)" "refresh --verbose home=$H3" "refresh call"
has "$out" "Stub refresh."
has "$out" "All set."
finish

begin "a failed first update still prints the page address, explains, exits 1"
out=$(FAKE_REFRESH_EXIT=1 inst --home $H3 --no-probe --no-helper --no-launchd --no-open 2>&1); code=$?
eq $code 1 "exit code"
has "$out" "this address shows the page in a browser: file://"
has "$out" "Problem: the first update didn't finish. The line at the top of the page says why."
no_dash "$out"
finish

# ---------------------------------------------------------------- Dock app (section 23)

# A Dock settings file with one tile of someone else's (a data value included) and another key.
OTHER_TILE='<dict><key>tile-data</key><dict><key>book</key><data>AAEC</data><key>bundle-identifier</key><string>com.apple.Safari</string><key>file-data</key><dict><key>_CFURLString</key><string>file:///Applications/Safari.app/</string><key>_CFURLStringType</key><integer>15</integer></dict></dict><key>tile-type</key><string>file-tile</string></dict>'
new_dock() { # PLIST_PATH_WITHOUT_.plist
  rm -f "$1.plist"; mkdir -p ${1:h}
  defaults write $1 persistent-apps -array-add $OTHER_TILE
  defaults write $1 other-key -string keep
}
other_tile_kept() { # PLIST
  eq "$(plx $1 persistent-apps.0.tile-data.bundle-identifier)" com.apple.Safari "other tile"
  eq "$(plx $1 persistent-apps.0.tile-data.book)" AAEC "other tile data"
  eq "$(plx $1 other-key)" keep "other Dock setting"
}
DK=$TMPROOT/dockA/com.apple.dock
AA="$TMPROOT/My Apps"                       # a space in the folder name, not created yet
HA="$TMPROOT/Application Support/DockA"
AURL="file://${AA// /%20}/Briefing%20Dashboard.app/"
dock_inst() { TEST_SKIP_DOCK=0 TEST_DOCK=$DK TEST_APPS_DIR=$AA inst --home $HA "$@" }

begin "Dock step adds one tile at the end, keeps the other tiles and settings, restarts the Dock once"
new_dock $DK
out=$(dock_inst $QUIET 2>&1); code=$?
eq $code 0 "exit code ($(print -r -- $out | tail -2))"
has "$out" "[7/10] Adding Briefing Dashboard to your Dock... done"
has "$out" "Briefing Dashboard is in your Dock. Click it any time to see your page."
eq "$(plx $DK.plist persistent-apps)" 2 "tile count"
other_tile_kept $DK.plist
eq "$(plx $DK.plist persistent-apps.1.tile-data.file-data._CFURLString)" $AURL "our tile URL"
eq "$(plx $DK.plist persistent-apps.1.tile-data.file-data._CFURLStringType)" 15 "our tile URL type"
eq "$(plx $DK.plist persistent-apps.1.tile-type)" file-tile "our tile type"
eq "$(cat $CALLS/killall.log 2>/dev/null)" Dock "killall calls (fake)"
ok codesign --verify --strict "$AA/Briefing Dashboard.app"
no_dash "$out"
finish

begin "Dock step: already in the Dock (our URL, or a tile the Dock filled in with our bundle id) adds nothing"
out=$(dock_inst $QUIET 2>&1); code=$?
eq $code 0 "exit code"
has "$out" "[7/10] Adding Briefing Dashboard to your Dock... already in the Dock"
eq "$(plx $DK.plist persistent-apps)" 2 "tile count after a second install"
[[ ! -e $CALLS/killall.log ]] || ERRS+=("Dock restarted although nothing changed")
DK2=$TMPROOT/dockB/com.apple.dock
new_dock $DK2
defaults write $DK2 persistent-apps -array-add '<dict><key>tile-data</key><dict><key>bundle-identifier</key><string>com.briefingdashboard.app</string><key>file-data</key><dict><key>_CFURLString</key><string>file:///Applications/Briefing%20Dashboard.app/</string><key>_CFURLStringType</key><integer>15</integer></dict></dict><key>tile-type</key><string>file-tile</string></dict>'
out=$(TEST_SKIP_DOCK=0 TEST_DOCK=$DK2 TEST_APPS_DIR=$AA inst --home $HA $QUIET 2>&1)
has "$out" "already in the Dock"
eq "$(plx $DK2.plist persistent-apps)" 2 "tile count (bundle id match)"
finish

begin "reinstall over a running app stops that copy only, and replaces it"
pid_ours=$("$AA/Briefing Dashboard.app/Contents/MacOS/BriefingDashboard" </dev/null >/dev/null 2>&1 & print -r -- $!)
BG_PIDS+=($pid_ours)   # started from a subshell, so launchd reaps it (no zombie for kill -0 to find)
make_fake_app "$TMPROOT/elsewhere"
pid_other=$("$TMPROOT/elsewhere/Briefing Dashboard.app/Contents/MacOS/BriefingDashboard" </dev/null >/dev/null 2>&1 & print -r -- $!)
BG_PIDS+=($pid_other)
sleep 0.5
kill -0 $pid_ours 2>/dev/null || ERRS+=("test setup: fake app didn't start")
out=$(dock_inst $QUIET 2>&1); code=$?
eq $code 0 "exit code"
kill -0 $pid_ours 2>/dev/null && ERRS+=("the running copy was not stopped")
kill -0 $pid_other 2>/dev/null || ERRS+=("a copy at another path was stopped")
ok cmp "$AA/Briefing Dashboard.app/Contents/MacOS/BriefingDashboard" "$FAKE_APP/Contents/MacOS/BriefingDashboard"
ok codesign --verify --strict "$AA/Briefing Dashboard.app"
kill $pid_other 2>/dev/null
finish

begin "a damaged app in the copy stops the install and keeps the installed app"
RD=$TMPROOT/repo-damaged; ditto $RT $RD
print -r -- extra > "$RD/dist/app/Briefing Dashboard.app/Contents/Resources/added.txt"
before=$(shasum "$AA/Briefing Dashboard.app/Contents/MacOS/BriefingDashboard")
out=$(INSTALLER=$RD/install.sh dock_inst $QUIET 2>&1); code=$?
eq $code 1 "exit code"
has "$out" "Problem: The Briefing Dashboard app in this copy is damaged."
eq "$(shasum "$AA/Briefing Dashboard.app/Contents/MacOS/BriefingDashboard")" $before "installed app"
[[ ! -e "$AA/Briefing Dashboard.app/Contents/Resources/added.txt" ]] || ERRS+=("damaged copy was installed")
leftover=($AA/.briefing-app.*(DN)); (( ${#leftover} == 0 )) || ERRS+=("left-over staging folder")
finish

begin "no app in this copy: the repo says to build it, a package copy says to ask for a fresh one; nothing is created"
RM=$TMPROOT/repo-noapp; ditto $RT $RM; rm -rf $RM/dist
mkdir -p $RM/tools; print -r -- '# stub' > $RM/tools/build-app.sh
NA="$TMPROOT/Application Support/NoApp"
out=$(TEST_APPS_DIR=$TMPROOT/noapp-apps INSTALLER=$RM/install.sh inst --home $NA $QUIET 2>&1); code=$?
eq $code 1 "exit code (repo)"
has "$out" "Problem: The Briefing Dashboard app isn't built yet."
has "$out" "Run zsh tools/build-app.sh, then run this again."
rm -rf $RM/tools
out=$(TEST_APPS_DIR=$TMPROOT/noapp-apps INSTALLER=$RM/install.sh inst --home $NA $QUIET 2>&1); code=$?
eq $code 1 "exit code (package)"
has "$out" "Problem: This copy of the app is incomplete (the Briefing Dashboard app is missing)."
[[ ! -e $NA && ! -e $TMPROOT/noapp-apps ]] || ERRS+=("something was created")
no_dash "$out"
finish

# ---------------------------------------------------------------- update key (section 24)

begin "a copy without app/update-key.pub still installs, and says update files won't work yet"
RN=$TMPROOT/repo-nokey; ditto $RT $RN; rm -f $RN/app/update-key.pub
NK="$TMPROOT/Application Support/NoKey"
out=$(INSTALLER=$RN/install.sh inst --home $NK $QUIET 2>&1); code=$?
eq $code 0 "exit code"
has "$out" "Update files won't work on this Mac yet: app/update-key.pub is missing in this copy."
[[ ! -e $NK/update-key.pub ]] || ERRS+=("a key appeared")
no_dash "$out"
finish

begin "make-package refuses a *.pem or a private key in the app files, and a missing or private public key"
RP=$TMPROOT/repo-pkg; ditto $RT $RP
ditto $ROOT/tools $RP/tools; ditto $ROOT/mac $RP/mac; ditto $ROOT/package $RP/package
touch "$RP/dist/app/Briefing Dashboard.app/Contents/MacOS/BriefingDashboard"   # built after its source
out=$(run_env /bin/zsh $RP/tools/make-package.sh 2>&1); code=$?
eq $code 0 "exit code with the public key ($out)"
for pem in app/bin/signing.pem app/dashboard/key.pem app/helper/update-signing-key.pem; do
  cp $TMPROOT/keys/test.pem $RP/$pem
  out=$(run_env /bin/zsh $RP/tools/make-package.sh 2>&1); code=$?
  (( code != 0 )) || ERRS+=("packaged $pem")
  has "$out" "make-package: refusing, a key file (*.pem) is in the package"
  rm -f $RP/$pem
done
cp $TMPROOT/keys/test.pem $RP/app/lib/notes.txt
out=$(run_env /bin/zsh $RP/tools/make-package.sh 2>&1); code=$?
(( code != 0 )) || ERRS+=("packaged a private key in a .txt file")
has "$out" "make-package: refusing, a private key is in the package"
rm -f $RP/app/lib/notes.txt
mv $RP/app/update-key.pub $TMPROOT/rp-pub.aside
out=$(run_env /bin/zsh $RP/tools/make-package.sh 2>&1); code=$?
(( code != 0 )) || ERRS+=("packaged without app/update-key.pub")
has "$out" "make-package: refusing, app/update-key.pub is missing. Make the key pair once: zsh tools/make-update-key.sh"
cp $TMPROOT/keys/test.pem $RP/app/update-key.pub
out=$(run_env /bin/zsh $RP/tools/make-package.sh 2>&1); code=$?
(( code != 0 )) || ERRS+=("packaged a private key as the public key")
has "$out" "make-package: refusing, app/update-key.pub is not a public key."
mv -f $TMPROOT/rp-pub.aside $RP/app/update-key.pub
out=$(run_env /bin/zsh $RP/tools/make-package.sh 2>&1); code=$?
eq $code 0 "exit code once fixed ($out)"
finish

# ---------------------------------------------------------------- installer failures

begin "Claude Code missing stops with the install link, creates nothing"
if [[ -e /opt/homebrew/bin/claude || -e /usr/local/bin/claude ]]; then
  ERRS=(); skip "Claude Code missing" "this Mac has claude in /opt/homebrew/bin or /usr/local/bin"
else
  out=$(TEST_PATH=/usr/bin:/bin:/usr/sbin:/sbin inst --home "$TMPROOT/Application Support/NoClaude" $QUIET 2>&1); code=$?
  eq $code 1 "exit code"
  has "$out" "Problem: Claude Code isn't installed. Install it from https://claude.com/download, sign in, then run this again."
  [[ ! -e "$TMPROOT/Application Support/NoClaude" ]] || ERRS+=("home was created")
  finish
fi

begin "signed out stops and says how to sign in"
out=$(FAKE_AUTH=out inst --home "$TMPROOT/Application Support/Out" $QUIET 2>&1); code=$?
eq $code 1 "exit code"
has "$out" "Problem: Claude Code is signed out."
has "$out" "sign in with your Claude account"
[[ ! -e "$TMPROOT/Application Support/Out" ]] || ERRS+=("home was created")
finish

begin "signed in with an API key (not claude.ai) stops"
out=$(FAKE_AUTH=api inst --home "$TMPROOT/Application Support/Api" $QUIET 2>&1); code=$?
eq $code 1 "exit code"
has "$out" "Problem: Claude Code is signed in with an API key, not with a Claude account."
finish

begin "refuses a --home folder that already holds other files"
OTHER=$TMPROOT/other; mkdir -p $OTHER; print -r -- x > $OTHER/mine.txt; chmod 644 $OTHER/mine.txt
out=$(inst --home $OTHER $QUIET 2>&1); code=$?
eq $code 1 "exit code"
has "$out" "already has other files in it"
eq "$(mode $OTHER/mine.txt)" 644 "other file untouched"
finish

begin "refuses a --home inside the app folder, and unknown options"
out=$(inst --home $RT/app/inside $QUIET 2>&1); code=$?
eq $code 1 "exit code (inside app)"
[[ ! -e $RT/app/inside ]] || ERRS+=("created a home inside app/")
out=$(inst --bogus 2>&1); code=$?
eq $code 1 "exit code (unknown option)"
finish

# ---------------------------------------------------------------- uninstall

begin "uninstall --yes removes the install, the schedule and the helper registration, keeps skills"
H4="$TMPROOT/Application Support/Gone"
inst --home $H4 --no-probe --no-first-run --no-open >/dev/null 2>&1 || ERRS+=("setup install failed")
SK=$U/.claude/skills
mkdir -p $SK/weekly-board-update $SK/my-own
print -r -- s_abc > $SK/weekly-board-update/.briefing-dashboard
print -r -- ours > $SK/weekly-board-update/SKILL.md
print -r -- his > $SK/my-own/SKILL.md
rm -f $CALLS/*(N)
out=$(uninst --yes --home $H4 2>&1); code=$?
eq $code 0 "exit code"
[[ ! -e $H4 ]] || ERRS+=("home still there")
[[ ! -e $AGENT ]] || ERRS+=("agent plist still there")
eq "$(cat $CALLS/launchctl.log 2>/dev/null)" "bootout|gui/$UID_NOW/$LABEL" "launchctl calls (fake)"
eq "$(cat $CALLS/lsregister.log 2>/dev/null)" "-u|$H4/helper/Briefing Helper.app" "lsregister calls (fake)"
eq "$(cat $SK/weekly-board-update/SKILL.md) $(cat $SK/weekly-board-update/.briefing-dashboard) $(cat $SK/my-own/SKILL.md)" "ours s_abc his" "skills untouched"
has "$out" "These skills you added stay in Claude: weekly-board-update."
hasnt "$out" "my-own"
no_dash "$out"
finish

begin "uninstall asks first: anything but y keeps the folder, y deletes it"
H5="$TMPROOT/Application Support/Ask"
inst --home $H5 $QUIET >/dev/null 2>&1 || ERRS+=("setup install failed")
out=$(print -r -- n | uninst --home $H5 2>&1); code=$?
eq $code 0 "exit code (n)"
[[ -d $H5 ]] || ERRS+=("deleted after n")
has "$out" "Kept $H5."
out=$(print -r -- "" | uninst --home $H5 2>&1)
[[ -d $H5 ]] || ERRS+=("deleted after an empty answer")
out=$(print -r -- y | uninst --home $H5 2>&1); code=$?
eq $code 0 "exit code (y)"
[[ ! -e $H5 ]] || ERRS+=("kept after y")
finish

begin "uninstall refuses folders that aren't an install"
out=$(uninst --yes --home $OTHER 2>&1); code=$?
eq $code 1 "exit code (other folder)"
[[ -f $OTHER/mine.txt ]] || ERRS+=("other folder was removed")
out=$(uninst --yes --home $RT/app 2>&1); code=$?
eq $code 1 "exit code (repo app folder)"
[[ -f $RT/app/config.default ]] || ERRS+=("repo app folder was removed")
out=$(uninst --yes --home $U 2>&1); code=$?
eq $code 1 "exit code (HOME)"
[[ -d $U ]] || ERRS+=("HOME was removed")
finish

begin "uninstall stops the running app, deletes it and takes only its tile out of the Dock"
[[ -d "$AA/Briefing Dashboard.app" && $(plx $DK.plist persistent-apps) == 2 ]] || ERRS+=("test setup: no Dock app install from the Dock cases")
pid_ours=$("$AA/Briefing Dashboard.app/Contents/MacOS/BriefingDashboard" </dev/null >/dev/null 2>&1 & print -r -- $!)
BG_PIDS+=($pid_ours)
sleep 0.5
rm -f $CALLS/*(N)
out=$(TEST_SKIP_DOCK=0 TEST_DOCK=$DK TEST_APPS_DIR=$AA uninst --yes --home $HA 2>&1); code=$?
eq $code 0 "exit code"
[[ ! -e "$AA/Briefing Dashboard.app" ]] || ERRS+=("app copy still there")
kill -0 $pid_ours 2>/dev/null && ERRS+=("the running app was not stopped")
eq "$(plx $DK.plist persistent-apps)" 1 "tile count"
other_tile_kept $DK.plist
eq "$(cat $CALLS/killall.log 2>/dev/null)" Dock "killall calls (fake)"
has "$out" "Took Briefing Dashboard out of the Dock."
has "$out" "Deleted the Briefing Dashboard app."
no_dash "$out"
finish

begin "uninstall when the app was never installed: no app lines, Dock and folders untouched"
DK3=$TMPROOT/dockC/com.apple.dock
new_dock $DK3
out=$(TEST_SKIP_DOCK=0 TEST_DOCK=$DK3 TEST_APPS_DIR=$TMPROOT/never-apps uninst --yes --home "$TMPROOT/Application Support/Never" 2>&1); code=$?
eq $code 0 "exit code"
hasnt "$out" "Dock"
hasnt "$out" "Briefing Dashboard app"
eq "$(plx $DK3.plist persistent-apps)" 1 "tile count"
[[ ! -e $CALLS/killall.log && ! -e $TMPROOT/never-apps ]] || ERRS+=("Dock restarted or apps folder created")
finish

begin "uninstall leaves another app with the same name alone"
make_fake_app $TMPROOT/other-apps com.example.other
out=$(TEST_APPS_DIR=$TMPROOT/other-apps uninst --yes --home "$TMPROOT/Application Support/Never" 2>&1); code=$?
eq $code 0 "exit code"
[[ -d "$TMPROOT/other-apps/Briefing Dashboard.app" ]] || ERRS+=("someone else's app was deleted")
has "$out" "Left $TMPROOT/other-apps/Briefing Dashboard.app alone: it isn't the Briefing Dashboard app."
finish

begin "a copy that arrived quarantined (AirDrop, download) installs with no quarantine left, a valid helper and Dock app"
QP=$TMPROOT/quarantined; rm -rf $QP; ditto $ROOT/app $QP/app; cp $ROOT/install.sh $ROOT/uninstall.sh $QP/
ditto $RT/dist $QP/dist
QV="0083;$(printf %x $(date +%s));Safari;$(uuidgen)"
find $QP -exec xattr -w com.apple.quarantine "$QV" {} \;
xattr -p com.apple.quarantine $QP/app/bin/refresh.sh >/dev/null 2>&1 || ERRS+=("test setup: quarantine not set")
QH=$TMPROOT/qhome
QA="$TMPROOT/q apps"
TEST_APPS_DIR=$QA INSTALLER=$QP/install.sh inst --home $QH --no-probe --no-register --no-launchd --no-first-run --no-open > $TMPROOT/q.out 2>&1
eq $? 0 "install exit ($(tail -3 $TMPROOT/q.out))"
left=$(find $QH $QA -exec sh -c 'xattr -p com.apple.quarantine "$1" >/dev/null 2>&1 && echo "$1"' _ {} \; | head -3)
eq "$left" "" "files still quarantined"
ok codesign --verify --strict "$QH/helper/Briefing Helper.app"
ok codesign --verify --strict "$QA/Briefing Dashboard.app"
# The mark is removed from our copy only: the folder it came from keeps it.
xattr -p com.apple.quarantine "$QP/dist/app/Briefing Dashboard.app/Contents/MacOS/BriefingDashboard" >/dev/null 2>&1 \
  || ERRS+=("the quarantine mark was removed from the source copy too")
finish

begin "a versioned Claude Code copy is not pinned in config (it is deleted when Claude Code updates)"
VH=$TMPROOT/vhome; mkdir -p $U/.local/share/claude/versions
cp $FB/claude $U/.local/share/claude/versions/2.1.999; chmod 755 $U/.local/share/claude/versions/2.1.999
TEST_PATH=/usr/bin:/bin:/usr/sbin:/sbin inst --home $VH --no-probe --no-helper --no-launchd --no-first-run --no-open > $TMPROOT/v.out 2>&1
eq $? 0 "install exit ($(tail -3 $TMPROOT/v.out))"
eq "$(grep '^CLAUDE_BIN=' $VH/config)" 'CLAUDE_BIN=""' "config CLAUDE_BIN"
rm -rf $U/.local/share/claude
finish

begin "connector check: Gmail still loading at first is checked again and then passes"
PH="$TMPROOT/Application Support/ProbeRetry"
out=$(FAKE_DISCOVER=$'gmail pending\ngoogle_calendar pending\nmicrosoft_365 needs-auth||gmail connected\ngoogle_calendar connected\nmicrosoft_365 needs-auth' inst --home $PH --no-helper --no-launchd --no-first-run --no-open 2>&1); eq $? 0 "exit code ($(print -r -- $out | tail -2))"
has "$out" "Gmail, Google Calendar connected"
eq "$(grep -c -- '^-p ' $CALLS/claude.log)" 2 "probe runs"
logs=($PH/logs/probe-*.jsonl(N)); eq ${#logs} 1 "probe logs kept"
finish

begin "connector check: still loading after 3 tries stops with the reach-them message"
PH="$TMPROOT/Application Support/ProbeStuck"
out=$(FAKE_DISCOVER=$'gmail pending\ngoogle_calendar pending\nmicrosoft_365 needs-auth' inst --home $PH --no-helper --no-launchd --no-first-run --no-open 2>&1); eq $? 1 "exit code"
eq "$(grep -c -- '^-p ' $CALLS/claude.log)" 3 "probe runs"
has "$out" "Claude couldn't reach them just now"
finish

# ---------------------------------------------------------------- summary

print -r -- ""
print -r -- "test-install: $PASS passed, $FAIL failed, $SKIP skipped"
(( FAIL == 0 ))
