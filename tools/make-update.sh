#!/bin/zsh
# Builds dist/Briefing Dashboard Update <version>.bdupdate: the one file Islam sends to update the app on
# his head's Mac (docs/contract.md section 24). Dev Mac only. Build the Dock app first (zsh tools/build-app.sh).
# The file is a zip with exactly three files:
#   payload.zip  the same folder tree as "Files (don't open)" in the package (install.sh, uninstall.sh, app/,
#                dist/app/), laid out and leak-checked by tools/make-package.sh --stage
#   payload.sig  openssl dgst -sha256 -sign over payload.zip, with the private key
#   version      app/VERSION, one line
# Before it finishes it checks the finished file with app/bin/apply-update.sh check against app/update-key.pub,
# the same check his Mac makes.
# Private key: ~/.briefing-dashboard/update-signing-key.pem (BRIEFING_UPDATE_KEY overrides it; tests). Make it
# once with zsh tools/make-update-key.sh. It never goes into the repo, the package or the update file.
# Usage: zsh tools/make-update.sh
emulate -L zsh
setopt err_exit pipe_fail
umask 077

REPO=${0:A:h:h}
NAME="Briefing Dashboard"
KEY=${BRIEFING_UPDATE_KEY:-$HOME/.briefing-dashboard/update-signing-key.pem}
KEY=${KEY:a}
PUB=$REPO/app/update-key.pub
OPENSSL=/usr/bin/openssl
refuse() { print -u2 -r -- "make-update: refusing, $1"; exit 1 }

[[ -f $REPO/app/VERSION ]] || refuse "app/VERSION is missing."
VERSION=$(<$REPO/app/VERSION)
[[ $VERSION =~ '^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$' ]] || refuse "app/VERSION must be one line like 1.2.0."
[[ $KEY != $REPO/* ]] || refuse "the signing key is inside the repo ($KEY). Keep it in ~/.briefing-dashboard."
[[ -f $KEY ]] || refuse "there is no signing key at $KEY. Make it once: zsh tools/make-update-key.sh"
[[ -f $PUB ]] || refuse "app/update-key.pub is missing. Make the key pair once: zsh tools/make-update-key.sh"
derived=$($OPENSSL pkey -in $KEY -pubout 2>/dev/null) || refuse "openssl can't read the signing key at $KEY."
[[ $derived == "$(<$PUB)" ]] || refuse "the signing key doesn't match app/update-key.pub, so his Mac would refuse the file."

WORK=$(mktemp -d "${${TMPDIR:-/tmp}%/}/briefing-make-update.XXXXXX")
trap 'rm -rf -- $WORK' EXIT
OUT_NAME="$NAME Update $VERSION.bdupdate"

# 1. The payload: the package's "Files (don't open)" tree, with every package check (app built, signed and
#    up to date, public key present, no private key, no personal files).
zsh $REPO/tools/make-package.sh --stage $WORK/files >/dev/null
mkdir -p -- $WORK/out
ditto -c -k --norsrc --noextattr --noqtn $WORK/files $WORK/out/payload.zip

# 2. The signature and the version.
$OPENSSL dgst -sha256 -sign $KEY -out $WORK/out/payload.sig $WORK/out/payload.zip >/dev/null 2>&1 \
  || refuse "openssl couldn't sign the payload."
print -r -- $VERSION > $WORK/out/version

# 3. The file, then the same check his Mac makes (against the public key, in an empty temp home).
ditto -c -k --norsrc --noextattr --noqtn $WORK/out "$WORK/$OUT_NAME"
mkdir -p -- $WORK/check-home
cp -- $PUB $WORK/check-home/update-key.pub
result=$(BRIEFING_HOME=$WORK/check-home /bin/zsh $REPO/app/bin/apply-update.sh check "$WORK/$OUT_NAME" 2>&1) || true
[[ $result == "ok $VERSION" ]] || refuse "the finished file didn't pass its own check: $result"

mkdir -p -- $REPO/dist
chmod 644 "$WORK/$OUT_NAME"
mv -f -- "$WORK/$OUT_NAME" "$REPO/dist/$OUT_NAME"
print -r -- "$REPO/dist/$OUT_NAME ($(du -h "$REPO/dist/$OUT_NAME" | cut -f1 | tr -d ' '), version $VERSION, signed and checked)"
