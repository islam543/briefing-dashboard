#!/bin/zsh
# Deadline-detection check: runs the real briefing prompt (app/prompt/analyze.md) on made-up
# threads with known answers, then grades the result. Uses the Claude subscription (one run).
# Usage: zsh tests/eval/run-eval.sh [model]     (default sonnet)
emulate -L zsh
setopt err_exit pipe_fail
HERE=${0:A:h}
REPO=${HERE:h:h}
cd -- $HERE
MODEL=${1:-sonnet}
OUT=$HERE/out
mkdir -p $OUT/work
node make-cases.js >/dev/null
# Fill the real template with a fixed clock (Mon 9 Nov 2026, 09:00 Doha), then add test mode.
node -e '
const fs = require("fs");
const v = { NOW: "2026-11-09T09:00:00+03:00", TODAY: "2026-11-09 (Monday)", TIMEZONE: "Asia/Qatar",
  SINCE: "2026-11-01T00:00:00+03:00", SINCE_DATE: "2026/11/01", SINCE_UNIX: "1793484000", MEET_FROM: "2026-11-06T00:00:00",
  MEET_TO: "2026-11-16T23:59:00", MAX_FULL_READS: "15", SOURCE_SWITCHES: "All sources are on.", GMAIL_IGNORE: "", HIS_PREFERENCES: "None set.",
  STATE_DIGEST: "Open items (id | kind | due | importance | title | source ref):\n(none)\nMeetings that already have an outcome: (none)" };
let t = fs.readFileSync(process.argv[1], "utf8").replace(/\{\{([A-Z_]+)\}\}/g, (m, k) => k in v ? v[k] : m);
const threads = JSON.parse(fs.readFileSync("cases.json", "utf8")).map(c => c.thread);
t += "\n\n## TEST MODE\nThis is an offline check. No mail, calendar or Slack tools exist and you must not look for any. " +
  "Steps 1 to 3 are already done: the threads below are exactly what search_threads and get_thread returned, all opened in full. " +
  "The mailbox owner is he@example.com. There are no meetings. Set gmail to ok and every other source (Slack included: it has no tools) to not_available. " +
  "Use each thread id as ref and its viewUrl as link. Do steps 4, 6, 8 and 9 (skip step 7: it needs sent mail).\n\nTHREADS (JSON):\n" + JSON.stringify(threads, null, 1) + "\n";
fs.writeFileSync(process.argv[2], t);
' $REPO/app/prompt/analyze.md $OUT/prompt.txt
LOG=$OUT/run-$MODEL.jsonl
source $REPO/app/bin/claude-path.zsh
CLAUDE_FOUND=${CLAUDE_BIN:-}
[[ -n $CLAUDE_FOUND ]] || CLAUDE_FOUND=$(claude_path "" "$PATH") || { print -u2 "claude not found (see app/bin/claude-path.zsh)"; exit 1 }
env CLAUDE_BIN=$CLAUDE_FOUND MODEL=$MODEL FALLBACK_MODEL=$MODEL WORK_DIR=$OUT/work \
  RUN_TIMEOUT_MINUTES=10 ALLOWED_TOOLS="" \
  zsh $REPO/app/bin/claude-run.sh $OUT/prompt.txt $REPO/app/prompt/output.schema.json $LOG 20 || true
node score.js $LOG
