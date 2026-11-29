#!/bin/zsh
# Stand-in for `claude` in tests/test-drafts.sh (tests only, never installed). No network, no real Claude.
#   fake-claude-draft.sh auth status   prints a logged-in JSON line.
#   fake-claude-draft.sh -p ...        reads the prompt on stdin, then prints the fixture run log.
# Environment (all optional):
#   FAKE_CLAUDE_LOG    fixture to print on stdout (nothing when unset)
#   FAKE_CLAUDE_SLEEP  seconds to wait before printing (a TERM from the watchdog ends it at once)
#   FAKE_CLAUDE_EXIT   exit code (default 0)
#   FAKE_CALLS         file that gets one line per -p call, so tests can tell if claude ran
#   FAKE_ARGS_OUT      file that gets the arguments, one per line
#   FAKE_PROMPT_OUT    file that gets the prompt read from stdin
#   FAKE_ENV_OUT       file that gets the CONNECTOR_WAIT_SECS and the working directory the runner passed on
#   FAKE_HOOK          a script run (with zsh) after the prompt is read and before the log is printed, to change
#                      things while "Claude" is working (for example remove the item being drafted)

emulate -L zsh

if [[ ${1:-} == auth ]]; then
  print -r -- '{"loggedIn": true, "authMethod": "claude.ai"}'
  exit 0
fi

[[ -n ${FAKE_CALLS:-} ]] && print -r -- "call $$" >> $FAKE_CALLS
[[ -n ${FAKE_ARGS_OUT:-} ]] && print -rl -- "$@" > $FAKE_ARGS_OUT
[[ -n ${FAKE_ENV_OUT:-} ]] && print -r -- "wait=${CONNECTOR_WAIT_SECS:-unset} cwd=$PWD" > $FAKE_ENV_OUT
if [[ -n ${FAKE_PROMPT_OUT:-} ]]; then cat > $FAKE_PROMPT_OUT; else cat > /dev/null; fi

[[ -n ${FAKE_HOOK:-} ]] && zsh $FAKE_HOOK

if [[ -n ${FAKE_CLAUDE_SLEEP:-} ]]; then
  trap 'kill $! 2>/dev/null; exit 143' TERM
  sleep $FAKE_CLAUDE_SLEEP &
  wait $!
fi

[[ -n ${FAKE_CLAUDE_LOG:-} && -r $FAKE_CLAUDE_LOG ]] && cat -- $FAKE_CLAUDE_LOG
exit ${FAKE_CLAUDE_EXIT:-0}
