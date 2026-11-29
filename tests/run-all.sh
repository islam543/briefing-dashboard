#!/bin/zsh
# Runs every tests/test-*.sh, prints a summary, exits non-zero if any fail.
# Fixtures only: no network, no Claude, no real mail.
# Usage: zsh tests/run-all.sh

emulate -L zsh
setopt null_glob

DIR=${0:A:h}
typeset -a passed failed
for t in $DIR/test-*.sh; do
  print -r -- "== ${t:t}"
  if zsh $t; then
    passed+=(${t:t})
  else
    failed+=(${t:t})
  fi
  print
done

total=$(( ${#passed} + ${#failed} ))
print -r -- "== Summary: ${#passed} of $total test files passed"
for f in $failed; do print -r -- "   FAILED: $f"; done
(( total > 0 && ${#failed} == 0 ))
