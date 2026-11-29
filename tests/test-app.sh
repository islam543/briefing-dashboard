#!/bin/zsh
# Tests for the Dock app (docs/contract.md sections 23, 24 and 30): tools/build-app.sh, mac/BriefingDashboard.swift
# and the package that carries it (tools/make-package.sh).
# Safe by construction: the app is built into a temp folder and only run in its --check-url, --check-update,
# --check-reload and --check-stamp modes (no window), against a temp BRIEFING_HOME and temp keys. The package is made from a
# temp copy of the repo with its own temp key pair, and the install from the package uses a temp HOME,
# BRIEFING_SKIP_DOCK=1, a temp BRIEFING_APPS_DIR and fake launchctl, lsregister and killall.
# Never touches dist/, ~/Applications, the Dock, ~/.briefing-dashboard or an installed copy.
# Needs swiftc and openssl (dev Mac only).
# Usage: zsh tests/test-app.sh

emulate -L zsh
setopt pipe_fail extended_glob
export LC_ALL=en_US.UTF-8

ROOT=${0:A:h:h}
TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/briefing-test-app.XXXXXX") || exit 1
TMPROOT=${TMPROOT:A}
trap 'chmod -R u+w "$TMPROOT" 2>/dev/null; rm -rf "$TMPROOT"' EXIT

