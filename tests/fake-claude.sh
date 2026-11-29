#!/bin/zsh
# Test stand-in for the claude binary (tests only, never installed). Driven by environment variables:
#   claude auth status   prints auth JSON. FAKE_CLAUDE_LOGGED_IN=false: signed out (exit 1).
#                        FAKE_CLAUDE_AUTH_SLEEP=N: hang N seconds first.
#   claude -p ...        reads the prompt on stdin (copied to FAKE_CLAUDE_STDIN when set), sleeps
#                        FAKE_CLAUDE_SLEEP seconds when set, prints the file FAKE_CLAUDE_LOG to stdout,
#                        exits FAKE_CLAUDE_EXIT (default 0).
#                        With --input-format stream-json (connector wait, contract section 29) stdin must be
#                        one stream-json user message: its text is decoded with jq into FAKE_CLAUDE_STDIN, so
#                        a test reads the same prompt text in both modes; the raw line goes to
#                        FAKE_CLAUDE_STDIN_RAW when set. The trace records "stdin-mode plain|stream-json",
#                        "stdin-wait SECONDS" (start until stdin closed) and "stream-json lines=N valid=yes|no".
#   FAKE_CLAUDE_LOGS     space-separated fixtures for successive -p calls (the last repeats); needs
#                        FAKE_CLAUDE_COUNT_FILE (a file the fake counts its -p calls in). Wins over FAKE_CLAUDE_LOG.
#   FAKE_CLAUDE_DIE_EARLY  when set, a -p call exits FAKE_CLAUDE_EXIT at once, without reading stdin.
#   claude --version     prints "$FAKE_CLAUDE_VERSION (Claude Code)" (default 2.1.300).
#   FAKE_CLAUDE_TRACE    when set, every call appends what it saw (args, allowed tools, cwd, PATH) to it.
# Sleeps end at once on SIGTERM, like a real process stopped by the watchdog.

emulate -L zsh
zmodload zsh/datetime

trace() { [[ -n ${FAKE_CLAUDE_TRACE:-} ]] && print -r -- "$*" >> $FAKE_CLAUDE_TRACE; return 0 }

nap() {
  sleep $1 &
  local p=$!
  trap "kill $p 2>/dev/null; exit 143" TERM INT
  wait $p
  trap - TERM INT
}

if [[ ${1:-} == --version ]]; then
  trace "version"
  print -r -- "${FAKE_CLAUDE_VERSION:-2.1.300} (Claude Code)"
  exit 0
fi

if [[ ${1:-} == auth && ${2:-} == status ]]; then
  trace "auth status"
  [[ -n ${FAKE_CLAUDE_AUTH_SLEEP:-} ]] && nap $FAKE_CLAUDE_AUTH_SLEEP
  if [[ ${FAKE_CLAUDE_LOGGED_IN:-true} == true ]]; then
    print -r -- '{
  "loggedIn": true,
  "authMethod": "claude.ai",
  "apiProvider": "firstParty"
}'
    exit 0
  fi
  print -r -- '{
  "loggedIn": false,
  "authMethod": "none",
  "apiProvider": "firstParty"
}'
  exit 1
fi

if (( ${argv[(Ie)-p]} )); then
  typeset -a allowed
  integer collecting=0
  for a in "$@"; do
    if (( collecting )); then
      if [[ $a == --* ]]; then collecting=0; else allowed+=($a); continue; fi
    fi
    [[ $a == --allowedTools ]] && collecting=1
  done
  trace "run cwd=$PWD"
  trace "path=$PATH"
  trace "lockheld=${BRIEFING_RUN_LOCK_HELD:-}"
  trace "args ${${argv[*]}//$'\n'/ }"
  trace "allowed ${allowed[*]}"
  float t0=$EPOCHREALTIME
  [[ -n ${FAKE_CLAUDE_DIE_EARLY:-} ]] && { trace "died early"; exit ${FAKE_CLAUDE_EXIT:-0}; }
  integer idx=${argv[(Ie)--input-format]}
  in_file=${FAKE_CLAUDE_STDIN:-/dev/null}
  if (( idx > 0 )) && [[ ${argv[idx+1]:-} == stream-json ]]; then
    trace "stdin-mode stream-json"
    raw=${FAKE_CLAUDE_STDIN_RAW:-$(mktemp "${TMPDIR:-/tmp}/fake-claude-raw.XXXXXX")}
    cat > $raw
    trace "stdin-wait $(printf '%.1f' $(( EPOCHREALTIME - t0 )))"
    if jq -e '.type == "user" and .message.role == "user" and (.message.content | length) == 1 and .message.content[0].type == "text"' $raw > /dev/null 2>&1; then
      trace "stream-json lines=$(wc -l < $raw | tr -d ' ') valid=yes"
      jq -j '.message.content[0].text' $raw > $in_file
    else
      trace "stream-json lines=$(wc -l < $raw | tr -d ' ') valid=no"
      : > $in_file
    fi
    [[ -z ${FAKE_CLAUDE_STDIN_RAW:-} ]] && rm -f -- $raw
  else
    trace "stdin-mode plain"
    cat > $in_file
    trace "stdin-wait $(printf '%.1f' $(( EPOCHREALTIME - t0 )))"
  fi
  [[ -n ${FAKE_CLAUDE_SLEEP:-} ]] && nap $FAKE_CLAUDE_SLEEP
  fixture=${FAKE_CLAUDE_LOG:-}
  if [[ -n ${FAKE_CLAUDE_LOGS:-} && -n ${FAKE_CLAUDE_COUNT_FILE:-} ]]; then
    typeset -a seq; seq=(${=FAKE_CLAUDE_LOGS})
    integer n=$(( $(cat $FAKE_CLAUDE_COUNT_FILE 2>/dev/null || print 0) + 1 ))
    print -r -- $n > $FAKE_CLAUDE_COUNT_FILE
    fixture=${seq[n]:-${seq[-1]}}
  fi
  [[ -n $fixture ]] && cat -- $fixture
  exit ${FAKE_CLAUDE_EXIT:-0}
fi

print -u2 "fake-claude: unsupported arguments: $*"
exit 2
