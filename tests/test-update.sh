#!/bin/zsh
# Tests for update files (docs/contract.md section 24): tools/make-update-key.sh, tools/make-update.sh,
# tools/make-package.sh --stage and app/bin/apply-update.sh (check and install).
# Safe by construction: everything runs from a temp copy of the repo with a temp HOME, temp keys
# (BRIEFING_UPDATE_KEY), a temp BRIEFING_HOME, BRIEFING_APPS_DIR and BRIEFING_SKIP_DOCK=1, a fake claude,
# and fake launchctl, lsregister, killall and open. The Dock app in the temp copy is a fake: a tiny signed
# program that only waits (built with cc). The real ~/.briefing-dashboard, ~/Applications, Dock,
# installed copy and LaunchAgent are never touched (the last case checks).
# Needs openssl, cc and codesign (dev Mac); node for the hand-made zip cases (skipped without it).
# Usage: zsh tests/test-update.sh

emulate -L zsh
setopt pipe_fail extended_glob
export LC_ALL=en_US.UTF-8

ROOT=${0:A:h:h}
TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/briefing-test-update.XXXXXX") || exit 1
TMPROOT=${TMPROOT:A}
typeset -a BG_PIDS
trap 'kill ${BG_PIDS[@]} 2>/dev/null; chmod -R u+w "$TMPROOT" 2>/dev/null; rm -rf "$TMPROOT"' EXIT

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
mode() { stat -f %Lp "$1" 2>/dev/null }
no_dash() { [[ "$1" != *$'\xe2\x80\x94'* ]] || ERRS+=("output has an em-dash") }
sum() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1 }

NAME="Briefing Dashboard"
NOT_OURS="This file is not a Briefing Dashboard update from Islam."
OLDER="This update is older than the version you have."
DAMAGED="This update file is damaged."
BUSY="An update is already being installed. Wait a minute, then try again."
V=$(<$ROOT/app/VERSION)

# What must never change: the real key folder, Dock app, installed copy and schedule (read only here).
REAL_SUPPORT="$HOME/Library/Application Support/BriefingDashboard"
real_state() {
  local p
  for p in "$HOME/.briefing-dashboard" "$HOME/Applications/$NAME.app" "$HOME/Applications/$NAME.app/Contents/MacOS/BriefingDashboard" \
           "$REAL_SUPPORT/bin" "$REAL_SUPPORT/VERSION" "$REAL_SUPPORT/update-key.pub" "$REAL_SUPPORT/updates" \
           "$HOME/Library/LaunchAgents/com.briefingdashboard.refresh.plist"; do
    if [[ -e $p ]]; then print -r -- "$p $(stat -f '%m %z' $p)"; else print -r -- "$p absent"; fi
  done
}
REAL_BEFORE=$(real_state)

# ---------------------------------------------------------------- fakes and the temp repo

U=$TMPROOT/user FB=$TMPROOT/fakebin CALLS=$TMPROOT/calls RT=$TMPROOT/repo KEYS=$TMPROOT/keys
mkdir -p $U $FB $CALLS $TMPROOT/tmp $KEYS $RT/app $RT/dist/app $TMPROOT/files
chmod 700 $KEYS
KEY=$KEYS/signing.pem
KEY2=$KEYS/other.pem

cat > $FB/claude <<'EOF'
#!/bin/zsh
print -r -- "$*" >> "$FAKE_CALLS/claude.log"
[[ $1 == auth && $2 == status ]] && { print -r -- '{"loggedIn": true, "authMethod": "claude.ai"}'; exit 0 }
exit 0
EOF
for t in launchctl lsregister killall open; do
  print -r -- "#!/bin/zsh