integer PASS=0 FAIL=0
typeset -a ERRS
CASE=""
begin() { CASE=$1; ERRS=() }
finish() {
  if (( ${#ERRS} == 0 )); then
    print -r -- "PASS $CASE"; (( PASS++ ))
  else
    print -r -- "FAIL $CASE"; local e; for e in "${ERRS[@]}"; do print -r -- "     $e"; done; (( FAIL++ ))
  fi
}
eq() { [[ "$1" == "$2" ]] || ERRS+=("${3:-value}: expected [$2], got [$1]") }
has() { [[ "$1" == *"$2"* ]] || ERRS+=("${3:-output} should contain [$2]") }
ok() { "$@" >/dev/null 2>&1 || ERRS+=("failed: $*") }
plx() { plutil -extract "$2" raw -o - "$1" 2>/dev/null }
no_dash() { [[ "$(cat -- $1)" != *$'\xe2\x80\x94'* ]] || ERRS+=("${1#$ROOT/} has an em-dash") }

NAME="Briefing Dashboard"
APP="$TMPROOT/build/$NAME.app"
EXE="$APP/Contents/MacOS/BriefingDashboard"
VERSION=$(<$ROOT/app/VERSION)

# ---------------------------------------------------------------- build

begin "zsh -n on the build and package scripts"
for f in build-app.sh make-package.sh make-update.sh make-update-key.sh; do ok zsh -n $ROOT/tools/$f; done
finish

begin "app/VERSION is one line, MAJOR.MINOR.PATCH"
[[ $VERSION =~ '^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$' ]] || ERRS+=("app/VERSION is [$VERSION]")
eq "$(wc -l < $ROOT/app/VERSION | tr -d ' ')" 1 "lines"
finish

begin "build-app.sh builds the app into --out and says so, leaving dist/ alone"
dist_before=$(ls -ldT "$ROOT/dist/app" "$ROOT/dist/app/$NAME.app" 2>&1)
out=$(zsh $ROOT/tools/build-app.sh --out $TMPROOT/build 2>&1); code=$?
eq $code 0 "exit code ($(print -r -- $out | tail -3))"
has "$out" "Built $APP (version $VERSION, "
[[ -x $EXE ]] || ERRS+=("no program in the app")
eq "$(ls -ldT "$ROOT/dist/app" "$ROOT/dist/app/$NAME.app" 2>&1)" "$dist_before" "dist/app"
finish
if [[ ! -x $EXE ]]; then
  print -r -- "test-app: the build failed, nothing else to test"
  print -r -- "test-app: $PASS passed, $(( FAIL + 1 )) failed"
  exit 1
fi

begin "universal: arm64 and x86_64, each for macOS 12 or later"
eq "${(j: :)${(o)=$(lipo -archs $EXE)}}" "arm64 x86_64" "lipo -archs"
for a in arm64 x86_64; do
  eq "$(vtool -arch $a -show-build $EXE 2>/dev/null | awk '$1 == "minos" { print $2 }')" 12.0 "$a minos"
  sdk=$(vtool -arch $a -show-build $EXE 2>/dev/null | awk '$1 == "sdk" { print $2 }')
  [[ $sdk != 12.0 && -n $sdk ]] || ERRS+=("$a records SDK [$sdk]: build through xcrun")
done
finish

begin "ad hoc signature, valid and strict"
ok codesign --verify --strict $APP
info=$(codesign -dv $APP 2>&1)
has "$info" "Identifier=com.briefingdashboard.app" "codesign -dv"
has "$info" "Signature=adhoc" "codesign -dv"
finish

begin "Info.plist keys"
P=$APP/Contents/Info.plist
ok plutil -lint $P
eq "$(plx $P CFBundleIdentifier)" com.briefingdashboard.app "CFBundleIdentifier"
eq "$(plx $P CFBundleName)" "$NAME" "CFBundleName"
eq "$(plx $P CFBundleDisplayName)" "$NAME" "CFBundleDisplayName"
eq "$(plx $P CFBundleExecutable)" BriefingDashboard "CFBundleExecutable"
eq "$(plx $P CFBundlePackageType)" APPL "CFBundlePackageType"
eq "$(plx $P CFBundleShortVersionString)" $VERSION "CFBundleShortVersionString"
eq "$(plx $P CFBundleVersion)" $VERSION "CFBundleVersion"
eq "$(plx $P LSMinimumSystemVersion)" 12.0 "LSMinimumSystemVersion"
eq "$(plx $P NSHighResolutionCapable)" true "NSHighResolutionCapable"
eq "$(plx $P NSPrincipalClass)" NSApplication "NSPrincipalClass"
eq "$(plx $P CFBundleIconFile)" AppIcon "CFBundleIconFile"
eq "$(plx $P LSUIElement)" "" "LSUIElement (it has a Dock icon)"
eq "$(plx $P CFBundleURLTypes)" "" "CFBundleURLTypes (briefingdash:// belongs to the helper)"
eq "$(cat -- $APP/Contents/PkgInfo)" 'APPL????' "PkgInfo"
eq "$(sips -g pixelWidth $APP/Contents/Resources/AppIcon.icns 2>/dev/null | awk '/pixelWidth/ { print $2 }')" 1024 "icon size"
finish

begin "Info.plist: it opens .bdupdate files (document type, role Viewer, rank Owner, exported type)"
eq "$(plx $P CFBundleDocumentTypes)" 1 "document type count"
eq "$(plx $P CFBundleDocumentTypes.0.CFBundleTypeName)" "$NAME Update" "type name"
eq "$(plx $P CFBundleDocumentTypes.0.CFBundleTypeRole)" Viewer "role"
eq "$(plx $P CFBundleDocumentTypes.0.LSHandlerRank)" Owner "handler rank"
eq "$(plx $P CFBundleDocumentTypes.0.LSItemContentTypes)" 1 "content type count"
eq "$(plx $P CFBundleDocumentTypes.0.LSItemContentTypes.0)" com.briefingdashboard.update "content type"
eq "$(plx $P CFBundleDocumentTypes.0.CFBundleTypeExtensions.0)" bdupdate "extension"
eq "$(plx $P UTExportedTypeDeclarations)" 1 "exported type count"
eq "$(plx $P UTExportedTypeDeclarations.0.UTTypeIdentifier)" com.briefingdashboard.update "exported type"
eq "$(plx $P UTExportedTypeDeclarations.0.UTTypeConformsTo.0)" public.data "conforms to"
tags=$(plutil -extract UTExportedTypeDeclarations.0.UTTypeTagSpecification json -o - $P 2>/dev/null)
eq "$tags" '{"public.filename-extension":["bdupdate"]}' "filename extension"
finish

begin "uses only macOS itself (AppKit, WebKit, Foundation, the Swift runtime)"
libs=(${(f)"$(otool -L $EXE | awk '/^\t/ { print $1 }' | sort -u)"})
for l in $libs; do
  [[ $l == /System/Library/Frameworks/* || $l == /usr/lib/* ]] || ERRS+=("links $l")
done
has "${(j: :)libs}" "/System/Library/Frameworks/AppKit.framework/" "linked libraries"
has "${(j: :)libs}" "/System/Library/Frameworks/WebKit.framework/" "linked libraries"
finish

begin "the not-installed text and the window title are in the program"
grep -aqF "Briefing Dashboard is not installed yet. Double-click Install Briefing Dashboard." $EXE || ERRS+=("not-installed text missing")
grep -aqF "Briefing Dashboard" $EXE || ERRS+=("window title missing")
finish

# ---------------------------------------------------------------- navigation rule

H="$TMPROOT/Home With Space/BriefingDashboard"
HU="file://${H// /%20}"
begin "navigation rule (--check-url): files inside BRIEFING_HOME load; web, mail and helper links open outside; the rest is ignored"
typeset -a urls want
urls=(
  "$HU/dashboard/index.html" "$HU/dashboard/index.html?data=../../x.js&now=2026-11-09T09:00:00%2B03:00#top"
  "$HU/dashboard/data.js" "$HU/dashboard/../dashboard/index.html" "file://localhost${H// /%20}/dashboard/index.html"
  "FILE://${H// /%20}/dashboard/index.html"
  "$HU" "$HU/" "$HU/../BriefingDashboard2/x.html" "${HU}2/dashboard/index.html" "$HU/dashboard/../../x.html"
  "$HU/%2E%2E/x.html" "$HU%2F..%2F..%2Fx.html" "file:///etc/passwd" "file://evil.example${H// /%20}/dashboard/index.html"
  "file:dashboard/index.html"
  'https://mail.google.com/mail/u/0/#inbox/abc' 'http://example.com/' 'HTTPS://OUTLOOK.OFFICE.COM/mail/' 'https:///no-host'
  'mailto:someone@example.com?subject=Hi' 'briefingdash://accept?t=0123&id=s_abc' 'BriefingDash://source?t=1&name=gmail&on=0'
  'javascript:alert(1)' 'data:text/html,<p>x</p>' 'about:blank' 'blob:file:///x' 'ftp://example.com/x' 'tel:+97400000000'
  'x-apple.systempreferences:com.apple.preference.security' 'sms:123' 'not a url' ''
)
want=(
  load load load load load load
  ignore ignore ignore ignore ignore ignore ignore ignore ignore ignore
  open open open ignore
  open open open
  ignore ignore ignore ignore ignore ignore ignore ignore ignore ignore
)
eq ${#want} ${#urls} "expected count"
got=("${(@f)$(BRIEFING_HOME=$H $EXE --check-url "${urls[@]}" 2>&1)}")
eq ${#got} ${#urls} "result count"
for (( i = 1; i <= ${#urls}; i++ )); do eq "${got[i]}" "${want[i]}" "check-url [${urls[i]}]"; done
finish

begin "navigation rule: BRIEFING_HOME unset means ~/Library/Application Support/BriefingDashboard; ~ is expanded"
D="file://${HOME// /%20}/Library/Application%20Support/BriefingDashboard"
got=("${(@f)$(env -u BRIEFING_HOME $EXE --check-url "$D/dashboard/index.html" "$D-old/dashboard/index.html" "$HU/dashboard/index.html" 2>&1)}")
eq "${(j: :)got}" "load ignore ignore" "default home"
got=$(BRIEFING_HOME="~/Briefing Test" $EXE --check-url "file://${HOME// /%20}/Briefing%20Test/dashboard/index.html" 2>&1)
eq "$got" load "BRIEFING_HOME with ~"
finish

begin "--check-url with no URL exits 2 and prints nothing; it never opens a window (returns at once)"
out=$($EXE --check-url 2>&1); code=$?
eq $code 2 "exit code"
eq "$out" "" "output"
SECONDS=0
$EXE --check-url 'https://example.com/' >/dev/null 2>&1
(( SECONDS < 5 )) || ERRS+=("--check-url took ${SECONDS}s")
finish

# ---------------------------------------------------------------- fresh page on return (section 30)
# The window itself (the four triggers, the dialog question to the page) can't be driven from a script without
# a screen: the decision and the change stamp are tested here through --check-reload and --check-stamp.

rl() { $EXE --check-reload "$@" 2>&1 }

begin "--check-reload LOADED CURRENT DIALOG SECONDS: reload only for changed data, no dialog, not within 2 seconds"
eq "$(rl a b no 10)" reload "changed, no dialog, long ago"
eq "$(rl a b no 2)" reload "exactly 2 seconds is not too soon"
eq "$(rl a b no 2.0001)" reload "just over 2 seconds"
eq "$(rl a b no none)" reload "no page loaded yet is not too soon"
eq "$(rl a b no -5)" reload "a clock that went backwards is not too soon"
eq "$(rl none b no 10)" reload "data.js was missing when the page loaded, now there"
eq "$(rl a a no 10)" unchanged "same data"
eq "$(rl none none no 10)" no-data "still missing"
eq "$(rl a b yes 10)" dialog "dialog open"
eq "$(rl a b no 1.9)" too-soon "1.9 seconds"
eq "$(rl a b no 0)" too-soon "0 seconds"
eq "$(rl a b yes 0)" dialog "dialog and too soon: the dialog is named"
finish

begin "--check-reload: data.js missing or unchanged never reloads, whatever else holds"
eq "$(rl a none no 10)" no-data "data.js gone"
eq "$(rl a none yes 0)" no-data "data.js gone, dialog, too soon"
eq "$(rl a a yes 10)" unchanged "same data, dialog"
eq "$(rl a a no 0)" unchanged "same data, too soon"
eq "$(rl none none yes 0)" no-data "missing both times, dialog, too soon"
finish

begin "--check-reload: exit 0 only for reload; bad arguments exit 2 and print nothing; no window, returns at once"
$EXE --check-reload a b no 10 >/dev/null 2>&1; eq $? 0 "reload"
for c in "a a no 10" "a b yes 10" "a b no 1" "a none no 10"; do $EXE --check-reload ${=c} >/dev/null 2>&1; eq $? 1 "skip [$c]"; done
for c in "" "a" "a b" "a b no" "a b maybe 10" "a b no ten" "a b no nan" "a b no inf" "a b no 10 extra" "a b YES 10"; do
  out=$($EXE --check-reload ${=c} 2>&1); code=$?
  eq $code 2 "exit code for [$c]"; eq "$out" "" "output for [$c]"
done
SECONDS=0
$EXE --check-reload a b no 10 >/dev/null 2>&1
(( SECONDS < 5 )) || ERRS+=("--check-reload took ${SECONDS}s")
finish

begin "--check-stamp FILE: none for a missing file or a folder; a file's stamp changes when it is rewritten or replaced"
SF=$TMPROOT/stamp; mkdir -p $SF
out=$($EXE --check-stamp $SF/data.js 2>&1); code=$?
eq "$out" none "missing"; eq $code 1 "exit code (missing)"
eq "$($EXE --check-stamp $SF 2>&1)" none "a folder"
print -r -- 'window.BRIEFING = {};' > $SF/data.js
s1=$($EXE --check-stamp $SF/data.js 2>&1); code=$?
eq $code 0 "exit code (file)"
[[ $s1 == [0-9]*.[0-9]*-[0-9]*-[0-9]* ]] || ERRS+=("stamp looks like [$s1]")
eq "$($EXE --check-stamp $SF/data.js 2>&1)" "$s1" "read twice, nothing changed"
print -r -- 'window.BRIEFING = {"a": 1};' > $SF/data.js
s2=$($EXE --check-stamp $SF/data.js 2>&1)
[[ $s2 != $s1 ]] || ERRS+=("a rewritten file kept its stamp")
print -r -- 'window.BRIEFING = {"a": 2};' > $SF/data.js   # same size as before
s3=$($EXE --check-stamp $SF/data.js 2>&1)
[[ $s3 != $s2 ]] || ERRS+=("a rewrite of the same size kept its stamp")
print -r -- 'window.BRIEFING = {"a": 3};' > $SF/new.js     # replaced by another file: same size, same time, new file
touch -r $SF/data.js $SF/new.js
mv $SF/new.js $SF/data.js
s4=$($EXE --check-stamp $SF/data.js 2>&1)
[[ $s4 != $s3 ]] || ERRS+=("a replaced file of the same size and time kept its stamp")
ln -s $SF/data.js $SF/link.js
eq "$($EXE --check-stamp $SF/link.js 2>&1)" "$s4" "a link to the file"
rm -f $SF/data.js
eq "$($EXE --check-stamp $SF/data.js 2>&1)" none "removed again"
eq "$($EXE --check-stamp 2>&1)" "" "no file: output"; $EXE --check-stamp >/dev/null 2>&1; eq $? 2 "no file: exit code"
finish

begin "the two stamps of a changed data.js give reload, an unchanged one gives unchanged, a removed one gives no-data"
print -r -- 'v1' > $SF/data.js
before=$($EXE --check-stamp $SF/data.js)
eq "$(rl $before $($EXE --check-stamp $SF/data.js) no 10)" unchanged "untouched"
print -r -- 'v22' > $SF/data.js
eq "$(rl $before $($EXE --check-stamp $SF/data.js) no 10)" reload "rewritten"
eq "$(rl $before $($EXE --check-stamp $SF/data.js) yes 10)" dialog "rewritten, dialog open"
eq "$(rl $before $($EXE --check-stamp $SF/data.js) no 1)" too-soon "rewritten, page just loaded"
rm -f $SF/data.js
eq "$(rl $before $($EXE --check-stamp $SF/data.js) no 10)" no-data "removed"
finish

begin "the app asks the page one read-only question, starts no timer and uses no network, and watches the four moments"
src=$ROOT/mac/BriefingDashboard.swift
eq "$(grep -c 'evaluateJavaScript' $src)" 1 "evaluateJavaScript calls"
grep -qF "let openDialogScript = \"document.querySelector('dialog[open]') !== null\"" $src || ERRS+=("the question to the page changed")
grep -aqF "document.querySelector('dialog[open]') !== null" $EXE || ERRS+=("the question is not in the program")
eq "$(grep -cE '\bTimer\b|scheduledTimer|URLSession|NWConnection|DispatchSource' $src)" 0 "timers or network in the source"
for w in applicationDidBecomeActive didChangeOcclusionStateNotification activeSpaceDidChangeNotification didWakeNotification \
         didStartProvisionalNavigation reloadFromOrigin; do
  grep -qF $w $src || ERRS+=("the source has no $w")
done
finish

# ---------------------------------------------------------------- update files (section 24)

# A temp install home (with a space) holding what the check needs, a temp key pair, and update files made
# by hand: payload.zip (install.sh and app/VERSION), payload.sig, version.
AH="$TMPROOT/App Home/BriefingDashboard"
mkdir -p $AH/bin $TMPROOT/keys $TMPROOT/upd
cp $ROOT/app/bin/apply-update.sh $AH/bin/
cp $ROOT/app/config.default $AH/
print -r -- $VERSION > $AH/VERSION
UK=$TMPROOT/keys/test.pem UK2=$TMPROOT/keys/other.pem
for k in $UK $UK2; do /usr/bin/openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out $k >/dev/null 2>&1; done
/usr/bin/openssl pkey -in $UK -pubout -out $AH/update-key.pub 2>/dev/null
make_update() { # OUT VERSION KEY
  local w=$(mktemp -d $TMPROOT/upd/w.XXXXXX)
  mkdir -p $w/payload/app $w/out
  print -r -- '#!/bin/zsh' > $w/payload/install.sh
  print -r -- $2 > $w/payload/app/VERSION
  ditto -c -k --norsrc --noextattr $w/payload $w/out/payload.zip
  /usr/bin/openssl dgst -sha256 -sign $3 -out $w/out/payload.sig $w/out/payload.zip
  print -r -- $2 > $w/out/version
  ditto -c -k --norsrc --noextattr $w/out $1
}
make_update $TMPROOT/upd/good.bdupdate $VERSION $UK
make_update $TMPROOT/upd/other.bdupdate $VERSION $UK2
make_update $TMPROOT/upd/old.bdupdate 0.0.1 $UK
cu() { BRIEFING_HOME=${CU_HOME:-$AH} $EXE --check-update "$@" 2>/dev/null }
INC=$AH/updates/incoming.bdupdate

begin "--check-update FILE: a good update is ok; the copy goes to updates/ (700) and is deleted; no window"
SECONDS=0
out=$(cu $TMPROOT/upd/good.bdupdate); code=$?
eq "$out" "ok $VERSION" "output"
eq $code 0 "exit code"
(( SECONDS < 10 )) || ERRS+=("--check-update took ${SECONDS}s")
eq "$(stat -f %Lp $AH/updates 2>/dev/null)" 700 "updates folder mode"
[[ ! -e $INC ]] || ERRS+=("the copy was not deleted")
cp $TMPROOT/upd/good.bdupdate "$TMPROOT/upd/Briefing Dashboard Update $VERSION.BDUPDATE"
eq "$(cu "$TMPROOT/upd/Briefing Dashboard Update $VERSION.BDUPDATE")" "ok $VERSION" "upper-case extension, spaces in the name"
finish

begin "--check-update FILE: refusals show apply-update.sh's reason and delete the copy"
eq "$(cu $TMPROOT/upd/other.bdupdate)" "refused This file is not a Briefing Dashboard update from Islam." "another key"
[[ ! -e $INC ]] || ERRS+=("the copy of a refused file was kept")
eq "$(cu $TMPROOT/upd/old.bdupdate)" "refused This update is older than the version you have." "older"
print -r -- "not a zip" > $TMPROOT/upd/text.bdupdate
eq "$(cu $TMPROOT/upd/text.bdupdate)" "refused This update file is damaged." "not a zip"
mkdir -p $AH/updates/.lock && print -r -- $$ > $AH/updates/.lock/pid
eq "$(cu $TMPROOT/upd/good.bdupdate)" "refused An update is already being installed. Wait a minute, then try again." "another update running"
rm -rf $AH/updates/.lock
[[ ! -e $INC ]] || ERRS+=("a copy was kept")
finish

begin "--check-update FILE: over 50 MB is refused before copying; a folder, another extension and no install are handled"
dd if=/dev/zero of=$TMPROOT/upd/big.bdupdate bs=1 count=0 seek=$(( 50 * 1024 * 1024 + 1 )) 2>/dev/null
rm -rf $AH/updates
SECONDS=0
eq "$(cu $TMPROOT/upd/big.bdupdate)" "refused This file is not a Briefing Dashboard update from Islam." "over 50 MB"
(( SECONDS < 5 )) || ERRS+=("the size check took ${SECONDS}s")
[[ ! -e $AH/updates ]] || ERRS+=("a file over 50 MB was copied")
mkdir -p $TMPROOT/upd/folder.bdupdate
eq "$(cu $TMPROOT/upd/folder.bdupdate)" "refused This update file is damaged." "a folder"
cp $TMPROOT/upd/good.bdupdate $TMPROOT/upd/good.zip
out=$(cu $TMPROOT/upd/good.zip); code=$?
eq "$out" ignore "another extension"; eq $code 1 "exit code (ignore)"
eq "$(cu $TMPROOT/upd/missing.bdupdate)" "refused This update file is damaged." "a file that isn't there"
mkdir -p $TMPROOT/empty-home
eq "$(CU_HOME=$TMPROOT/empty-home cu $TMPROOT/upd/good.bdupdate)" \
   "refused Briefing Dashboard is not installed yet. Double-click Install Briefing Dashboard." "not installed"
[[ -z "$(ls -A $TMPROOT/empty-home)" ]] || ERRS+=("wrote into a home that isn't installed")
$EXE --check-update >/dev/null 2>&1; eq $? 2 "no file: exit code"
$EXE --check-update a b >/dev/null 2>&1; eq $? 2 "two files: exit code"
finish

# ---------------------------------------------------------------- package

PR=$TMPROOT/pkgrepo
mkdir -p $PR/app $PR/dist/app
ditto $ROOT/tools $PR/tools
ditto $ROOT/mac $PR/mac
ditto $ROOT/package $PR/package
cp -p $ROOT/install.sh $ROOT/uninstall.sh $PR/
for e in $ROOT/app/*(N); do
  case ${e:t} in config|data|logs|work|updates) continue ;; esac   # never copy dev runtime state
  ditto $e $PR/app/${e:t}
done
rm -f $PR/app/dashboard/data.js $PR/app/update-key.pub
# The package needs a public key (section 24): a temp pair, never the real one.
env -i HOME=$TMPROOT/keyhome PATH=/usr/bin:/bin BRIEFING_UPDATE_KEY=$TMPROOT/keys/pkg.pem \
  /bin/zsh $PR/tools/make-update-key.sh >/dev/null 2>&1 || print -r -- "note: couldn't make the temp key pair"
ditto $APP "$PR/dist/app/$NAME.app"
touch "$PR/dist/app/$NAME.app/Contents/MacOS/BriefingDashboard"   # built after its source
ZIP="$PR/dist/$NAME.zip"
UNZ=$TMPROOT/unzipped
PF="$UNZ/$NAME/Files (don't open)"

begin "make-package puts the signed app, VERSION and the public key in the package, where install.sh looks for them"
out=$(zsh $PR/tools/make-package.sh 2>&1); code=$?
eq $code 0 "exit code ($out)"
[[ -f $ZIP ]] || ERRS+=("no zip")
ditto -x -k $ZIP $UNZ 2>/dev/null || ERRS+=("unzip failed")
ok codesign --verify --strict "$PF/dist/app/$NAME.app"
ok cmp "$PF/dist/app/$NAME.app/Contents/MacOS/BriefingDashboard" $EXE
for f in "Start here.html" "Install Briefing Dashboard.command" "Uninstall Briefing Dashboard.command" "Files (don't open)/install.sh" \
         "Files (don't open)/uninstall.sh" "Files (don't open)/app/dashboard/index.html" "Files (don't open)/app/bin/apply-update.sh"; do
  [[ -e "$UNZ/$NAME/$f" ]] || ERRS+=("missing $f")
done
ok cmp "$PF/app/VERSION" $ROOT/app/VERSION
ok cmp "$PF/app/update-key.pub" $PR/app/update-key.pub
[[ ! -e "$PF/app/dashboard/data.js" && ! -e "$PF/mac" && ! -e "$PF/tools" ]] || ERRS+=("dev files in the package")
[[ -z $(find $UNZ -name '*.pem') && -z $(grep -rlF 'PRIVATE KEY' $UNZ) ]] || ERRS+=("a private key is in the package")
[[ ! -e $TMPROOT/keyhome/.briefing-dashboard ]] || ERRS+=("the default key folder was used")
finish

begin "the package installs the app from a quarantined copy (AirDrop, download): copy unmarked, signature valid"
U=$TMPROOT/user FB=$TMPROOT/fakebin
mkdir -p $U $FB $TMPROOT/tmp
print -r -- '#!/bin/zsh
[[ $1 == auth && $2 == status ]] && { print -r -- "{\"loggedIn\": true, \"authMethod\": \"claude.ai\"}"; exit 0 }
exit 0' > $FB/claude
for t in launchctl lsregister killall; do print -r -- '#!/bin/zsh
exit 0' > $FB/fake-$t; done
chmod 700 $FB/*
QV="0083;$(printf %x $(date +%s));Safari;$(uuidgen)"
find $UNZ -exec xattr -w com.apple.quarantine "$QV" {} \;
out=$(env -i HOME=$U USER=${USER:-tester} TMPDIR=$TMPROOT/tmp/ LANG=en_US.UTF-8 PATH=$FB:/usr/bin:/bin:/usr/sbin:/sbin \
  BRIEFING_TEST_LAUNCHCTL=$FB/fake-launchctl BRIEFING_TEST_LSREGISTER=$FB/fake-lsregister BRIEFING_TEST_AGENTS_DIR=$U/Library/LaunchAgents \
  BRIEFING_APPS_DIR=$U/Applications BRIEFING_SKIP_DOCK=1 BRIEFING_TEST_DOCK_DOMAIN=$TMPROOT/dock/com.apple.dock BRIEFING_TEST_KILLALL=$FB/fake-killall \
  /bin/zsh "$PF/install.sh" --no-probe --no-helper --no-launchd --no-first-run --no-open 2>&1); code=$?
eq $code 0 "install exit ($(print -r -- $out | tail -3))"
IA="$U/Applications/$NAME.app"
ok codesign --verify --strict $IA
left=$(find $IA -exec sh -c 'xattr -p com.apple.quarantine "$1" >/dev/null 2>&1 && echo "$1"' _ {} \; | head -3)
eq "$left" "" "files still quarantined in the installed app"
has "$out" "[7/10] Adding Briefing Dashboard to your Dock... copied, Dock skipped"
has "$out" "Briefing Dashboard is in ~/Applications. Double-click it there to see your page."
IH="$U/Library/Application Support/BriefingDashboard"
[[ -f "$IH/dashboard/index.html" ]] || ERRS+=("page not installed")
ok cmp $IH/VERSION $ROOT/app/VERSION
ok cmp $IH/update-key.pub $PR/app/update-key.pub
[[ -x $IH/bin/apply-update.sh ]] || ERRS+=("bin/apply-update.sh not installed")
[[ $out != *"Update files won't work"* ]] || ERRS+=("the installer says update files won't work")
[[ ! -e $TMPROOT/dock ]] || ERRS+=("Dock settings touched")
finish

begin "the installed app takes an update file signed with the packaged key"
TK=$TMPROOT/keys/pkg.pem
make_update $TMPROOT/upd/pkg.bdupdate $VERSION $TK
eq "$(CU_HOME=$IH cu $TMPROOT/upd/pkg.bdupdate)" "ok $VERSION" "check with the installed public key"
eq "$(CU_HOME=$IH cu $TMPROOT/upd/good.bdupdate)" "refused This file is not a Briefing Dashboard update from Islam." "another key"
finish

begin "make-package refuses without the app, with an app older than its source, a broken signature or personal files"
mv "$PR/dist/app/$NAME.app" $TMPROOT/aside.app
out=$(zsh $PR/tools/make-package.sh 2>&1); code=$?
(( code != 0 )) || ERRS+=("packaged without the app")
has "$out" "make-package: refusing, the Dock app isn't built. Run: zsh tools/build-app.sh"
mv $TMPROOT/aside.app "$PR/dist/app/$NAME.app"
touch -t 203001010000 $PR/mac/BriefingDashboard.swift
out=$(zsh $PR/tools/make-package.sh 2>&1); code=$?
(( code != 0 )) || ERRS+=("packaged a stale app")
has "$out" "the Dock app is older than mac/BriefingDashboard.swift"
touch -t 203001010001 "$PR/dist/app/$NAME.app/Contents/MacOS/BriefingDashboard"
print -r -- extra > "$PR/dist/app/$NAME.app/Contents/Resources/added.txt"
out=$(zsh $PR/tools/make-package.sh 2>&1); code=$?
(( code != 0 )) || ERRS+=("packaged an app with a broken signature")
has "$out" "the Dock app's signature isn't valid"
rm -f "$PR/dist/app/$NAME.app/Contents/Resources/added.txt"
out=$(zsh $PR/tools/make-package.sh 2>&1); code=$?
eq $code 0 "exit code once fixed ($out)"
for leak in app/prompt/run-x.jsonl app/lib/store.json app/dashboard/data.js; do
  print -r -- '{}' > $PR/$leak
  out=$(zsh $PR/tools/make-package.sh 2>&1); code=$?
  if [[ $leak == app/dashboard/data.js ]]; then
    eq $code 0 "data.js next to the page is left out, not refused ($out)"
  else
    (( code != 0 )) || ERRS+=("packaged $leak")
    has "$out" "make-package: refusing, personal files in the package"
  fi
  rm -f $PR/$leak
done
finish

# ---------------------------------------------------------------- words he reads

begin "no em-dash in the app source, scripts, Start here page and guides"
for f in mac/BriefingDashboard.swift tools/build-app.sh tools/make-package.sh tools/make-update.sh tools/make-update-key.sh \
         app/bin/apply-update.sh install.sh uninstall.sh "package/Start here.html" docs/HOW-IT-WORKS.md docs/SETUP-GUIDE.md README.md; do
  no_dash $ROOT/$f
done
finish

begin "Start here page and guides: open it from the Dock; Outlook steps for Safari and Chrome"
for f in "package/Start here.html" docs/SETUP-GUIDE.md docs/HOW-IT-WORKS.md; do
  t=$(cat -- $ROOT/$f)
  has "$t" "Dock" $f
  has "$t" "Allow JavaScript from Apple Events" $f
  has "$t" "Show features for web developers" $f
  has "$t" "Developer" $f
  has "$t" "Chrome" $f
  [[ $t != *"Command-D"* ]] || ERRS+=("$f still says to bookmark the page")
done
finish

begin "Start here page and guides: new versions come as one file; Install; the refusal he may see"
for f in "package/Start here.html" docs/SETUP-GUIDE.md docs/HOW-IT-WORKS.md; do
  t=$(cat -- $ROOT/$f)
  has "$t" "Briefing Dashboard Update 1.2.0.bdupdate" $f
  has "$t" "Install Briefing Dashboard update 1.2.0?" $f
  has "$t" "This file is not a Briefing Dashboard update from Islam." $f
  has "$t" "The update could not be installed. Tell Islam." $f
done
finish

print -r -- ""
print -r -- "test-app: $PASS passed, $FAIL failed"
(( FAIL == 0 ))
