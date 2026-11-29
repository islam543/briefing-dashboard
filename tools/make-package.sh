#!/bin/zsh
# Builds dist/Briefing Dashboard.zip: the folder to send to his Mac.
# Only the files the app needs go in, never app/config, app/data, app/logs, app/work or app/updates
# (in dev mode those hold real mail), and never a private key. The Dock app must be built first
# (zsh tools/build-app.sh): his Mac has no compiler, so it ships ready. app/update-key.pub must exist
# (zsh tools/make-update-key.sh, once): the installed app checks update files against it (section 24).
# Usage: zsh tools/make-package.sh               the zip
#        zsh tools/make-package.sh --stage DIR   only the "Files (don't open)" tree, in DIR (a new folder),
#                                                with every check (tools/make-update.sh uses it)
emulate -L zsh
setopt err_exit pipe_fail
REPO=${0:A:h:h}
OUT=$REPO/dist
NAME="Briefing Dashboard"
DOCK_APP="$REPO/dist/app/$NAME.app"
DOCK_EXE="$DOCK_APP/Contents/MacOS/BriefingDashboard"
PUB=$REPO/app/update-key.pub
refuse() { print -u2 -r -- "make-package: refusing, $1"; exit 1 }

STAGE_ONLY=""
while (( $# )); do
  case $1 in
    --stage) (( $# >= 2 )) && [[ -n $2 ]] || refuse "--stage needs a folder"; STAGE_ONLY=$2; shift ;;
    *) refuse "unknown option $1" ;;
  esac
  shift
done

if [[ -n $STAGE_ONLY ]]; then
  [[ ! -e $STAGE_ONLY ]] || refuse "$STAGE_ONLY already exists"
  FILES=${STAGE_ONLY:a}
  TOP=$FILES
else
  STAGE=$(mktemp -d)/$NAME
  trap 'rm -rf -- ${STAGE:h}' EXIT
  # Top level: only what he opens. Everything else sits in FILES, which the launchers call.
  FILES="$STAGE/Files (don't open)"
  TOP=$STAGE
fi

# The Dock app (contract section 23): built, validly signed, and not older than its source or its version.
[[ -x $DOCK_EXE ]] || refuse "the Dock app isn't built. Run: zsh tools/build-app.sh"
codesign --verify --strict $DOCK_APP 2>/dev/null || refuse "the Dock app's signature isn't valid. Run: zsh tools/build-app.sh"
for f in $REPO/mac/BriefingDashboard.swift $REPO/tools/build-app.sh $REPO/app/VERSION; do
  [[ $f -nt $DOCK_EXE ]] && refuse "the Dock app is older than ${f#$REPO/}. Run: zsh tools/build-app.sh"
done
# The update key (section 24): the public half only.
[[ -f $PUB ]] || refuse "app/update-key.pub is missing. Make the key pair once: zsh tools/make-update-key.sh"
[[ "$(head -1 -- $PUB)" == "-----BEGIN PUBLIC KEY-----" ]] && ! grep -q PRIVATE -- $PUB \
  || refuse "app/update-key.pub is not a public key."

mkdir -p -- $FILES/app $FILES/dist/app
for d in bin lib prompt dashboard helper; do
  ditto --norsrc --noextattr --noqtn $REPO/app/$d $FILES/app/$d
done
cp -- $REPO/app/config.default $REPO/app/VERSION $PUB $FILES/app/
rm -f -- $FILES/app/dashboard/data.js $FILES/app/dashboard/demo.js
cp -- $REPO/install.sh $REPO/uninstall.sh $FILES/
# install.sh looks for the app at dist/app next to itself, in the repo and in the package alike.
ditto --norsrc --noextattr --noqtn $DOCK_APP "$FILES/dist/app/$NAME.app"
if [[ -z $STAGE_ONLY ]]; then
  cp -- $REPO/package/*.command $REPO/package/"Start here.html" $STAGE/
  chmod 755 $STAGE/*.command
fi
chmod 755 $FILES/app/bin/*.sh

# No private key may ship: no *.pem file, and no file with a private key in it.
keys=$(find $TOP -name '*.pem' -print)
[[ -z $keys ]] || refuse "a key file (*.pem) is in the package:"$'\n'"$keys"
keys=$(grep -rlF -e 'PRIVATE KEY-----' $TOP 2>/dev/null || true)
[[ -z $keys ]] || refuse "a private key is in the package:"$'\n'"$keys"

# Nothing personal may ship: no runtime folders, no data files, no run logs, no update files.
leaks=$(find $TOP \( -name data -o -name logs -o -name work -o -name config -o -name updates -o -name 'data.js' \
  -o -name '*.jsonl' -o -name 'store.json' -o -name 'page-token' -o -name '*.bdupdate' \) -print)
[[ -z $leaks ]] || refuse "personal files in the package:"$'\n'"$leaks"

if [[ -n $STAGE_ONLY ]]; then
  print -r -- "Staged $FILES"
  exit 0
fi
mkdir -p -- $OUT
rm -f -- "$OUT/$NAME.zip"
ditto -c -k --norsrc --noextattr --keepParent $STAGE "$OUT/$NAME.zip"
print -r -- "$OUT/$NAME.zip ($(du -h "$OUT/$NAME.zip" | cut -f1 | tr -d ' '))"