print -r -- \"\${(j:|:)@}\" >> \"\$FAKE_CALLS/$t.log\"
exit 0" > $FB/fake-$t
done
chmod 700 $FB/*

ditto $ROOT/tools $RT/tools
ditto $ROOT/mac $RT/mac
ditto $ROOT/package $RT/package
cp -p $ROOT/install.sh $ROOT/uninstall.sh $RT/
for e in $ROOT/app/*(N); do
  case ${e:t} in config|data|logs|work|updates) continue ;; esac   # never copy dev runtime state
  ditto $e $RT/app/${e:t}
done
rm -f $RT/app/dashboard/data.js $RT/app/update-key.pub   # the tests make their own key pair

print -r -- '#include <unistd.h>
int main(void) { sleep(120); return 0; }' > $TMPROOT/fakeapp.c
make_fake_app() { # FOLDER [NOTE]: the Dock app as build-app.sh leaves it, faked (same name, id, program name)
  local a="$1/$NAME.app"
  rm -rf -- $a
  mkdir -p "$a/Contents/MacOS" "$a/Contents/Resources" || return 1
  print -r -- '<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.briefingdashboard.app</string>
<key>CFBundleExecutable</key><string>BriefingDashboard</string>
<key>CFBundleName</key><string>Briefing Dashboard</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>' > "$a/Contents/Info.plist"
  print -r -- "${2:-fake resource}" > "$a/Contents/Resources/note.txt"
  cc -o "$a/Contents/MacOS/BriefingDashboard" $TMPROOT/fakeapp.c 2>/dev/null || return 1
  codesign --force --sign - "$a" >/dev/null 2>&1
}
make_fake_app $RT/dist/app || print -r -- "note: couldn't build the fake Dock app (is cc missing?): most cases will fail"
touch "$RT/dist/app/$NAME.app/Contents/MacOS/BriefingDashboard"   # built after its source and VERSION

# Every command runs with a clean environment: temp HOME and TMPDIR, the fake claude first on PATH, fake
# launchd tools, the Dock app into a temp folder with the Dock skipped, a fake open, the temp signing key.
run_env() {
  env -i HOME=$U USER=${USER:-tester} LOGNAME=${LOGNAME:-tester} TMPDIR=$TMPROOT/tmp/ LANG=en_US.UTF-8 \
    PATH=$FB:/usr/bin:/bin:/usr/sbin:/sbin \
    BRIEFING_TEST_LAUNCHCTL=$FB/fake-launchctl BRIEFING_TEST_LSREGISTER=$FB/fake-lsregister \
    BRIEFING_TEST_AGENTS_DIR=$U/Library/LaunchAgents BRIEFING_APPS_DIR=$U/Applications BRIEFING_SKIP_DOCK=1 \
    BRIEFING_TEST_DOCK_DOMAIN=$TMPROOT/dock-unused/com.apple.dock BRIEFING_TEST_KILLALL=$FB/fake-killall \
    BRIEFING_TEST_OPEN=$FB/fake-open BRIEFING_UPDATE_KEY=${TEST_KEY:-$KEY} FAKE_CALLS=$CALLS \
    BRIEFING_HOME=${TEST_HOME:-} BRIEFING_TEST_KEEP_WORK=${TEST_KEEP:-} "$@"
}
tmp_left() { local -a l; l=($TMPROOT/tmp/briefing-update.*(DN)); print -r -- ${#l} }

# Hand-made update files. wrap OUT VERSION PAYLOAD_ZIP [KEY|-] [SIG_FILE]: the outer zip around a payload
# (signed with KEY, or SIG_FILE as the signature). craft OUT VERSION DIR [KEY]: the same from a folder.
wrap() {
  local out=$1 v=$2 pz=$3 key=${4:-$KEY} sig=${5:-} w
  w=$(mktemp -d $TMPROOT/wrap.XXXXXX) || return 1
  mkdir -p $w/out && cp $pz $w/out/payload.zip || return 1
  if [[ -n $sig ]]; then cp $sig $w/out/payload.sig
  else /usr/bin/openssl dgst -sha256 -sign $key -out $w/out/payload.sig $w/out/payload.zip || return 1; fi
  print -r -- $v > $w/out/version
  rm -f -- $out
  ditto -c -k --norsrc --noextattr --noqtn $w/out $out
}
craft() {
  local out=$1 v=$2 dir=$3 key=${4:-$KEY} w
  w=$(mktemp -d $TMPROOT/craft.XXXXXX) || return 1
  ditto -c -k --norsrc --noextattr --noqtn $dir $w/payload.zip || return 1
  wrap $out $v $w/payload.zip $key
}
# mini DIR VERSION [INSTALLER_BODY]: a small payload folder (install.sh and app/VERSION).
mini() {
  rm -rf -- $1; mkdir -p $1/app || return 1
  print -r -- $2 > $1/app/VERSION
  print -r -- "#!/bin/zsh
${3:-exit 0}" > $1/install.sh
  chmod 755 $1/install.sh
}

# A stored zip with any entry names, modes and duplicates (to build what ditto and zip refuse to).
cat > $TMPROOT/mkzip.js <<'EOF'
// node mkzip.js OUT.zip NAME=SRCFILE[:MODE] ...  MODE octal (120755 = a link whose target is the data)
const fs = require('fs');
const T = Array.from({length: 256}, (_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
const crc32 = b => { let c = 0xffffffff; for (const x of b) c = T[(c ^ x) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
const [out, ...specs] = process.argv.slice(2);
const local = [], central = []; let off = 0;
for (const spec of specs) {
  const i = spec.lastIndexOf('='); let rest = spec.slice(i + 1), mode = 0o100644;
  const name = spec.slice(0, i), m = rest.match(/^(.*):([0-7]{6})$/);
  if (m) { rest = m[1]; mode = parseInt(m[2], 8); }
  const data = rest === '' ? Buffer.alloc(0) : fs.readFileSync(rest), nb = Buffer.from(name, 'utf8'), crc = crc32(data);
  const h = Buffer.alloc(30); h.writeUInt32LE(0x04034b50, 0); h.writeUInt16LE(20, 4); h.writeUInt16LE(0x800, 6);
  h.writeUInt32LE(crc, 14); h.writeUInt32LE(data.length, 18); h.writeUInt32LE(data.length, 22); h.writeUInt16LE(nb.length, 26);
  local.push(h, nb, data);
  const c = Buffer.alloc(46); c.writeUInt32LE(0x02014b50, 0); c.writeUInt16LE(0x031e, 4); c.writeUInt16LE(20, 6); c.writeUInt16LE(0x800, 8);
  c.writeUInt32LE(crc, 16); c.writeUInt32LE(data.length, 20); c.writeUInt32LE(data.length, 24); c.writeUInt16LE(nb.length, 28);
  c.writeUInt32LE((mode << 16) >>> 0, 38); c.writeUInt32LE(off, 42);
  central.push(c, nb); off += 30 + nb.length + data.length;
}
const cd = Buffer.concat(central), e = Buffer.alloc(22); e.writeUInt32LE(0x06054b50, 0);
e.writeUInt16LE(specs.length, 8); e.writeUInt16LE(specs.length, 10); e.writeUInt32LE(cd.length, 12); e.writeUInt32LE(off, 16);
fs.writeFileSync(out, Buffer.concat([...local, cd, e]));
EOF
integer HAVE_NODE=0
command -v node >/dev/null 2>&1 && HAVE_NODE=1
mkzip() { node $TMPROOT/mkzip.js "$@" }

# ---------------------------------------------------------------- syntax

begin "zsh -n on the update scripts"
for f in app/bin/apply-update.sh tools/make-update.sh tools/make-update-key.sh tools/make-package.sh tools/build-app.sh; do
  ok zsh -n $ROOT/$f
done
finish

# ---------------------------------------------------------------- the key pair

RK=$TMPROOT/keyrepo U2=$TMPROOT/user2
mkdir -p $RK/app $U2
ditto $ROOT/tools $RK/tools
begin "make-update-key.sh makes the pair: private key 600 in a 700 folder under ~/.briefing-dashboard, public key in app/"
out=$(env -i HOME=$U2 PATH=/usr/bin:/bin:/usr/sbin:/sbin TMPDIR=$TMPROOT/tmp/ /bin/zsh $RK/tools/make-update-key.sh 2>&1); code=$?
eq $code 0 "exit code ($out)"
PK=$U2/.briefing-dashboard/update-signing-key.pem
[[ -f $PK ]] || ERRS+=("no private key at the default place")
eq "$(mode $PK)" 600 "private key mode"
eq "$(mode ${PK:h})" 700 "key folder mode"
eq "$(head -1 $RK/app/update-key.pub)" "-----BEGIN PUBLIC KEY-----" "public key first line"
hasnt "$(cat $RK/app/update-key.pub)" "PRIVATE" "public key"
eq "$(/usr/bin/openssl pkey -in $PK -pubout 2>/dev/null)" "$(cat $RK/app/update-key.pub)" "public key matches the private key"
has "$(/usr/bin/openssl pkey -in $PK -noout -text 2>/dev/null | head -1)" "Private-Key: (3072 bit)" "key size"
has "$out" "Private key: ~/.briefing-dashboard/update-signing-key.pem"
has "$out" "Public key:  app/update-key.pub"
leftover=(${PK:h}/.update-key.*(DN) $RK/app/*.tmp(DN)); (( ${#leftover} == 0 )) || ERRS+=("left-over temp files: $leftover")
no_dash "$out"
finish

begin "make-update-key.sh refuses to overwrite a private key, a link there, or a key inside the repo"
before_key=$(sum $PK) before_pub=$(sum $RK/app/update-key.pub)
out=$(env -i HOME=$U2 PATH=/usr/bin:/bin /bin/zsh $RK/tools/make-update-key.sh 2>&1); code=$?
(( code != 0 )) || ERRS+=("overwrote the private key")
has "$out" "make-update-key: refusing, a private key already exists at"
eq "$(sum $PK)" $before_key "private key"
eq "$(sum $RK/app/update-key.pub)" $before_pub "public key"
ln -s /nowhere $TMPROOT/link.pem
out=$(env -i HOME=$U2 PATH=/usr/bin:/bin BRIEFING_UPDATE_KEY=$TMPROOT/link.pem /bin/zsh $RK/tools/make-update-key.sh 2>&1); code=$?
(( code != 0 )) || ERRS+=("wrote through a link")
[[ ! -e /nowhere ]] || ERRS+=("followed the link")
out=$(env -i HOME=$U2 PATH=/usr/bin:/bin BRIEFING_UPDATE_KEY=$RK/app/in-repo.pem /bin/zsh $RK/tools/make-update-key.sh 2>&1); code=$?
(( code != 0 )) || ERRS+=("made a key inside the repo")
has "$out" "the private key can't be inside the repo"
[[ ! -e $RK/app/in-repo.pem ]] || ERRS+=("key file created in the repo")
eq "$(sum $RK/app/update-key.pub)" $before_pub "public key after the refusals"
finish

# The pair the rest of the tests use (BRIEFING_UPDATE_KEY), and a second, unrelated key.
run_env /bin/zsh $RT/tools/make-update-key.sh >/dev/null 2>&1 || print -r -- "note: couldn't make the test key pair"
/usr/bin/openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out $KEY2 >/dev/null 2>&1
touch "$RT/dist/app/$NAME.app/Contents/MacOS/BriefingDashboard"

# ---------------------------------------------------------------- the update file

GOOD=$TMPROOT/files/good.bdupdate
OUTF="$RT/dist/$NAME Update $V.bdupdate"
begin "make-update.sh builds dist/Briefing Dashboard Update <version>.bdupdate: payload.zip, payload.sig, version"
out=$(run_env /bin/zsh $RT/tools/make-update.sh 2>&1); code=$?
eq $code 0 "exit code ($out)"
has "$out" "$OUTF ("
has "$out" "version $V, signed and checked)"
[[ -f $OUTF ]] && cp $OUTF $GOOD
eq "$(unzip -Z1 $OUTF 2>/dev/null | sort | tr '\n' ' ')" "payload.sig payload.zip version " "entries"
W=$TMPROOT/good-parts; mkdir -p $W
for n in payload.zip payload.sig version; do unzip -p $OUTF $n > $W/$n 2>/dev/null; done
eq "$(cat $W/version)" $V "version file"
eq "$(wc -l < $W/version | tr -d ' ')" 1 "version file lines"
eq "$(/usr/bin/openssl dgst -sha256 -verify $RT/app/update-key.pub -signature $W/payload.sig $W/payload.zip 2>&1)" "Verified OK" "signature"
pl=$(unzip -Z1 $W/payload.zip 2>/dev/null)
for f in install.sh uninstall.sh app/VERSION app/update-key.pub app/config.default app/bin/apply-update.sh app/bin/refresh.sh \
         app/dashboard/index.html "dist/app/$NAME.app/Contents/MacOS/BriefingDashboard"; do
  (( ${${(f)pl}[(Ie)$f]} )) || ERRS+=("payload has no $f")
done
for bad in '(^|/)(data|logs|work|updates|config)/' '(^|/)(config|data\.js|store\.json|page-token)$' '\.(pem|jsonl|bdupdate)$' '^(mac|tools|tests|package)/'; do
  [[ -z $(print -r -- $pl | grep -E $bad) ]] || ERRS+=("payload has $(print -r -- $pl | grep -E $bad | head -2 | tr '\n' ' ')")
done
mkdir -p $TMPROOT/good-payload && ditto -x -k $W/payload.zip $TMPROOT/good-payload
[[ -z $(grep -rlF 'PRIVATE KEY' $TMPROOT/good-payload $W/version 2>/dev/null) ]] || ERRS+=("a private key is in the update")
ok cmp $TMPROOT/good-payload/app/update-key.pub $RT/app/update-key.pub
ok codesign --verify --strict "$TMPROOT/good-payload/dist/app/$NAME.app"
[[ -x $TMPROOT/good-payload/app/bin/apply-update.sh ]] || ERRS+=("apply-update.sh is not executable in the payload")
eq "$(tmp_left)" 0 "temp folders left"
no_dash "$out"
finish

begin "the payload is exactly the package's \"Files (don't open)\" folder"
out=$(run_env /bin/zsh $RT/tools/make-package.sh 2>&1); code=$?
eq $code 0 "make-package exit ($out)"
pkg=$(unzip -Z1 "$RT/dist/$NAME.zip" 2>/dev/null | grep -v '/$' | sed -n "s|^$NAME/Files (don't open)/||p" | sort)
eq "$(print -r -- $pl | grep -v '/$' | sort)" "$pkg" "payload files vs package files"
unzip -Z1 "$RT/dist/$NAME.zip" 2>/dev/null | grep -q "^$NAME/Files (don't open)/app/update-key.pub$" || ERRS+=("package has no app/update-key.pub")
finish

begin "make-update.sh refuses: no key, another key, a key in the repo, a *.pem or a private key in app/, no or bad public key"
before=$(stat -f %m $OUTF)
out=$(TEST_KEY=$TMPROOT/no-such.pem run_env /bin/zsh $RT/tools/make-update.sh 2>&1); (( $? != 0 )) || ERRS+=("built without a key")
has "$out" "make-update: refusing, there is no signing key at"
out=$(TEST_KEY=$KEY2 run_env /bin/zsh $RT/tools/make-update.sh 2>&1); (( $? != 0 )) || ERRS+=("built with another key")
has "$out" "the signing key doesn't match app/update-key.pub"
cp $KEY $RT/tools/inrepo.pem
out=$(TEST_KEY=$RT/tools/inrepo.pem run_env /bin/zsh $RT/tools/make-update.sh 2>&1); (( $? != 0 )) || ERRS+=("built with a key in the repo")
has "$out" "the signing key is inside the repo"
rm -f $RT/tools/inrepo.pem
cp $KEY $RT/app/bin/oops.pem
out=$(run_env /bin/zsh $RT/tools/make-update.sh 2>&1); (( $? != 0 )) || ERRS+=("packaged a .pem")
has "$out" "make-package: refusing, a key file (*.pem) is in the package"
rm -f $RT/app/bin/oops.pem
cp $KEY $RT/app/prompt/notes.txt
out=$(run_env /bin/zsh $RT/tools/make-update.sh 2>&1); (( $? != 0 )) || ERRS+=("packaged a private key")
has "$out" "make-package: refusing, a private key is in the package"
rm -f $RT/app/prompt/notes.txt
mv $RT/app/update-key.pub $TMPROOT/pub.aside
out=$(run_env /bin/zsh $RT/tools/make-update.sh 2>&1); (( $? != 0 )) || ERRS+=("built without app/update-key.pub")
has "$out" "app/update-key.pub is missing"
out=$(run_env /bin/zsh $RT/tools/make-package.sh 2>&1); (( $? != 0 )) || ERRS+=("packaged without app/update-key.pub")
has "$out" "make-package: refusing, app/update-key.pub is missing"
cp $KEY $RT/app/update-key.pub
out=$(run_env /bin/zsh $RT/tools/make-package.sh 2>&1); (( $? != 0 )) || ERRS+=("packaged a private key as the public key")
has "$out" "app/update-key.pub is not a public key"
mv -f $TMPROOT/pub.aside $RT/app/update-key.pub
eq "$(stat -f %m $OUTF)" $before "the earlier update file was replaced by a refused run"
eq "$(tmp_left)" 0 "temp folders left"
finish

# ---------------------------------------------------------------- check

CH="$TMPROOT/Check Home/BriefingDashboard"   # BRIEFING_HOME with a space
mkdir -p $CH && ditto $RT/app/bin $CH/bin && cp $RT/app/update-key.pub $RT/app/config.default $CH/ && print -r -- $V > $CH/VERSION
chk() { TEST_HOME=$CH run_env /bin/zsh $CH/bin/apply-update.sh check "$@" 2>/dev/null }
F=$TMPROOT/files
next_v=$(print -r -- $V | awk -F. '{ printf "%d.%d.%d", $1, $2, $3 + 1 }')

begin "check: a good file is ok, with the same version installed, with none, and with an older one"
out=$(chk $GOOD); code=$?
eq "$out" "ok $V" "same version"; eq $code 0 "exit code"
rm $CH/VERSION
eq "$(chk $GOOD)" "ok $V" "no VERSION installed"
print -r -- 0.0.1 > $CH/VERSION
eq "$(chk $GOOD)" "ok $V" "older version installed"
print -r -- $V > $CH/VERSION
cp $GOOD "$F/name with spaces.bdupdate"
eq "$(chk "$F/name with spaces.bdupdate")" "ok $V" "file name with spaces"
finish

begin "check: older than the installed version is refused; versions compare as numbers"
print -r -- 9.0.0 > $CH/VERSION
out=$(chk $GOOD); code=$?
eq "$out" "refused $OLDER"; eq $code 1 "exit code"
mini $TMPROOT/m-old 1.9.10 && craft $F/old.bdupdate 1.9.10 $TMPROOT/m-old
print -r -- 1.10.0 > $CH/VERSION
eq "$(chk $F/old.bdupdate)" "refused $OLDER" "1.9.10 under 1.10.0"
print -r -- 1.9.9 > $CH/VERSION
eq "$(chk $F/old.bdupdate)" "ok 1.9.10" "1.9.10 over 1.9.9"
print -r -- $V > $CH/VERSION
finish

begin "check: wrong signature, another key's signature, missing payload.sig, no public key: not from Islam"
head -c 384 /dev/urandom > $TMPROOT/random.sig
wrap $F/badsig.bdupdate $V $W/payload.zip - $TMPROOT/random.sig
eq "$(chk $F/badsig.bdupdate)" "refused $NOT_OURS" "random signature"
wrap $F/otherkey.bdupdate $V $W/payload.zip $KEY2
eq "$(chk $F/otherkey.bdupdate)" "refused $NOT_OURS" "another key"
mkdir -p $TMPROOT/nosig && cp $W/payload.zip $W/version $TMPROOT/nosig/
ditto -c -k --norsrc --noextattr $TMPROOT/nosig $F/nosig.bdupdate
eq "$(chk $F/nosig.bdupdate)" "refused $NOT_OURS" "no payload.sig"
: > $TMPROOT/empty.sig
wrap $F/emptysig.bdupdate $V $W/payload.zip - $TMPROOT/empty.sig
eq "$(chk $F/emptysig.bdupdate)" "refused $NOT_OURS" "empty payload.sig"
mv $CH/update-key.pub $TMPROOT/chpub.aside
eq "$(chk $GOOD)" "refused $NOT_OURS" "no update-key.pub installed"
mv $TMPROOT/chpub.aside $CH/update-key.pub
finish

begin "check: extra files in the outer zip, a .bdupdate that is not a zip, a cut-off file, over 50 MB, another extension"
mkdir -p $TMPROOT/extra && cp $W/payload.zip $W/payload.sig $W/version $TMPROOT/extra/ && print -r -- hi > $TMPROOT/extra/readme.txt
ditto -c -k --norsrc --noextattr $TMPROOT/extra $F/extra.bdupdate
eq "$(chk $F/extra.bdupdate)" "refused $NOT_OURS" "extra file"
mkdir -p $TMPROOT/extra2/sub && cp $W/payload.zip $W/payload.sig $W/version $TMPROOT/extra2/sub/
ditto -c -k --norsrc --noextattr $TMPROOT/extra2 $F/nested.bdupdate
eq "$(chk $F/nested.bdupdate)" "refused $NOT_OURS" "files in a folder"
print -r -- "not a zip" > $F/text.bdupdate
eq "$(chk $F/text.bdupdate)" "refused $DAMAGED" "not a zip"
head -c $(( $(stat -f %z $GOOD) / 2 )) $GOOD > $F/cut.bdupdate
eq "$(chk $F/cut.bdupdate)" "refused $DAMAGED" "cut-off file"
: > $F/empty.bdupdate
eq "$(chk $F/empty.bdupdate)" "refused $DAMAGED" "empty file"
dd if=/dev/zero of=$F/big.bdupdate bs=1 count=0 seek=$(( 50 * 1024 * 1024 + 1 )) 2>/dev/null
SECONDS=0
eq "$(chk $F/big.bdupdate)" "refused $NOT_OURS" "over 50 MB"
(( SECONDS < 5 )) || ERRS+=("the size check took ${SECONDS}s (it should refuse before reading)")
cp $GOOD $F/good.zip
eq "$(chk $F/good.zip)" "refused $NOT_OURS" "another extension"
eq "$(chk $F/missing.bdupdate)" "refused $NOT_OURS" "a file that isn't there"
mkdir -p $F/folder.bdupdate
eq "$(chk $F/folder.bdupdate)" "refused $NOT_OURS" "a folder"
finish

begin "check: a version line that is malformed or differs from the payload's app/VERSION"
for bad in "1.1" "1.1.0-beta" "v1.1.0" "" "1.1.0 1.1.0" "12345.0.0"; do
  wrap $F/badv.bdupdate "$bad" $W/payload.zip
  eq "$(chk $F/badv.bdupdate)" "refused $NOT_OURS" "version [$bad]"
done
wrap $F/mismatch.bdupdate 9.9.9 $W/payload.zip
eq "$(chk $F/mismatch.bdupdate)" "refused $NOT_OURS" "outer 9.9.9, payload $V"
mini $TMPROOT/m-nov 1.2.3 && rm $TMPROOT/m-nov/app/VERSION
craft $F/noinner.bdupdate 1.2.3 $TMPROOT/m-nov
eq "$(chk $F/noinner.bdupdate)" "refused $NOT_OURS" "payload without app/VERSION"
mini $TMPROOT/m-noinst 1.2.3 && rm $TMPROOT/m-noinst/install.sh
craft $F/noinst.bdupdate 1.2.3 $TMPROOT/m-noinst
eq "$(chk $F/noinst.bdupdate)" "refused $NOT_OURS" "payload without install.sh"
finish

if (( HAVE_NODE )); then
  begin "check: outer zips with .., an absolute path, a link, a duplicate or a misnamed entry are refused"
  cp $W/payload.zip $TMPROOT/p.zip; cp $W/payload.sig $TMPROOT/p.sig; cp $W/version $TMPROOT/v.txt
  P=$TMPROOT/p.zip S=$TMPROOT/p.sig VV=$TMPROOT/v.txt
  typeset -A outer
  outer=(
    dotdot "../payload.zip=$P payload.sig=$S version=$VV"
    absolute "/payload.zip=$P payload.sig=$S version=$VV"
    link "payload.zip=$P:120755 payload.sig=$S version=$VV"
    duplicate "payload.zip=$P payload.zip=$P payload.sig=$S version=$VV"
    subfolder "x/payload.zip=$P payload.sig=$S version=$VV"
    case "PAYLOAD.ZIP=$P payload.sig=$S version=$VV"
  )
  for k in ${(k)outer}; do
    mkzip $F/o-$k.bdupdate ${=outer[$k]} || ERRS+=("test setup: mkzip $k")
    eq "$(chk $F/o-$k.bdupdate)" "refused $NOT_OURS" "outer $k"
  done
  mkzip $F/o-ok.bdupdate "payload.zip=$P" "payload.sig=$S" "version=$VV"
  eq "$(chk $F/o-ok.bdupdate)" "ok $V" "the same three entries, hand-made"
  finish

  begin "check: a signed payload with .., an absolute path, a link or odd characters in an entry is still refused"
  print -r -- $V > $TMPROOT/iv.txt; print -r -- '#!/bin/zsh' > $TMPROOT/is.txt
  typeset -A inner
  inner=(
    dotdot "../evil.sh=$TMPROOT/is.txt"
    deep "app/../../evil.sh=$TMPROOT/is.txt"
    absolute "/tmp/evil.sh=$TMPROOT/is.txt"
    link "app/bin/link=$TMPROOT/iv.txt:120755"
    backslash 'app\evil.sh='$TMPROOT/is.txt
    newline "$(print -n 'a\nb')=$TMPROOT/is.txt"
    dot "./install2.sh=$TMPROOT/is.txt"
  )
  for k in ${(k)inner}; do
    mkzip $TMPROOT/inner-$k.zip "install.sh=$TMPROOT/is.txt" "app/VERSION=$TMPROOT/iv.txt" "${inner[$k]}" || ERRS+=("test setup: mkzip $k")
    wrap $F/i-$k.bdupdate $V $TMPROOT/inner-$k.zip
    eq "$(chk $F/i-$k.bdupdate)" "refused $NOT_OURS" "payload $k"
  done
  mkzip $TMPROOT/inner-ok.zip "install.sh=$TMPROOT/is.txt" "app/VERSION=$TMPROOT/iv.txt"
  wrap $F/i-ok.bdupdate $V $TMPROOT/inner-ok.zip
  eq "$(chk $F/i-ok.bdupdate)" "ok $V" "the same payload without the bad entry"
  finish
else
  skip "check: hand-made outer zips" "node is missing"
  skip "check: hand-made payloads" "node is missing"
fi

begin "check: refused while another update holds the lock; a dead or old lock doesn't count"
sleep 60 &
live=$!; BG_PIDS+=($live)
mkdir -p $CH/updates/.lock && print -r -- $live > $CH/updates/.lock/pid
eq "$(chk $GOOD)" "refused $BUSY" "live lock"
print -r -- 999999 > $CH/updates/.lock/pid
eq "$(chk $GOOD)" "ok $V" "dead lock"
print -r -- $live > $CH/updates/.lock/pid
touch -t 202001010000 $CH/updates/.lock
eq "$(chk $GOOD)" "ok $V" "lock older than 30 minutes"
rm -f $CH/updates/.lock/pid; touch $CH/updates/.lock
eq "$(chk $GOOD)" "refused $BUSY" "lock just made, pid not written yet"
rm -rf $CH/updates
kill $live 2>/dev/null
finish

begin "check: wrong usage exits 2"
for a in "" "check" "install" "bogus $GOOD" "check $GOOD extra"; do
  TEST_HOME=$CH run_env /bin/zsh $CH/bin/apply-update.sh ${=a} >/dev/null 2>&1
  eq $? 2 "args [$a]"
done
finish

begin "check unpacks and runs nothing: the signature is checked first, the payload is only listed"
mini $TMPROOT/m-mark 1.2.3 "print -r -- ran > '$TMPROOT/ran-marker'"
craft $F/mark-otherkey.bdupdate 1.2.3 $TMPROOT/m-mark $KEY2
craft $F/mark-good.bdupdate 1.2.3 $TMPROOT/m-mark
for f in mark-otherkey mark-good; do
  err=$(TEST_HOME=$CH TEST_KEEP=1 run_env /bin/zsh $CH/bin/apply-update.sh check $F/$f.bdupdate 2>&1 >/dev/null)
  wk=${err#apply-update: work folder }
  if [[ -d $wk ]]; then
    got=(${(o)$(cd $wk && print -l *(DN))})
    if [[ $f == mark-otherkey ]]; then eq "${(j: :)got}" "payload.sig payload.zip update.zip version" "work folder ($f)"
    else eq "${(j: :)got}" "inner-version payload.sig payload.zip update.zip version" "work folder ($f)"; fi
    rm -rf -- $wk
  else
    ERRS+=("no work folder reported for $f ($err)")
  fi
done
[[ ! -e $TMPROOT/ran-marker ]] || ERRS+=("check ran the payload's install.sh")
eq "$(tmp_left)" 0 "temp folders left"
eq "$(ls -A $CH | LC_ALL=C sort | tr '\n' ' ')" "VERSION bin config.default update-key.pub " "check wrote into BRIEFING_HOME"
finish

# ---------------------------------------------------------------- install

IH="$TMPROOT/Install Home/BriefingDashboard"   # BRIEFING_HOME with a space, not the normal place
AD="$U/Applications/$NAME.app"
inst_upd() { TEST_HOME=$IH run_env /bin/zsh $IH/bin/apply-update.sh install "$@" 2>&1 }
log_lines() { [[ -f $IH/logs/update.log ]] && wc -l < $IH/logs/update.log | tr -d ' ' || print 0 }
TIME_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2} '

# The installed version: the real installer from the temp repo, then his data on top.
out=$(run_env /bin/zsh $RT/install.sh --home $IH --no-probe --no-first-run --no-open 2>&1) \
  || print -r -- "note: the first install failed: $(print -r -- $out | tail -3)"
mkdir -p $IH/data $IH/logs
print -r -- '{"keep":true,"items":[{"title":"مرحبا"}]}' > $IH/data/store.json
print -r -- 'window.BRIEFING_DATA = {"keep":true};' > $IH/data/data.js
cp $IH/data/data.js $IH/dashboard/data.js
print -r -- 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef > $IH/data/page-token
print -r -- '{"sources":{"gmail":false}}' > $IH/data/settings.json
print -r -- 'MODEL="opus"' >> $IH/config
print -r -- 'old run' > $IH/logs/run-20261112-090000.jsonl
chmod 600 $IH/data/* $IH/logs/* $IH/config
typeset -A KEPT
snap_kept() { local f; KEPT=(); for f in data/store.json data/data.js data/page-token data/settings.json config logs/run-20261112-090000.jsonl; do KEPT[$f]=$(sum $IH/$f); done }
check_kept() { local f; for f in ${(k)KEPT}; do eq "$(sum $IH/$f)" "${KEPT[$f]}" "$f kept"; done }
snap_kept
AGENT=$U/Library/LaunchAgents/com.briefingdashboard.refresh.plist

# The next version: the same repo with a higher version, a new file and a changed Dock app.
R2=$TMPROOT/repo2; ditto $RT $R2
print -r -- $next_v > $R2/app/VERSION
print -r -- "new in $next_v" > $R2/app/prompt/marker-$next_v.txt
make_fake_app $R2/dist/app "fake resource $next_v"
touch "$R2/dist/app/$NAME.app/Contents/MacOS/BriefingDashboard"
U2F=$TMPROOT/files/next.bdupdate
run_env /bin/zsh $R2/tools/make-update.sh >/dev/null 2>&1 && cp "$R2/dist/$NAME Update $next_v.bdupdate" $U2F

begin "install: a newer update installs, keeps data, settings, page token and schedule, logs one line, reopens the app"
[[ -f $IH/bin/apply-update.sh && -f $IH/update-key.pub && $(cat $IH/VERSION 2>/dev/null) == $V ]] || ERRS+=("test setup: no installed version $V")
[[ -f $U2F ]] || ERRS+=("test setup: no update file for $next_v")
agent_before=$(sum $AGENT)
mkdir -p $IH/updates && chmod 700 $IH/updates && cp $U2F $IH/updates/incoming.bdupdate && chmod 600 $IH/updates/incoming.bdupdate
out=$(inst_upd $IH/updates/incoming.bdupdate); code=$?
eq $code 0 "exit code ($out)"
eq "$out" "installed $next_v" "output"
eq "$(cat $IH/VERSION)" $next_v "installed VERSION"
eq "$(cat $IH/prompt/marker-$next_v.txt 2>/dev/null)" "new in $next_v" "new file"
ok cmp $IH/bin/apply-update.sh $R2/app/bin/apply-update.sh
ok cmp $IH/update-key.pub $RT/app/update-key.pub
eq "$(cat "$AD/Contents/Resources/note.txt" 2>/dev/null)" "fake resource $next_v" "Dock app replaced"
ok codesign --verify --strict $AD
check_kept
eq "$(cat $IH/dashboard/data.js)" "$(cat $IH/data/data.js)" "dashboard/data.js"
eq "$(sum $AGENT)" "$agent_before" "schedule (LaunchAgent) content"
eq "$(cat $IH/updates/last-result)" "installed $next_v" "last-result"
eq "$(log_lines)" 1 "update.log lines"
[[ $(cat $IH/logs/update.log) =~ "${TIME_RE}version $next_v installed\$" ]] || ERRS+=("update.log line: $(cat $IH/logs/update.log)")
eq "$(mode $IH/logs/update.log) $(mode $IH/updates) $(mode $IH/updates/last-result)" "600 700 600" "modes"
[[ ! -e $IH/updates/incoming.bdupdate ]] || ERRS+=("the app's copy was not removed")
[[ ! -e $IH/updates/.lock ]] || ERRS+=("lock left")
eq "$(tmp_left)" 0 "temp folders left"
eq "$(cat $CALLS/open.log 2>/dev/null)" "--env|BRIEFING_HOME=$IH|$AD" "reopened (fake open)"
li=$(cat $IH/updates/last-install.log 2>/dev/null)
has "$li" "[5/10] Checking Gmail, Google Calendar and Outlook in Claude (about 30 seconds)... skipped" "installer output"
has "$li" "[9/10] Running the first update... skipped" "installer output"
has "$li" "[10/10] Opening Briefing Dashboard... skipped" "installer output"
has "$li" "All set." "installer output"
eq "$(cat $CALLS/launchctl.log 2>/dev/null)" "bootout|gui/$(id -u)/com.briefingdashboard.refresh
bootstrap|gui/$(id -u)|$AGENT" "launchctl (fake, temp agents folder)"
[[ ! -e $CALLS/killall.log && ! -e $TMPROOT/dock-unused ]] || ERRS+=("Dock touched")
eq "$(cat $CALLS/claude.log 2>/dev/null)" "auth status" "claude calls (no first update, no connector check)"
hasnt "$(cat $IH/logs/update.log)" "مرحبا" "update.log (no mail text)"
finish

begin "install: the same version again is allowed; a file outside updates/ is left where it is"
out=$(inst_upd $U2F); code=$?
eq $code 0 "exit code ($out)"
eq "$out" "installed $next_v" "output"
[[ -f $U2F ]] || ERRS+=("the file he passed was deleted")
eq "$(log_lines)" 2 "update.log lines"
check_kept
finish

begin "install: an older update is refused at install time too; nothing changes; the result is recorded"
before_bin=$(sum $IH/bin/apply-update.sh)
out=$(inst_upd $GOOD); code=$?
eq $code 1 "exit code"
eq "$out" "refused $OLDER" "output"
eq "$(cat $IH/VERSION)" $next_v "VERSION"
eq "$(sum $IH/bin/apply-update.sh)" $before_bin "bin/apply-update.sh"
eq "$(cat $IH/updates/last-result)" "failed unknown" "last-result"
[[ $(tail -1 $IH/logs/update.log) =~ "${TIME_RE}version unknown refused \\($OLDER\\)\$" ]] || ERRS+=("update.log line: $(tail -1 $IH/logs/update.log)")
eq "$(cat $CALLS/open.log 2>/dev/null)" "--env|BRIEFING_HOME=$IH|$AD" "reopened, to show the result"
check_kept
finish

begin "install: a wrong signature is refused before anything is unpacked or run"
mini $TMPROOT/m-evil 9.0.0 "print -r -- ran > '$TMPROOT/evil-marker'; exit 0"
craft $F/evil.bdupdate 9.0.0 $TMPROOT/m-evil $KEY2
err=$(TEST_KEEP=1 inst_upd $F/evil.bdupdate); code=$?
eq $code 1 "exit code"
has "$err" "refused $NOT_OURS" "output"
wk=${${(M)${(f)err}:#apply-update: work folder *}#apply-update: work folder }
if [[ -d $wk ]]; then
  [[ ! -e $wk/payload ]] || ERRS+=("the payload was unpacked")
  rm -rf -- $wk
else
  ERRS+=("no work folder reported")
fi
[[ ! -e $TMPROOT/evil-marker ]] || ERRS+=("the payload's install.sh ran")
eq "$(cat $IH/VERSION)" $next_v "VERSION"
mv $IH/update-key.pub $TMPROOT/ihpub.aside
out=$(inst_upd $U2F); code=$?
eq "$out" "refused $NOT_OURS" "no public key installed"
mv $TMPROOT/ihpub.aside $IH/update-key.pub
check_kept
finish

begin "install: an installer that fails midway gets the old version put back; data kept; the result recorded"
v3=$(print -r -- $next_v | awk -F. '{ printf "%d.%d.%d", $1, $2, $3 + 1 }')
mini $TMPROOT/m-fail $v3 "print -r -- \"\$*\" > '$TMPROOT/fail-args'
H=''; while (( \$# )); do [[ \$1 == --home ]] && { H=\$2; shift }; shift; done
print -r -- broken >> \$H/lib/common.js
print -r -- $v3 > \$H/VERSION
rm -rf \$H/dashboard
A=\"\$BRIEFING_APPS_DIR/$NAME.app\"
rm -rf \$A; mkdir -p \$A/Contents/MacOS; print -r -- garbage > \$A/Contents/MacOS/BriefingDashboard
print -r -- 'Problem: test failure'
exit 1"
craft $F/fail.bdupdate $v3 $TMPROOT/m-fail
before_lib=$(sum $IH/lib/common.js) before_page=$(sum $IH/dashboard/index.html) before_app=$(sum $AD/Contents/MacOS/BriefingDashboard)
pid_app=$("$AD/Contents/MacOS/BriefingDashboard" </dev/null >/dev/null 2>&1 & print -r -- $!)
BG_PIDS+=($pid_app)
sleep 0.5
out=$(inst_upd $F/fail.bdupdate); code=$?
eq $code 1 "exit code"
eq "$out" "failed $v3" "output"
eq "$(cat $TMPROOT/fail-args 2>/dev/null)" "--home $IH --no-probe --no-first-run --no-open" "installer arguments"
eq "$(sum $IH/lib/common.js)" $before_lib "lib/common.js put back"
eq "$(cat $IH/VERSION)" $next_v "VERSION put back"
eq "$(sum $IH/dashboard/index.html)" $before_page "dashboard/ put back"
eq "$(cat $IH/dashboard/data.js)" "$(cat $IH/data/data.js)" "dashboard/data.js"
eq "$(sum $AD/Contents/MacOS/BriefingDashboard)" $before_app "Dock app put back"
ok codesign --verify --strict $AD
kill -0 $pid_app 2>/dev/null && ERRS+=("the replaced app copy was not stopped before it was put back")
check_kept
eq "$(cat $IH/updates/last-result)" "failed $v3" "last-result"
[[ $(tail -1 $IH/logs/update.log) =~ "${TIME_RE}version $v3 failed \\(the installer stopped with code 1; details in updates/last-install.log\\)\$" ]] \
  || ERRS+=("update.log line: $(tail -1 $IH/logs/update.log)")
has "$(cat $IH/updates/last-install.log)" "Problem: test failure" "last-install.log"
eq "$(cat $CALLS/open.log 2>/dev/null)" "--env|BRIEFING_HOME=$IH|$AD" "reopened"
has "$(cat $CALLS/lsregister.log 2>/dev/null)" "-f|$IH/helper/Briefing Helper.app" "helper registered again (fake lsregister)"
[[ ! -e $IH/updates/.lock ]] || ERRS+=("lock left")
eq "$(tmp_left)" 0 "temp folders left"
leftover=($IH/*.restore(DN)); (( ${#leftover} == 0 )) || ERRS+=("left-over .restore folders")
finish

begin "install: a second update while one is running is refused, by check and by install"
v4=$(print -r -- $v3 | awk -F. '{ printf "%d.%d.%d", $1, $2, $3 + 1 }')
mini $TMPROOT/m-slow $v4 "sleep 4; exit 0"
craft $F/slow.bdupdate $v4 $TMPROOT/m-slow
TEST_HOME=$IH run_env /bin/zsh $IH/bin/apply-update.sh install $F/slow.bdupdate > $TMPROOT/slow.out 2>&1 &
slow=$!; BG_PIDS+=($slow)
for i in {1..50}; do [[ -f $IH/updates/.lock/pid ]] && break; sleep 0.1; done
[[ -f $IH/updates/.lock/pid ]] || ERRS+=("test setup: the first install never took the lock")
out=$(TEST_HOME=$IH run_env /bin/zsh $IH/bin/apply-update.sh check $U2F 2>&1)
eq "$out" "refused $BUSY" "check during an install"
lines=$(log_lines)
out=$(inst_upd $U2F); code=$?
eq $code 1 "exit code"
eq "$out" "refused $BUSY" "install during an install"
[[ $(tail -1 $IH/logs/update.log) =~ "${TIME_RE}version unknown refused \\(another update was being installed\\)\$" ]] \
  || ERRS+=("update.log line: $(tail -1 $IH/logs/update.log)")
wait $slow
eq "$(cat $TMPROOT/slow.out)" "installed $v4" "the first install"
[[ ! -e $IH/updates/.lock ]] || ERRS+=("lock left")
eq "$(TEST_HOME=$IH run_env /bin/zsh $IH/bin/apply-update.sh check $U2F 2>&1)" "ok $next_v" "check after it finished"
finish

begin "install refuses a folder that is not an install, and the repo's own app folder"
mkdir -p $TMPROOT/not-home
out=$(TEST_HOME=$TMPROOT/not-home run_env /bin/zsh $RT/app/bin/apply-update.sh install $U2F 2>&1); code=$?
eq $code 2 "exit code (not an install)"
eq "$(ls -A $TMPROOT/not-home)" "" "nothing created there"
out=$(TEST_HOME=$RT/app run_env /bin/zsh $RT/app/bin/apply-update.sh install $U2F 2>&1); code=$?
eq $code 2 "exit code (source folder)"
[[ ! -e $RT/app/updates && ! -e $RT/app/logs ]] || ERRS+=("wrote into the repo's app folder")
finish

# ---------------------------------------------------------------- words he reads

begin "no em-dash in the update scripts and their output"
for f in app/bin/apply-update.sh tools/make-update.sh tools/make-update-key.sh tools/make-package.sh; do
  [[ "$(cat -- $ROOT/$f)" != *$'\xe2\x80\x94'* ]] || ERRS+=("$f has an em-dash")
done
for r in "$NOT_OURS" "$OLDER" "$DAMAGED" "$BUSY"; do grep -qF -- "$r" $ROOT/app/bin/apply-update.sh || ERRS+=("reason missing: $r"); done
finish

# ---------------------------------------------------------------- safety

begin "nothing real was touched: ~/.briefing-dashboard, ~/Applications, the installed copy, the schedule"
eq "$(real_state)" "$REAL_BEFORE" "real files"
finish

print -r -- ""
print -r -- "test-update: $PASS passed, $FAIL failed, $SKIP skipped"
(( FAIL == 0 ))
