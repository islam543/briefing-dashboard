#!/bin/zsh
# Makes the key pair that signs update files, once (docs/contract.md section 24). Dev Mac only.
# Private key: ~/.briefing-dashboard/update-signing-key.pem (mode 600, folder 700). tools/make-update.sh
# signs with it. Keep it on this Mac only: never put it in the repo, the package, an update file or a chat.
# Anyone who has it can make updates his Mac accepts. BRIEFING_UPDATE_KEY overrides the path (tests).
# Public key: app/update-key.pub, in the repo. The installer puts it on his Mac, and the app checks every
# update file against it.
# It never overwrites a private key. If the key is lost, move the old file away and run this again; his Mac
# then needs the installer once more, because it only trusts the old public key.
# Usage: zsh tools/make-update-key.sh
emulate -L zsh
setopt pipe_fail
umask 077

REPO=${0:A:h:h}
DEFAULT_KEY=$HOME/.briefing-dashboard/update-signing-key.pem
KEY=${BRIEFING_UPDATE_KEY:-$DEFAULT_KEY}
KEY=${KEY:a}
PUB=$REPO/app/update-key.pub
OPENSSL=/usr/bin/openssl
refuse() { print -u2 -r -- "make-update-key: refusing, $1"; exit 1 }

[[ ! -e $KEY && ! -L $KEY ]] || refuse "a private key already exists at $KEY. It is never overwritten."
[[ $KEY != $REPO/* ]] || refuse "the private key can't be inside the repo ($KEY)."
[[ -d $REPO/app ]] || refuse "$REPO/app is missing."

dir=${KEY:h}
if [[ ! -d $dir ]]; then
  mkdir -p -- $dir && chmod 700 $dir || refuse "couldn't create $dir."
fi
[[ $KEY == ${DEFAULT_KEY:a} ]] && chmod 700 $dir

tmp=$(mktemp "$dir/.update-key.XXXXXX") || refuse "couldn't write in $dir."
trap 'rm -f -- $tmp $tmp.pub' EXIT
$OPENSSL genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out $tmp >/dev/null 2>&1 \
  || refuse "openssl couldn't make the key."
chmod 600 $tmp
$OPENSSL pkey -in $tmp -pubout -out $tmp.pub >/dev/null 2>&1 || refuse "openssl couldn't write the public key."
old_pub=""
[[ -f $PUB ]] && old_pub=$(<$PUB)

# The private key goes in with a hard link, which fails when the name exists: never an overwrite.
ln -- $tmp $KEY 2>/dev/null || refuse "a private key already exists at $KEY. It is never overwritten."
rm -f -- $tmp
chmod 600 $KEY
if ! { cp -- $tmp.pub $PUB.tmp && chmod 644 $PUB.tmp && mv -f -- $PUB.tmp $PUB }; then
  rm -f -- $KEY $PUB.tmp   # made in this run: leave nothing half done
  refuse "couldn't write $PUB."
fi

print -r -- "Made the update signing key."
print -r -- "  Private key: ${KEY/#$HOME/~} (keep it on this Mac only; anyone with it can make updates his Mac accepts)"
print -r -- "  Public key:  app/update-key.pub (his Mac gets it with the next install)"
if [[ -n $old_pub && $old_pub != "$(<$PUB)" ]]; then
  print -r -- "  The old app/update-key.pub was replaced: a Mac installed with the old one needs the installer once more."
fi
