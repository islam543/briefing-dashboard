#!/bin/zsh
# Tests for app/lib/store.js and app/lib/common.js (docs/contract.md sections 5 to 8 and 13).
# Synthetic fixtures only (tests/fixtures/runs/store-*): no network, no Claude, no real mail.
# Needs jq and node on the dev Mac. Each case runs in a fresh temp home with BRIEFING_HOME set.
# Usage: zsh tests/test-store.sh

emulate -L zsh
setopt pipe_fail
export LC_ALL=en_US.UTF-8   # needed for the \u escapes below

ROOT=${0:A:h:h}
STORE_JS=$ROOT/app/lib/store.js
COMMON_JS=$ROOT/app/lib/common.js
FIX=$ROOT/tests/fixtures/runs
export TZ=Asia/Qatar
unset BRIEFING_HOME

TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/briefing-test-store.XXXXXX") || exit 1
TMPROOT=${TMPROOT:a}
trap 'chmod -R u+w "$TMPROOT" 2>/dev/null; rm -rf "$TMPROOT"' EXIT

N1=2026-11-09T09:00:00+03:00
N2=2026-11-09T11:00:00+03:00
N3=2026-11-09T13:00:00+03:00
NX=2027-01-20T10:00:00+03:00   # far from the system clock: proves logic uses NOW
L1='https://mail.google.com/mail/u/0/#inbox/18f2a3b4c5d6e7f8'
L2='https://mail.google.com/mail/u/0/?ui=2&view=cv&th=18f2a3b4c5d6e800'
L3='https://mail.google.com/mail/u/0/?ui=2&view=cv&th=18f2a3b4c5d6e9aa'
ARABIC=$'اعتماد خطة التدريب \U0001F600 للربع الأول'

integer PASS=0 FAIL=0
typeset -a ERRS
CASE=""
H=""
S=""

begin() { CASE=$1; ERRS=(); H=$(mktemp -d "$TMPROOT/home Application Support.XXXXXX"); S=$H/data/store.json }
finish() {
  if (( ${#ERRS} == 0 )); then
    print -r -- "PASS $CASE"; (( PASS++ ))
  else
    print -r -- "FAIL $CASE"; local e; for e in "${ERRS[@]}"; do print -r -- "     $e"; done; (( FAIL++ ))
  fi
}
# store.js through the BRIEFING_HOME env var (HOME arg empty), stderr kept in the temp home.
st() { BRIEFING_HOME=$H osascript -l JavaScript $STORE_JS "$@" 2>>$H/stderr.log }
apply() { st apply "" "$@" }
status() { st status "" "$@" }
# J FILE [jq options...] FILTER: the filter (last argument) must be true.
J() { local f=$1; shift; local q=${@[-1]}; jq -e "${@[1,-2]}" "$q" "$f" >/dev/null 2>&1 || ERRS+=("jq false: $q") }
eq() { [[ "$1" == "$2" ]] || ERRS+=("${3:-value}: expected [$2], got [$1]") }
snapshot() { jq -S '{meetings, meeting_outcomes, items, findings, skills}' $S }

ITEM_KEYS='["id","kind","title","summary","importance","status","due_date","due_time","owner","from","source","ref","link","received_at","meeting_id","needs_reply","first_seen_at","updated_at","origin","locked","send_to_name","send_to_email","draft_subject","draft_body","sent_at","sent_ref","answer","answer_at","answer_ref","reply_draft","excerpt"]'
MEETING_KEYS='["id","source","ref","title","start","end","all_day","online","location","organizer","attendee_count","my_response","link"]'
RUN_KEYS='["at","kind","ok","secs","model","turns","tool_calls","threads_seen","threads_read","items_in","items_kept","dropped_unverified","out_tokens","note"]'
shape_checks() {
  J $S 'keys_unsorted == ["schema_version","generated_at","timezone","status","meetings","meeting_outcomes","items","findings","skills","user_meetings","hidden_meetings","removed_findings","edit_seq","edited_at"]'
  J $S '.status | keys_unsorted == ["last_run_at","last_run_kind","last_run_ok","last_success_at","message","message_level","sources","schedule","usage","claude","health","runs"]'
  J $S '.status.sources | keys_unsorted == ["gmail","google_calendar","outlook_mail","outlook_calendar","slack"] and all(.[]; keys_unsorted == ["state","detail","checked_at"])'
  J $S '.status.schedule | keys_unsorted == ["hours","stale_after_hours"]'
  J $S '.status.usage == null or (.status.usage | keys_unsorted == ["five_hour","seven_day","five_hour_resets_at"])'
  J $S --argjson k "$RUN_KEYS" '.status.runs | all(keys_unsorted == $k)'
  J $S --argjson k "$ITEM_KEYS" '.items | all(keys_unsorted == $k)'
  J $S --argjson k "$MEETING_KEYS" '.meetings | all(keys_unsorted == $k)'
  J $S '.meeting_outcomes | all(keys_unsorted == ["id","meeting_id","meeting_title","meeting_start","summary","decisions","action_items","evidence","updated_at"] and (.evidence | all(keys_unsorted == ["source","ref","link","label"])) and (.action_items | all(keys_unsorted == ["task","owner","due_date"])))'
  J $S '.findings | all(keys_unsorted == ["id","title","detail","importance","evidence","updated_at"] and (.evidence | all(keys_unsorted == ["source","ref","link","label"])))'
  J $S '[.meetings, .meeting_outcomes, .items, .findings, .status.runs, .status.schedule.hours] | all(type == "array")'
  J $S '.skills | type == "object"'
  J $S --argjson k "$MEETING_KEYS" '(.user_meetings | all(keys_unsorted == ($k + ["notes"]))) and (.hidden_meetings | type == "array") and (.removed_findings | all(keys_unsorted == ["id","removed_at"])) and (.edit_seq | type == "number")'
  J $S '.items | all((.locked | type == "array") and (.origin == "ai" or .origin == "user"))'
  J $S 'has("page_token") | not'
}

# ---------------------------------------------------------------- valid first run

begin "valid run end to end (first run, no store, non-JSON log lines ignored)"
apply $FIX/store-valid.jsonl $N1; eq $? 0 "exit code"
J $S --arg n $N1 '.schema_version == 1 and .status.last_run_ok == true and .status.last_run_kind == "refresh" and .status.last_run_at == $n and .status.last_success_at == $n'
J $S '.status.message == null and .status.message_level == null'
J $S '[.meetings[].ref] == ["evt0002abcdef","evt0001abcdef"]'
J $S '(.items | length) == 5 and (.meeting_outcomes | length) == 1 and (.findings | length) == 1'
J $S '.status.runs | length == 1'
J $S '.status.runs[0] | .kind == "refresh" and .ok == true and .secs == 64 and .model == "claude-sonnet-5-5" and .turns == 9 and .tool_calls == 5 and .threads_seen == 12 and .threads_read == 3 and .items_in == 11 and .items_kept == 6 and .dropped_unverified == 5 and .out_tokens == 3456'
J $S '.status.schedule == {"hours":[7,9,11,13,15,17,19,21],"stale_after_hours":3}'
J $S '.timezone == "Asia/Qatar" and (.generated_at | type == "string")'
J $S '.skills == {"last_learn_at":null,"last_learn_ok":null,"proposals":[]}'
J $S --arg n $N1 '[.items[].first_seen_at, .items[].updated_at] | all(. == $n)'
eq "$(stat -f %Lp $H/data)" 700 "data dir mode"
eq "$(stat -f %Lp $S)" 600 "store.json mode"
eq "$(stat -f %Lp $H/data/data.js)" 600 "data.js mode"
eq "$(ls $H/data | grep -c 'tmp')" 0 "temp files left"
eq "$(ls -a $H/data | grep -c 'store.lock')" 0 "store lock left"
finish
VALID_HOME=$H

begin "store.json matches section 7 key for key (optional values null, arrays never null)"
S=$VALID_HOME/data/store.json
shape_checks
finish

begin "store shape matches the UI fixture tests/fixtures/ui/full.js"
S=$VALID_HOME/data/store.json
node -e '
const fs = require("fs"), vm = require("vm");
const ctx = { window: {} }; vm.runInNewContext(fs.readFileSync(process.argv[1], "utf8"), ctx);
const ui = ctx.window.BRIEFING, st = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
for (const k of ["user_meetings", "hidden_meetings", "removed_findings", "edit_seq", "edited_at"]) delete st[k];
st.items.forEach(i => { delete i.origin; delete i.locked; for (const f of ["send_to_name", "send_to_email", "draft_subject", "draft_body", "sent_at", "sent_ref", "answer", "answer_at", "answer_ref", "reply_draft", "excerpt"]) delete i[f]; });
ui.items.forEach(i => { delete i.reply_draft; delete i.excerpt; });   // section 28: the old UI fixture predates them
const k = o => JSON.stringify(Object.keys(o));
const pairs = [[ui, st], [ui.status, st.status], [ui.status.sources.gmail, st.status.sources.gmail],
  [ui.status.schedule, st.status.schedule], [ui.status.usage, st.status.usage], [ui.status.runs[0], st.status.runs[0]],
  [ui.meetings[0], st.meetings[0]], [ui.meeting_outcomes[0], st.meeting_outcomes[0]], [ui.items[0], st.items[0]],
  [ui.findings[0], st.findings[0]], [ui.findings[0].evidence[0], st.findings[0].evidence[0]]];
const bad = pairs.filter(([a, b]) => k(a) !== k(b)).map(([a, b]) => k(a) + " vs " + k(b));
if (bad.length) { console.error(bad.join("\n")); process.exit(1); }
' $ROOT/tests/fixtures/ui/full.js $S 2>>$VALID_HOME/stderr.log || ERRS+=("key sets differ from the UI fixture")
finish

begin "invented item refs dropped and counted (ToolSearch text, tool inputs, failed calls, truncated ids)"
S=$VALID_HOME/data/store.json
J $S '[.items[].ref] | (index("18f00000invented") == null) and (index("thrtoolsearch0001") == null) and (index("18f2inputonly001") == null) and (index("18f2deadbeef0001") == null) and (index("18f2a3b4") == null)'
J $S '.status.runs[0].dropped_unverified == 5 and .status.runs[0].items_in == 11'
J $S '[.items[].title] | index("Invented escalation") == null'
finish

begin "tool result text that is not JSON still counts as evidence"
S=$VALID_HOME/data/store.json
J $S '[.items[] | select(.ref == "18f2a3b4c5d6e9aa") | .kind] | sort == ["deadline","important_email"]'
finish

begin "link not in evidence set to null, record kept; escaped & links cleaned"
S=$VALID_HOME/data/store.json
J $S '.items[] | select(.title == "Confirm the budget line") | .link == null'
J $S '.meetings[] | select(.ref == "evt0002abcdef") | .link == null'
J $S --arg l $L2 '.items[] | select(.ref == "18f2a3b4c5d6e800") | .link == $l'
J $S --arg l $L3 '.items[] | select(.title == "Budget numbers due") | .link == $l'
J $S --arg l $L3 '.items[] | select(.title == "Budget follow-up") | .link == $l'
J $S '[.. | objects | .link? // empty | strings] | all(startswith("https://") and (contains("&amp;") | not))'
finish

begin "meeting_ref resolves to a meeting id; unknown meeting_ref gives null"
S=$VALID_HOME/data/store.json
MID=$(jq -r '.meetings[] | select(.ref == "evt0002abcdef") | .id' $S)
J $S --arg m "$MID" '.items[] | select(.title == "Confirm the budget line") | .meeting_id == $m'
J $S '.items[] | select(.title == "Budget follow-up") | .meeting_id == null'
finish

begin "ids follow the contract formula (FNV-1a base 36, norm)"
S=$VALID_HOME/data/store.json
IDS=("${(@f)$(node -e '
const f = s => { let h = 0x811c9dc5; for (const b of Buffer.from(s, "utf8")) { h ^= b; h = Math.imul(h, 0x01000193) >>> 0; } return h.toString(36); };
console.log("m_" + f("google_calendar|evt0001abcdef"));
console.log("o_m_" + f("google_calendar|evt0002abcdef"));
console.log("i_" + f("gmail|18f2a3b4c5d6e7f8|deadline|approve the vendor shortlist"));
console.log("f_" + f("two requests wait on the budget review"));
')}")
eq "$(jq -r '.meetings[] | select(.ref == "evt0001abcdef") | .id' $S)" "$IDS[1]" "meeting id"
eq "$(jq -r '.meeting_outcomes[0].id' $S)" "$IDS[2]" "outcome id"
eq "$(jq -r '.items[] | select(.kind == "deadline" and .ref == "18f2a3b4c5d6e7f8") | .id' $S)" "$IDS[3]" "item id"
eq "$(jq -r '.findings[0].id' $S)" "$IDS[4]" "finding id"
finish

begin "duplicate items in one run are merged into one record"
S=$VALID_HOME/data/store.json
J $S '[.items[] | select(.kind == "deadline" and .ref == "18f2a3b4c5d6e7f8")] | length == 1 and .[0].summary == "Duplicate with a newer summary."'
finish

begin "existing_id pointing at a missing item is inserted as new"
S=$VALID_HOME/data/store.json
J $S --arg n $N1 '.items[] | select(.title == "Budget follow-up") | (.id | startswith("i_")) and .id != "i_doesnotexist" and .first_seen_at == $n'
J $S '[.items[].id] | index("i_doesnotexist") == null'
finish

begin "outcome needs a known meeting and evidence; failing evidence refs dropped"
S=$VALID_HOME/data/store.json
J $S '.meeting_outcomes[0] | .meeting_title == "Vendor review: cloud contract" and .meeting_start == "2026-11-08T13:00:00+03:00" and ([.evidence[].ref] == ["18f2a3b4c5d6e7f8"])'
J $S '.meeting_outcomes[0].action_items == [{"task":"Send the revised price request","owner":"Omar Haddad","due_date":"2026-11-12"}]'
J $S '.status.runs[0].note | contains("2 outcomes")'
finish

begin "finding needs evidence; failing refs dropped"
S=$VALID_HOME/data/store.json
J $S '[.findings[].title] == ["Two requests wait on the budget review"]'
J $S '[.findings[0].evidence[].ref] == ["18f2a3b4c5d6e7f8","evt0001abcdef"]'
finish

begin "Microsoft 365 needs-auth gives not_connected"
S=$VALID_HOME/data/store.json
J $S '.status.sources.outlook_mail == {"state":"not_connected","detail":"Microsoft 365 is not connected in Claude. With a work account, your IT admin needs to approve Claude for Microsoft 365 once before you can connect. To hide this, switch Outlook off.","checked_at":"2026-11-09T09:00:00+03:00"}'
J $S '.status.sources.outlook_calendar.state == "not_connected" and .status.sources.gmail.state == "ok" and .status.sources.google_calendar.state == "ok"'
finish

begin "usage and tools.json written"
S=$VALID_HOME/data/store.json
J $S '.status.usage == {"five_hour":0.42,"seven_day":0.2,"five_hour_resets_at":"2026-11-09T12:00:00+03:00"}'
J $VALID_HOME/data/usage.json '.five_hour == 0.42 and .seven_day == 0.2 and .five_hour_resets_at == "2026-11-09T12:00:00+03:00" and .checked_at == "2026-11-09T09:00:00+03:00"'
J $VALID_HOME/data/tools.json '(.tools | index("mcp__claude_ai_Gmail__search_threads") != null) and (.tools | length == 4) and (.mcp_servers == [{"name":"claude.ai Gmail","status":"connected"},{"name":"claude.ai Google Calendar","status":"connected"},{"name":"claude.ai Microsoft 365","status":"needs-auth"}])'
eq "$(stat -f %Lp $VALID_HOME/data/tools.json)" 600 "tools.json mode"
finish

begin "Arabic, emoji and U+2028 round trip (store.json and data.js)"
S=$VALID_HOME/data/store.json
J $S --arg t "$ARABIC" '[.items[] | select(.kind == "decision") | .title] == [$t]'
J $S '.items[] | select(.kind == "decision") | .summary == "HR approved the plan. Rollout starts in January."'
node -e '
const fs = require("fs"), vm = require("vm");
const ctx = { window: {} }; vm.runInNewContext(fs.readFileSync(process.argv[1], "utf8"), ctx);
const it = ctx.window.BRIEFING.items.find(i => i.kind === "decision");
if (!it || it.title !== process.argv[2]) process.exit(1);
' $VALID_HOME/data/data.js "$ARABIC" || ERRS+=("Arabic title differs in data.js")
finish

begin "data.js is exactly window.BRIEFING = <store JSON>;\\n and parses in Node with a fake window"
D=$VALID_HOME/data/data.js
eq "$(head -c 18 $D)" "window.BRIEFING = " "data.js prefix"
eq "$(tail -c 3 $D | od -An -c | tr -d ' ')" '};\n' "data.js suffix"
node -e '
const fs = require("fs"), vm = require("vm");
const src = fs.readFileSync(process.argv[1], "utf8");
const ctx = { window: {} }; vm.runInNewContext(src, ctx);
const store = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const page = ctx.window.BRIEFING;
if (!/^[0-9a-f]{64}$/.test(page.page_token)) process.exit(3);
delete page.page_token; // data.js is the store plus the page token (section 16)
if (!page.settings || !page.settings.prefs || !page.settings.defaults) process.exit(4);
delete page.settings; // and the effective settings (section 17)
if (!page.draft_memory || !Array.isArray(page.draft_memory.facts)) process.exit(5);
delete page.draft_memory; // and the remembered details for drafts (section 28)
if (JSON.stringify(page) !== JSON.stringify(store)) process.exit(1);
if (src.includes(" ") || src.includes(" ")) process.exit(2);
' $D $VALID_HOME/data/store.json || ERRS+=("data.js does not evaluate to store.json, or has raw U+2028")
# JavaScriptCore is Safari's engine: run data.js as a classic script with a window object.
JSC=$(osascript -l JavaScript -e 'function run(argv) { ObjC.import("Foundation"); var t = $.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null).js; var window = {}; new Function("window", t)(window); return window.BRIEFING.schema_version + " " + window.BRIEFING.items.length; }' $D 2>&1)
eq "$JSC" "1 5" "JavaScriptCore result"
finish

# ---------------------------------------------------------------- later runs on the same home

begin "existing_id update keeps id and first_seen_at; computed id updates in place; calendar ok replaces meetings"
H=$VALID_HOME; S=$H/data/store.json
I1=$(jq -r '.items[] | select(.kind == "deadline" and .ref == "18f2a3b4c5d6e7f8") | .id' $S)
I2=$(jq -r '.items[] | select(.kind == "decision") | .id' $S)
F1=$(jq -r '.findings[0].id' $S)
sed "s/__I1_ID__/$I1/" $FIX/store-update.jsonl > $H/update.jsonl
apply $H/update.jsonl $N2; eq $? 0 "exit code"
J $S --arg id "$I1" --arg n1 $N1 --arg n2 $N2 --arg l $L1 '.items[] | select(.id == $id) | .title == "Approve the vendor shortlist by Thursday" and .first_seen_at == $n1 and .updated_at == $n2 and .due_date == "2026-11-12" and .link == $l'
J $S --arg id "$I2" --arg n1 $N1 --arg n2 $N2 '.items[] | select(.id == $id) | .status == "done" and .first_seen_at == $n1 and .updated_at == $n2'
J $S '.items | length == 5'
J $S '[.meetings[] | {ref, title}] == [{"ref":"evt0001abcdef","title":"Budget review with Finance (moved)"}]'
J $S --arg f "$F1" --arg n1 $N1 '[.findings[] | {id, updated_at}] == [{"id":$f,"updated_at":$n1}]'
J $S '.meeting_outcomes | length == 1'
J $S '.status.runs | length == 2 and .[0].note == "Second run"'
finish

begin "findings replace when the run kept one; a ref already in the store counts"
H=$VALID_HOME; S=$H/data/store.json
apply $FIX/store-findings.jsonl $N3; eq $? 0 "exit code"
J $S '[.findings[].title] == ["The budget follow-up is still open","Shortlist approval is due today"]'
J $S --arg f "$F1" '[.findings[].id] | index($f) == null'
J $S --arg l $L3 '.findings[0].evidence == [{"source":"gmail","ref":"18f2a3b4c5d6e9aa","link":$l,"label":"Budget follow-up"}]'
J $S '.status.sources.google_calendar.state == "not_connected" and ([.meetings[].ref] == ["evt0001abcdef"])'
finish

begin "calendar connector failed keeps old meetings"
apply $FIX/store-valid.jsonl $N1 >/dev/null
BEFORE=$(jq -c '.meetings' $S)
apply $FIX/store-cal-failed.jsonl $N2; eq $? 0 "exit code"
eq "$(jq -c '.meetings' $S)" "$BEFORE" "meetings"
J $S '.status.sources.google_calendar.state == "error" and .status.sources.google_calendar.detail == "Connection failed"'
J $S '.status.sources.outlook_mail.state == "not_connected" and .status.sources.gmail.state == "ok"'
finish

begin "connected but no successful call gives error (Google Calendar call failed; Microsoft 365 mail only)"
apply $FIX/store-valid.jsonl $N1 >/dev/null
BEFORE=$(jq -c '.meetings' $S)
apply $FIX/store-m365.jsonl $N2; eq $? 0 "exit code"
J $S '.status.sources.google_calendar | .state == "error" and .detail == "Not read in this run"'
eq "$(jq -c '.meetings' $S)" "$BEFORE" "meetings kept"
J $S '.status.sources.outlook_mail.state == "ok" and .status.sources.gmail.state == "ok"'
J $S '.status.sources.outlook_calendar | .state == "error" and .detail == "Not read in this run"'
J $S '.items[] | select(.source == "outlook_mail") | .ref == "AAMkAGI2TG93AAA=" and .link == "https://outlook.office365.com/owa/?ItemID=AAMkAGI2TG93AAA%3D&exvsurl=1&viewmodel=ReadMessageItem"'
J $S '[.items[] | select(.source == "teams")] | length == 0'
J $S '.status.runs[0].dropped_unverified == 1'
finish

begin "model claims ok with no connector calls gives error"
apply $FIX/store-no-calls.jsonl $N1; eq $? 0 "exit code"
J $S '.status.sources.gmail == {"state":"error","detail":"Not read in this run","checked_at":"2026-11-09T09:00:00+03:00"}'
J $S '.status.sources.google_calendar.state == "error" and .status.sources.outlook_mail.state == "not_connected"'
J $S '.items == [] and .status.runs[0].dropped_unverified == 1 and .status.runs[0].tool_calls == 1'
finish

begin "expiry rules for items, meetings, outcomes and findings (uses NOW, not the clock); skills kept"
mkdir -p $H/data && cp $FIX/store-seed-expiry.json $S
apply $FIX/store-minimal.jsonl $NX; eq $? 0 "exit code"
J $S '[.items[].id] | sort == ["i_ai_due_future","i_ai_nodue_new","i_dec_new","i_dl_edge","i_done_new","i_email_new"]'
J $S '[.meetings[].id] == ["m_new"]'
J $S '[.meeting_outcomes[].id] == ["o_m_x2"]'
J $S '[.findings[].id] == ["f_new"]'
J $S --slurpfile seed $FIX/store-seed-expiry.json '.skills == $seed[0].skills'
shape_checks
finish
EXPIRY_HOME=$H

begin "300-item cap drops low before medium before high, oldest first"
mkdir -p $H/data
jq -n '
  def iso(i): (1800000000 - i * 600) | todate;
  { schema_version: 1, status: {}, meetings: [], meeting_outcomes: [], findings: [],
    items: [range(0; 310) | . as $i | {
      id: ("i_cap" + ($i | tostring)), kind: "decision", title: ("Cap " + ($i | tostring)), summary: "",
      importance: (if $i < 290 then "high" elif $i < 305 then "medium" else "low" end),
      status: "open", due_date: null, due_time: null, owner: null, from: null, source: "gmail",
      ref: ("capref" + ($i | tostring)), link: null, received_at: iso($i), meeting_id: null,
      needs_reply: false, first_seen_at: iso($i), updated_at: iso($i) }] }' > $S
apply $FIX/store-minimal.jsonl $NX; eq $? 0 "exit code"
J $S '.items | length == 300'
J $S '[.items[] | select(.importance == "low")] | length == 0'
J $S '[.items[] | select(.importance == "medium") | .id] == ["i_cap290","i_cap291","i_cap292","i_cap293","i_cap294","i_cap295","i_cap296","i_cap297","i_cap298","i_cap299"]'
J $S '[.items[] | select(.importance == "high")] | length == 290'
finish

# ---------------------------------------------------------------- invalid runs

invalid_case() { # NAME LOG EXTRA EXPECTED_MESSAGE
  begin "$1"
  apply $FIX/store-valid.jsonl $N1 >/dev/null
  local before=$(snapshot) sources=$(jq -c '.status.sources' $S)
  apply $2 $N2 ${3:+$3}; eq $? 2 "exit code"
  eq "$(snapshot)" "$before" "data"
  eq "$(jq -c '.status.sources' $S)" "$sources" "sources"
  J $S --arg n1 $N1 --arg n2 $N2 '.status.last_success_at == $n1 and .status.last_run_at == $n2 and .status.last_run_ok == false and .status.last_run_kind == "refresh"'
  J $S --arg m "$4" '.status.message == $m and .status.message_level == "error"'
  J $S --arg n2 $N2 '.status.runs | length == 2 and .[0].at == $n2 and .[0].ok == false and (.[0].note | type == "string")'
  shape_checks
}
MSG_INVALID="The last update didn't finish properly. Showing earlier data. Next try at 13:00."
MSG_TIMEOUT="The last update took too long and was stopped. Showing earlier data. Next try at 13:00."

invalid_case "invalid run: no result event keeps data, updates usage" $FIX/store-invalid-noresult.jsonl "" "$MSG_INVALID"
J $S '.status.usage.five_hour == 0.6'
finish

invalid_case "invalid run: result is_error true (error_max_turns) keeps data" $FIX/store-invalid-error.jsonl "" "$MSG_INVALID"
J $S '.status.runs[0].note | contains("error_max_turns")'
finish

invalid_case "invalid run: structured_output null keeps data" $FIX/store-invalid-nostructured.jsonl "" "$MSG_INVALID"
finish

invalid_case "timeout argument gives the timeout message" $FIX/store-invalid-noresult.jsonl timeout "$MSG_TIMEOUT"
finish

invalid_case "missing run log is an invalid run" $H/does-not-exist.jsonl "" "$MSG_INVALID"
finish

begin "a success clears an earlier error message"
apply $FIX/store-valid.jsonl $N1 >/dev/null
apply $FIX/store-invalid-noresult.jsonl $N2 >/dev/null
J $S '.status.message_level == "error"'
apply $FIX/store-minimal.jsonl $N3; eq $? 0 "exit code"
J $S --arg n3 $N3 '.status.message == null and .status.message_level == null and .status.last_success_at == $n3 and .status.last_run_ok == true'
finish

# ---------------------------------------------------------------- status command

begin "status skipped keeps last_success_at and the data"
apply $FIX/store-valid.jsonl $N1 >/dev/null
BEFORE=$(snapshot); SOURCES=$(jq -c '.status.sources' $S)
status $N2 skipped usage_high 85; eq $? 0 "exit code"
eq "$(snapshot)" "$BEFORE" "data"
eq "$(jq -c '.status.sources' $S)" "$SOURCES" "sources"
J $S --arg n1 $N1 --arg n2 $N2 '.status | .last_success_at == $n1 and .last_run_at == $n2 and .last_run_kind == "skipped" and .last_run_ok == null'
J $S '.status.message == "Skipped an update to save your Claude allowance (85% of the 5-hour limit used). Next try at 13:00." and .status.message_level == "info"'
J $S --arg n2 $N2 '.status.runs | length == 2 and .[0].kind == "skipped" and .[0].at == $n2 and .[0].note == "usage_high: 85"'
finish

begin "status failed signed_out sets the error message; HOME argument works"
apply $FIX/store-valid.jsonl $N1 >/dev/null
BRIEFING_HOME=/nonexistent osascript -l JavaScript $STORE_JS status $H $N3 failed signed_out 2>>$H/stderr.log; eq $? 0 "exit code"
J $S --arg n1 $N1 '.status | .last_success_at == $n1 and .last_run_kind == "failed" and .last_run_ok == false and .message_level == "error"'
J $S '.status.message == "Claude Code is signed out, so nothing was updated. Open Claude Code and sign in again."'
J $S '.items | length == 5'
finish

begin "status failed claude_missing on a first install writes an empty store"
status $N1 failed claude_missing; eq $? 0 "exit code"
J $S '.status.message == "Claude Code can'"'"'t be found on this Mac, so nothing was updated. Ask Islam to check the setup."'
J $S '.meetings == [] and .items == [] and .findings == [] and .meeting_outcomes == [] and .status.last_success_at == null'
J $S '[.status.sources[].state] | all(. == "unknown")'
J $S '.skills == {"last_learn_at":null,"last_learn_ok":null,"proposals":[]}'
[[ -f $H/data/data.js ]] || ERRS+=("data.js missing")
shape_checks
finish

begin "status keeps the skills block untouched"
H=$EXPIRY_HOME; S=$H/data/store.json
status $NX skipped usage_high 0.91; eq $? 0 "exit code"
J $S --slurpfile seed $FIX/store-seed-expiry.json '.skills == $seed[0].skills'
J $S '.status.message | startswith("Skipped an update to save your Claude allowance (91% of the 5-hour limit used).")'
finish

begin "status rejects an unknown KIND or CODE and a bad NOW"
status $N1 broken claude_missing; eq $? 1 "bad KIND exit"
status $N1 failed no_such_code; eq $? 1 "bad CODE exit"
status not-a-date failed signed_out; eq $? 1 "bad NOW exit"
[[ -e $S ]] && ERRS+=("store.json was written")
finish

# ---------------------------------------------------------------- damage and internal errors

begin "corrupted store.json is moved aside and the run starts empty"
mkdir -p $H/data && print -n '{oops' > $S
apply $FIX/store-minimal.jsonl $N1; eq $? 0 "exit code"
BAD=($H/data/store.json.bad-*(N))
eq "${#BAD}" 1 "bad files"
(( ${#BAD} )) && eq "$(cat $BAD[1])" '{oops' "moved content"
J $S '.schema_version == 1 and .status.last_run_ok == true'
finish

begin "internal error (exit 1) leaves the old files untouched"
apply $FIX/store-valid.jsonl $N1 >/dev/null
SUM=$(shasum $S $H/data/tools.json | awk '{print $1}')
apply $FIX/store-valid.jsonl not-a-date; eq $? 1 "bad NOW exit"
rm $H/data/data.js && mkdir $H/data/data.js
apply $FIX/store-minimal.jsonl $N2; eq $? 1 "write failure exit"
eq "$(shasum $S $H/data/tools.json | awk '{print $1}')" "$SUM" "files after write failure"
eq "$(ls $H/data | grep -c 'tmp')" 0 "temp files left"
rmdir $H/data/data.js
chmod 500 $H/data
apply $FIX/store-minimal.jsonl $N2; eq $? 1 "read-only data dir exit"
chmod 700 $H/data
eq "$(shasum $S $H/data/tools.json | awk '{print $1}')" "$SUM" "files after read-only dir"
finish

# ---------------------------------------------------------------- store lock

begin "store lock: a stale lock is broken, a held lock is waited for"
mkdir -p $H/data/.store.lock && touch -t 202001010000 $H/data/.store.lock
apply $FIX/store-minimal.jsonl $N1; eq $? 0 "stale lock exit"
[[ -e $H/data/.store.lock ]] && ERRS+=("stale lock not removed")
mkdir $H/data/.store.lock
apply $FIX/store-valid.jsonl $N2 &
PID=$!
sleep 1
kill -0 $PID 2>/dev/null || ERRS+=("apply did not wait for the held lock")
J $S --arg n1 $N1 '.status.last_run_at == $n1'
rmdir $H/data/.store.lock
wait $PID; eq $? 0 "held lock exit"
J $S --arg n2 $N2 '.status.last_run_at == $n2'
finish

# ---------------------------------------------------------------- source switches (section 15)

setsrc() { st set-source "" "$@" }
SETTINGS_ON='{"sources":{"gmail":true,"google_calendar":true,"outlook_mail":true,"outlook_calendar":true,"slack":true}}'

begin "set-source off with no store: settings.json (600), the source state, store.json and both data.js copies"
mkdir -p $H/dashboard && chmod 700 $H/dashboard
setsrc gmail off $N1; eq $? 0 "exit code"
J $H/data/settings.json '. == {"sources":{"gmail":false,"google_calendar":true,"outlook_mail":true,"outlook_calendar":true,"slack":true}}'
eq "$(stat -f %Lp $H/data/settings.json)" 600 "settings.json mode"
J $S --arg n $N1 '.status.sources.gmail == {"state":"off","detail":"Turned off on the page","checked_at":$n}'
J $S '[.status.sources.google_calendar, .status.sources.outlook_mail, .status.sources.outlook_calendar] | all(.state == "unknown")'
J $S '.items == [] and .meetings == [] and .status.runs == [] and .status.last_run_at == null'
eq "$(stat -f %Lp $S)" 600 "store.json mode"
cmp -s $H/data/data.js $H/dashboard/data.js || ERRS+=("dashboard/data.js differs from data/data.js")
eq "$(stat -f %Lp $H/dashboard/data.js)" 600 "dashboard/data.js mode"
node -e '
const fs = require("fs"), vm = require("vm");
const ctx = { window: {} }; vm.runInNewContext(fs.readFileSync(process.argv[1], "utf8"), ctx);
if (ctx.window.BRIEFING.status.sources.gmail.state !== "off") process.exit(1);
' $H/dashboard/data.js || ERRS+=("dashboard/data.js does not show gmail off")
eq "$(ls -a $H/data | grep -c -e tmp -e lock)" 0 "temp or lock files left"
shape_checks
finish
SWITCH_HOME=$H

begin "store written by set-source matches the UI fixture tests/fixtures/ui/switches.js"
S=$SWITCH_HOME/data/store.json
node -e '
const fs = require("fs"), vm = require("vm");
const ctx = { window: {} }; vm.runInNewContext(fs.readFileSync(process.argv[1], "utf8"), ctx);
const ui = ctx.window.BRIEFING, st = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
for (const k of ["user_meetings", "hidden_meetings", "removed_findings", "edit_seq", "edited_at"]) delete st[k];
st.items.forEach(i => { delete i.origin; delete i.locked; });
const k = o => JSON.stringify(Object.keys(o));
const bad = [[ui, st], [ui.status, st.status], [ui.status.sources, st.status.sources], [ui.status.sources.gmail, st.status.sources.gmail]]
  .filter(([a, b]) => k(a) !== k(b)).map(([a, b]) => k(a) + " vs " + k(b));
const off = Object.keys(ui.status.sources).filter(s => ui.status.sources[s].state === "off");
if (!off.length) bad.push("switches.js has no off source");
if (ui.status.sources.gmail.detail !== st.status.sources.gmail.detail) bad.push("off detail differs");
if (bad.length) { console.error(bad.join("\n")); process.exit(1); }
' $ROOT/tests/fixtures/ui/switches.js $S 2>>$SWITCH_HOME/stderr.log || ERRS+=("switches.js differs from a set-source store")
finish

begin "set-source on: state unknown with the turned-on detail; other settings kept; data untouched"
apply $FIX/store-valid.jsonl $N1 >/dev/null
print -r -- '{"sources":{"gmail":false,"outlook_mail":false},"later":{"x":1}}' > $H/data/settings.json
BEFORE=$(snapshot)
setsrc gmail on $N2; eq $? 0 "exit code"
J $H/data/settings.json '. == {"sources":{"gmail":true,"google_calendar":true,"outlook_mail":false,"outlook_calendar":true,"slack":true},"later":{"x":1}}'
J $S --arg n $N2 '.status.sources.gmail == {"state":"unknown","detail":"Turned on. The next update reads it.","checked_at":$n}'
J $S '.status.sources.google_calendar.state == "ok"'
eq "$(snapshot)" "$BEFORE" "data"
J $S --arg n1 $N1 '.status.last_run_at == $n1 and (.status.runs | length) == 1'
finish

begin "set-source rejects bad input with exit 1 and writes nothing"
setsrc teams off $N1; eq $? 1 "teams"
setsrc Gmail off $N1; eq $? 1 "Gmail"
setsrc gmail OFF $N1; eq $? 1 "OFF"
setsrc gmail 0 $N1; eq $? 1 "0"
setsrc gmail off not-a-date; eq $? 1 "bad NOW"
setsrc gmail off; eq $? 1 "missing NOW"
setsrc gmail off $N1 extra; eq $? 1 "extra argument"
setsrc '' off $N1; eq $? 1 "empty source"
[[ -e $H/data/settings.json || -e $S ]] && ERRS+=("a file was written")
finish

begin "gmail off: apply reports off even when the model says ok and Gmail was read; nothing new from Gmail"
setsrc gmail off $N1 >/dev/null
apply $FIX/store-valid.jsonl $N1; eq $? 0 "exit code"
J $S --arg n $N1 '.status.sources.gmail == {"state":"off","detail":"Turned off on the page","checked_at":$n}'
J $S '.status.sources.google_calendar.state == "ok" and (.meetings | length) == 2'
J $S '.items == [] and .status.runs[0].items_kept == 0 and .status.runs[0].dropped_unverified == 0'
J $S '.status.runs[0].note | contains("from sources turned off skipped")'
shape_checks
finish

begin "gmail turned off later: stored Gmail items stay until they expire, the run adds nothing new"
apply $FIX/store-valid.jsonl $N1 >/dev/null
J $S '(.items | length) == 5 and .status.sources.gmail.state == "ok"'
setsrc gmail off $N2 >/dev/null
apply $FIX/store-valid.jsonl $N3; eq $? 0 "exit code"
J $S --arg n3 $N3 '.status.sources.gmail == {"state":"off","detail":"Turned off on the page","checked_at":$n3}'
J $S --arg n1 $N1 '(.items | length) == 5 and ([.items[].updated_at] | all(. == $n1))'
apply $FIX/store-minimal.jsonl $NX; eq $? 0 "exit code far ahead"
J $S '[.items[] | select(.kind == "important_email")] | length == 0'
J $S '.status.sources.gmail.state == "off"'
finish

begin "google_calendar off: Google meetings disappear at the next apply, Outlook meetings and items stay"
apply $FIX/switch-two-calendars.jsonl $N1; eq $? 0 "exit code all on"
J $S '[.status.sources | del(.slack)[].state] == ["ok","ok","ok","ok"] and .status.sources.slack.state == "not_connected"'
J $S '[.meetings[].source] == ["google_calendar","outlook_calendar"] and (.items | length) == 2'
setsrc google_calendar off $N2 >/dev/null
J $S '(.meetings | length) == 2'
apply $FIX/switch-two-calendars.jsonl $N3; eq $? 0 "exit code"
J $S '[.meetings[] | {source, ref}] == [{"source":"outlook_calendar","ref":"AAMkOutlookEvt001="}]'
J $S '.status.sources.google_calendar.state == "off" and .status.sources.outlook_calendar.state == "ok" and .status.sources.gmail.state == "ok"'
J $S --arg n3 $N3 '[.items[].updated_at] == [$n3,$n3]'
finish

begin "Outlook mail and calendar off: both off, Outlook meetings gone, Outlook items not refreshed"
apply $FIX/switch-two-calendars.jsonl $N1 >/dev/null
setsrc outlook_mail off $N2 >/dev/null
setsrc outlook_calendar off $N2 >/dev/null
J $H/data/settings.json '.sources == {"gmail":true,"google_calendar":true,"outlook_mail":false,"outlook_calendar":false,"slack":true}'
apply $FIX/switch-two-calendars.jsonl $N3; eq $? 0 "exit code"
J $S '.status.sources.outlook_mail.state == "off" and .status.sources.outlook_calendar.state == "off"'
J $S '[.meetings[].source] == ["google_calendar"]'
J $S --arg n1 $N1 --arg n3 $N3 '[.items[] | {source, updated_at}] == [{"source":"gmail","updated_at":$n3},{"source":"outlook_mail","updated_at":$n1}]'
finish

begin "invalid runs and status calls keep the stored states in line with settings.json"
apply $FIX/store-valid.jsonl $N1 >/dev/null
setsrc gmail off $N1 >/dev/null
jq '.status.sources.gmail = {"state":"unknown","detail":"Turned off on the page","checked_at":null}' $S > $S.new && mv $S.new $S
status $N2 skipped usage_high 85; eq $? 0 "status exit"
J $S --arg n2 $N2 '.status.sources.gmail == {"state":"off","detail":"Turned off on the page","checked_at":$n2}'
jq '.status.sources.gmail.state = "unknown"' $S > $S.new && mv $S.new $S
apply $FIX/store-invalid-noresult.jsonl $N3; eq $? 2 "invalid run exit"
J $S '.status.sources.gmail.state == "off"'
print -r -- "$SETTINGS_ON" > $H/data/settings.json
status $N3 failed signed_out; eq $? 0 "status exit"
J $S --arg n3 $N3 '.status.sources.gmail == {"state":"unknown","detail":"Turned on. The next update reads it.","checked_at":$n3}'
J $S '.status.sources.google_calendar.state == "ok"'
finish

begin "damaged settings.json reads as all on, and set-source replaces it"
mkdir -p $H/data && print -r -- '{oops' > $H/data/settings.json
apply $FIX/store-valid.jsonl $N1; eq $? 0 "exit code"
J $S '.status.sources.gmail.state == "ok" and (.items | length) == 5'
setsrc outlook_calendar off $N2; eq $? 0 "set-source exit"
J $H/data/settings.json '. == {"sources":{"gmail":true,"google_calendar":true,"outlook_mail":true,"outlook_calendar":false,"slack":true}}'
finish

begin "set-source: a store write failure exits 1 and puts settings.json back"
apply $FIX/store-valid.jsonl $N1 >/dev/null
print -r -- '{"sources":{"outlook_mail":false}}' > $H/data/settings.json
SUM=$(shasum $S $H/data/settings.json)
rm $H/data/data.js && mkdir $H/data/data.js
setsrc gmail off $N2; eq $? 1 "exit code"
eq "$(shasum $S $H/data/settings.json)" "$SUM" "store.json and settings.json after the failure"
rmdir $H/data/data.js && rm $H/data/settings.json
mkdir $H/data/data.js
setsrc gmail off $N2; eq $? 1 "exit code with no settings.json before"
[[ -e $H/data/settings.json ]] && ERRS+=("settings.json left behind")
rmdir $H/data/data.js
eq "$(ls $H/data | grep -c tmp)" 0 "temp files left"
finish

begin "set-source waits for a held store lock"
mkdir -p $H/data/.store.lock
setsrc gmail off $N1 &
PID=$!
sleep 1
kill -0 $PID 2>/dev/null || ERRS+=("set-source did not wait for the held lock")
[[ -e $H/data/settings.json ]] && ERRS+=("settings.json written while the lock was held")
rmdir $H/data/.store.lock
wait $PID; eq $? 0 "exit code"
J $H/data/settings.json '.sources.gmail == false'
finish

# ---------------------------------------------------------------- page edits (section 16)

EFIX=$ROOT/tests/fixtures
N10=2026-12-08T09:00:00+03:00   # 29 days after the edits below
N11=2026-12-10T09:00:00+03:00   # 31 days after
enc() { jq -rn --arg s "$1" '$s | @uri' }
seed_edit() { mkdir -p $H/data $H/dashboard; chmod 700 $H/dashboard; cp $EFIX/edit-store.json $S; chmod 600 $S }
# chp JSON: change-preview (PRV, RC). chc JSON: change (COUT, CRC).
chp() { print -rn -- "$(enc "$1")" > $H/change.txt; PRV=$(st change-preview "" $H/change.txt $N1 2>>$H/stderr.log); RC=$? }
chc() { print -rn -- "$(enc "$1")" > $H/change.txt; COUT=$(st change "" $H/change.txt $N1 2>>$H/stderr.log); CRC=$? }
# Preview and change in one go: the preview must say $2, the change must succeed.
both() { chp "$1"; eq $RC 0 "preview exit"; eq "$PRV" "$2" "preview text"; chc "$1"; eq $CRC 0 "change exit ($COUT)" }

begin "add_meeting: preview sentence, stored in user_meetings with a um_ id, local ISO times, edit_seq 1"
seed_edit
both '{"op":"add_meeting","title":"Budget sync","date":"2026-11-10","start":"14:00","end":"15:00","location":"Room 4","notes":"Bring the deck"}' \
  'Add meeting "Budget sync" on Tue 10 Nov, 14:00 to 15:00, to your page?'
J $S '.user_meetings | length == 3'
J $S '.user_meetings[-1] | (.id | test("^um_[a-z0-9]{12}$")) and .source == "manual" and .title == "Budget sync" and .start == "2026-11-10T14:00:00+03:00" and .end == "2026-11-10T15:00:00+03:00" and .location == "Room 4" and .notes == "Bring the deck" and .ref == null and .link == null'
J $S --arg n $N1 '.edit_seq == 1 and .edited_at == $n'
J $S '.meetings | length == 2'
both '{"op":"add_meeting","title":"No end","date":"2026-11-12","start":"09:30"}' 'Add meeting "No end" on Thu 12 Nov, 09:30, to your page?'
J $S '.user_meetings[-1] | .start == "2026-11-12T09:30:00+03:00" and .end == .start and .location == null and .notes == null'
J $S '.edit_seq == 2'
finish

begin "add_item: deadline needs a date; new item is user-origin, manual source, open, stamped NOW"
seed_edit
both '{"op":"add_item","kind":"deadline","title":"  Renew licence  ","due_date":"2026-11-15","due_time":"16:00","owner":"Sara","importance":"high","summary":"Line one\nline two"}' \
  'Add the deadline "Renew licence", due 15 Nov, to your page?'
J $S --arg n $N1 '.items[-1] | (.id | test("^u_[a-z0-9]{12}$")) and .origin == "user" and .source == "manual" and .ref == null and .link == null and .status == "open" and .title == "Renew licence" and .due_date == "2026-11-15" and .due_time == "16:00" and .owner == "Sara" and .importance == "high" and .summary == "Line one\nline two" and .first_seen_at == $n and .updated_at == $n and .received_at == $n and .locked == [] and .needs_reply == false'
both '{"op":"add_item","kind":"decision","title":"Use the new vendor"}' 'Add the decision "Use the new vendor" to your page?'
J $S '.items[-1] | .importance == "medium" and .due_date == null and .kind == "decision"'
both '{"op":"add_item","kind":"action_item","title":"Call Omar","due_date":"2026-11-11"}' 'Add the action item "Call Omar", due 11 Nov, to your page?'
both '{"op":"add_item","kind":"important_email","title":"Reply to Acme"}' 'Add the important email "Reply to Acme" to your page?'
J $S '.items | length == 9 and (map(.id) | unique | length == 9)'
J $S '.edit_seq == 4'
finish

begin "edit_item: preview names the change; fields are locked, once each, for AI and user items"
seed_edit
both '{"op":"edit_item","id":"i_edit02","fields":{"due_date":"2026-11-12"}}' 'Change the deadline "Board pack slides": due date 12 Nov (was 10 Nov)?'
J $S '.items[] | select(.id == "i_edit02") | .due_date == "2026-11-12" and .locked == ["due_date"]'
both '{"op":"edit_item","id":"i_edit02","fields":{"due_date":"2026-11-13","owner":"Sara","importance":"low","status":"done","due_time":"10:00","needs_reply":true,"summary":"New note","title":"Slides final","kind":"action_item"}}' \
  'Change the deadline "Board pack slides": due date 13 Nov (was 12 Nov); owner Sara (was not set); importance low (was high); status done (was open); due time 10:00 (was not set); waiting for your reply: yes (was no); summary changed; title "Slides final" (was "Board pack slides"); type action item (was deadline)?'
J $S '.items[] | select(.id == "i_edit02") | .locked == ["due_date","owner","importance","status","due_time","needs_reply","summary","title","kind"] and .due_date == "2026-11-13" and .status == "done" and .kind == "action_item" and .title == "Slides final" and .needs_reply == true'
both '{"op":"edit_item","id":"u_user00000001","fields":{"due_date":null,"owner":"Omar"}}' 'Change the action item "Call the printer": due date cleared (was 11 Nov); owner Omar (was not set)?'
J $S '.items[] | select(.id == "u_user00000001") | .due_date == null and .owner == "Omar" and .locked == ["due_date","owner"] and .origin == "user"'
J $S '.edit_seq == 3'
finish

begin "remove_item: preview, status removed, locked gets status; edit_item then refuses it"
seed_edit
both '{"op":"remove_item","id":"i_edit01"}' 'Remove "Approve vendor shortlist" from your page?'
J $S --arg n $N1 '.items[] | select(.id == "i_edit01") | .status == "removed" and .locked == ["status"] and .updated_at == $n'
chp '{"op":"edit_item","id":"i_edit01","fields":{"owner":"x"}}'; eq $RC 1 "edit a removed item"
chp '{"op":"remove_item","id":"i_edit01"}'; eq $RC 1 "remove it twice"
finish

begin "edit_meeting (own meetings only) and remove_meeting (own deleted, calendar hidden), unhide_meetings"
seed_edit
both '{"op":"edit_meeting","id":"um_edit00000001","fields":{"start":"12:30","location":"Roof","notes":"","title":"Team lunch out"}}' \
  'Change the meeting "Team lunch": start 12:30 (was 12:00); location Roof (was Cafe); notes changed; title "Team lunch out" (was "Team lunch")?'
J $S '.user_meetings[] | select(.id == "um_edit00000001") | .title == "Team lunch out" and .start == "2026-11-10T12:30:00+03:00" and .end == "2026-11-10T13:00:00+03:00" and .location == "Roof" and .notes == null'
both '{"op":"edit_meeting","id":"um_edit00000001","fields":{"date":"2026-11-14"}}' 'Change the meeting "Team lunch out": date Sat 14 Nov (was Tue 10 Nov)?'
J $S '.user_meetings[] | select(.id == "um_edit00000001") | .start == "2026-11-14T12:30:00+03:00" and .end == "2026-11-14T13:00:00+03:00"'
M1=$(jq -r '.meetings[0].id' $S)
both '{"op":"remove_meeting","id":"'$M1'"}' 'Hide the meeting "Budget sync with Finance" from your page? It stays in your calendar.'
J $S --arg m $M1 '.hidden_meetings == [$m] and (.meetings | length == 2)'
chp '{"op":"remove_meeting","id":"'$M1'"}'; eq $RC 1 "hide twice"
both '{"op":"remove_meeting","id":"um_edit00000001"}' 'Remove your meeting "Team lunch out" from your page?'
J $S '.user_meetings | map(.id) == ["um_old000000001"]'
both '{"op":"unhide_meetings"}' 'Show the hidden meeting on your page again?'
J $S '.hidden_meetings == []'
chp '{"op":"unhide_meetings"}'; eq $RC 1 "unhide with none hidden"
eq "$PRV" "No meetings are hidden." "reason"
finish

begin "remove_finding: dropped from findings, id recorded with NOW"
seed_edit
F1=$(jq -r '.findings[0].id' $S)
both '{"op":"remove_finding","id":"'$F1'"}' 'Remove the finding "Vendor invoices keep slipping" from your page?'
J $S --arg f $F1 --arg n $N1 '.findings == [] and .removed_findings == [{"id":$f,"removed_at":$n}]'
chp '{"op":"remove_finding","id":"'$F1'"}'; eq $RC 1 "remove it twice"
finish

begin "bad input exits 1 with a plain reason, prints nothing else, and changes nothing"
seed_edit
M1=$(jq -r '.meetings[0].id' $S)
BEFORE=$(shasum $S)
typeset -a bad
bad=(
  '{"op":"explode"}' '{"op":5}' '{}' '[]' '"x"' 'null' '{"id":"i_edit01"}'
  '{"op":"add_item","kind":"deadline","title":"x","due_date":"2026-02-30"}'
  '{"op":"add_item","kind":"deadline","title":"x","due_date":"2026-13-01"}'
  '{"op":"add_item","kind":"deadline","title":"x","due_date":"12 Nov"}'
  '{"op":"add_item","kind":"deadline","title":"x"}'
  '{"op":"add_item","kind":"action_item","title":"x","due_time":"25:00"}'
  '{"op":"add_item","kind":"task","title":"x"}'
  '{"op":"add_item","kind":"decision","title":""}'
  '{"op":"add_item","kind":"decision","title":"   "}'
  '{"op":"add_item","kind":"decision","title":"'$(printf 'a%.0s' {1..141})'"}'
  '{"op":"add_item","kind":"decision","title":"ok","summary":"'$(printf 'a%.0s' {1..401})'"}'
  '{"op":"add_item","kind":"decision","title":"ok","owner":"'$(printf 'a%.0s' {1..81})'"}'
  '{"op":"add_item","kind":"decision","title":"ok","importance":"urgent"}'
  '{"op":"add_item","kind":"decision","title":"two\nlines"}'
  '{"op":"add_item","kind":"decision","title":"bell\u0007"}'
  '{"op":"add_item","kind":"decision","title":"ok","summary":"bell\u0007"}'
  '{"op":"add_item","kind":"decision","title":"ok","id":"i_edit01"}'
  '{"op":"add_item","kind":"decision","title":"ok","status":"done"}'
  '{"op":"add_item","kind":"decision","title":"ok","origin":"ai"}'
  '{"op":"add_item","kind":"decision","title":5}'
  '{"op":"edit_item","id":"i_nope","fields":{"owner":"x"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{}}'
  '{"op":"edit_item","id":"i_edit01"}'
  '{"op":"edit_item","id":"i_edit01","fields":{"colour":"red"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"status":"removed"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"locked":[]}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"due_date":"2026-02-30"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"kind":"deadline"}}'
  '{"op":"edit_item","id":"i_edit02","fields":{"due_date":null}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"needs_reply":"yes"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"title":""}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"title":"'$(printf 'a%.0s' {1..141})'"}}'
  '{"op":"edit_item","id":"../x","fields":{"owner":"x"}}'
  '{"op":"edit_item","id":"m_x","fields":{"owner":"x"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"owner":"x"},"extra":1}'
  '{"op":"remove_item","id":"i_nope"}' '{"op":"remove_item"}' '{"op":"remove_item","id":7}'
  '{"op":"add_meeting","title":"x","date":"2026-11-10","start":"15:00","end":"14:00"}'
  '{"op":"add_meeting","title":"x","date":"2026-11-10","start":"15:00","end":"15:00"}'
  '{"op":"add_meeting","title":"x","date":"2026-02-30","start":"15:00"}'
  '{"op":"add_meeting","title":"x","date":"2026-11-10","start":"24:00"}'
  '{"op":"add_meeting","title":"x","date":"2026-11-10"}'
  '{"op":"add_meeting","date":"2026-11-10","start":"09:00"}'
  '{"op":"add_meeting","title":"x","date":"2026-11-10","start":"09:00","location":"'$(printf 'a%.0s' {1..121})'"}'
  '{"op":"add_meeting","title":"x","date":"2026-11-10","start":"09:00","notes":"'$(printf 'a%.0s' {1..401})'"}'
  '{"op":"add_meeting","title":"x","date":"2026-11-10","start":"09:00","id":"um_x"}'
  '{"op":"edit_meeting","id":"'$M1'","fields":{"title":"y"}}'
  '{"op":"edit_meeting","id":"um_nope","fields":{"title":"y"}}'
  '{"op":"edit_meeting","id":"um_edit00000001","fields":{"end":"08:00"}}'
  '{"op":"edit_meeting","id":"um_edit00000001","fields":{"start":"14:00"}}'
  '{"op":"edit_meeting","id":"um_edit00000001","fields":{"date":"2026-11-31"}}'
  '{"op":"edit_meeting","id":"um_edit00000001","fields":{"source":"gmail"}}'
  '{"op":"edit_meeting","id":"um_edit00000001","fields":{}}'
  '{"op":"remove_meeting","id":"m_nope"}' '{"op":"remove_meeting","id":"i_edit01"}' '{"op":"remove_meeting","id":"um_nope"}'
  '{"op":"unhide_meetings","id":"m_x"}' '{"op":"remove_finding","id":"f_nope"}' '{"op":"remove_finding","id":"i_edit01"}'
)
typeset -i k=0
for b in "${bad[@]}"; do
  (( k++ ))
  chp "$b"; [[ $RC == 1 ]] || ERRS+=("preview #$k exit $RC for: ${b[1,80]}")
  [[ -n $PRV && $PRV != *$'\n'* && ${#PRV} -le 200 ]] || ERRS+=("preview #$k reason is not one plain line: [${PRV[1,80]}]")
  chc "$b"; [[ $CRC == 1 ]] || ERRS+=("change #$k exit $CRC for: ${b[1,80]}")
done
eq "$(shasum $S)" "$BEFORE" "store.json after every refused change"
J $S '.edit_seq == 0 and .edited_at == null'
eq "$(ls -a $H/data | grep -c -e tmp -e lock)" 0 "temp or lock files left"
finish

begin "a change file that is empty, not encoded, over 16000 characters or missing is refused"
seed_edit
BEFORE=$(shasum $S)
: > $H/change.txt; st change-preview "" $H/change.txt $N1 >/dev/null 2>&1; eq $? 1 "empty file"
print -rn -- '{"op":"remove_item","id":"i_edit01"}' > $H/change.txt; st change "" $H/change.txt $N1 >/dev/null 2>&1; eq $? 1 "raw JSON, not percent-encoded"
print -rn -- '%7B%22op%22%3A%22remove_item%22%2C%22id%22%3A%22i_edit01%22%7D%' > $H/change.txt; st change "" $H/change.txt $N1 >/dev/null 2>&1; eq $? 1 "dangling percent"
print -rn -- '%E0%A4%A' > $H/change.txt; st change "" $H/change.txt $N1 >/dev/null 2>&1; eq $? 1 "broken UTF-8 escape"
print -rn -- '%ff%fe' > $H/change.txt; st change "" $H/change.txt $N1 >/dev/null 2>&1; eq $? 1 "invalid UTF-8"
print -rn -- "$(printf 'a%.0s' {1..16001})" > $H/change.txt; st change "" $H/change.txt $N1 >/dev/null 2>&1; eq $? 1 "over 16000 characters"
st change "" $H/nothing-here.txt $N1 >/dev/null 2>&1; eq $? 1 "missing file"
st change "" $H/change.txt not-a-date >/dev/null 2>&1; eq $? 1 "bad NOW"
st change "" >/dev/null 2>&1; eq $? 1 "no arguments"
eq "$(shasum $S)" "$BEFORE" "store.json"
finish

begin "arabic text and quotes survive the percent-encoded round trip"
seed_edit
both '{"op":"add_item","kind":"decision","title":"اعتماد \"الخطة\" é 😀"}' 'Add the decision "اعتماد "الخطة" é 😀" to your page?'
J $S '.items[-1].title == "اعتماد \"الخطة\" é 😀"'
finish

begin "page token: 64 hex, mode 600, stable across saves, in both data.js copies and never in store.json"
seed_edit
both '{"op":"remove_item","id":"i_edit03"}' 'Remove "Move training to Q1" from your page?'
T=$H/data/page-token
[[ $(<$T) =~ '^[0-9a-f]{64}$' ]] || ERRS+=("token is not 64 lowercase hex: [$(<$T)]")
eq "$(stat -f %Lp $T)" 600 "page-token mode"
TOK1=$(<$T)
both '{"op":"remove_item","id":"i_edit04"}' 'Remove "Contract renewal from Acme" from your page?'
eq "$(<$T)" "$TOK1" "token after a second save"
status $N2 failed timeout; eq $? 0 "status call"
eq "$(<$T)" "$TOK1" "token after a status save"
grep -q "\"page_token\": \"$TOK1\"" $H/data/data.js || ERRS+=("data/data.js has no page_token")
grep -q "\"page_token\": \"$TOK1\"" $H/dashboard/data.js || ERRS+=("dashboard/data.js has no page_token")
cmp -s $H/data/data.js $H/dashboard/data.js || ERRS+=("the two data.js copies differ")
grep -q page_token $S && ERRS+=("store.json has page_token")
grep -q $TOK1 $S && ERRS+=("store.json has the token")
print -rn -- 'not-a-token' > $T
both '{"op":"remove_item","id":"i_edit02"}' 'Remove "Board pack slides" from your page?'
[[ $(<$T) =~ '^[0-9a-f]{64}$' && $(<$T) != $TOK1 ]] || ERRS+=("a malformed token file was not replaced")
eq "$(stat -f %Lp $T)" 600 "page-token mode after replace"
finish

# ---------------------------------------------------------------- settings from the page (section 17)

DEFAULT_TIMES='07:00, 09:00, 11:00, 13:00, 15:00, 17:00, 19:00, 21:00'
begin "settings: each key valid, preview lists only the changes, settings.json is mode 600, edit_seq and the schedule follow"
seed_edit
both '{"op":"settings","prefs":{"refresh_hours":[16,8,12,8]}}' "Update times: $DEFAULT_TIMES -> 08:00, 12:00, 16:00"
J $H/data/settings.json '.prefs == {"refresh_hours":[8,12,16]}'
eq "$(stat -f %Lp $H/data/settings.json)" 600 "settings.json mode"
J $S --arg n $N1 '.edit_seq == 1 and .edited_at == $n and .status.schedule.hours == [8,12,16]'
both '{"op":"settings","prefs":{"meetings_days_ahead":14,"due_soon_days":3,"max_full_reads":25}}' \
$'Meetings shown for the next 14 days (was 7)\nA deadline is due soon within 3 days (was 7)\nEmails Claude reads in full per update: 25 (was 15)'
both '{"op":"settings","prefs":{"important_people":["Sara Ali","ceo@example.com"],"flag_topics":["board pack"],"ignore_senders":["News@Example.com","@example.org"]}}' \
$'Important people: added Sara Ali, ceo@example.com\nTopics to always flag: added board pack\nIgnored senders: added News@Example.com, example.org'
both '{"op":"settings","prefs":{"important_people":["Bob"]}}' 'Important people: added Bob; removed Sara Ali, ceo@example.com'
both '{"op":"settings","prefs":{"own_instructions":"Audit mail always matters.\nIgnore parking."}}' $'Your own instructions: "Audit mail always matters.\nIgnore parking."'
both '{"op":"settings","prefs":{"own_instructions":""}}' 'Your own instructions: cleared'
J $H/data/settings.json '.prefs == {"refresh_hours":[8,12,16],"meetings_days_ahead":14,"due_soon_days":3,"max_full_reads":25,"important_people":["Bob"],"flag_topics":["board pack"],"ignore_senders":["News@Example.com","example.org"],"own_instructions":""}'
J $S '.edit_seq == 6'
# data.js (both copies) carries the effective values and the defaults, store.json does not
grep -q '"settings"' $S && ERRS+=("store.json has settings")
cmp -s $H/data/data.js $H/dashboard/data.js || ERRS+=("the two data.js copies differ")
node -e '
const t = require("fs").readFileSync(process.argv[1], "utf8"); const w = {}; new Function("window", t)(w);
const s = w.BRIEFING.settings;
if (JSON.stringify(s.prefs.refresh_hours) !== "[8,12,16]" || s.prefs.max_full_reads !== 25 || s.defaults.max_full_reads !== 15 ||
    JSON.stringify(s.defaults.refresh_hours) !== "[7,9,11,13,15,17,19,21]" || s.defaults.due_soon_days !== 7) process.exit(1);
' $H/data/data.js || ERRS+=("data.js settings are wrong")
finish

begin "settings: nothing to change, and reset puts every default back"
seed_edit
chp '{"op":"settings","prefs":{"due_soon_days":7}}'; eq $RC 1 "same as the default"; eq "$PRV" "Nothing to change." "text"
chp '{"op":"settings","prefs":{}}'; eq $RC 1 "empty prefs"; eq "$PRV" "Nothing to change." "text"
both '{"op":"settings","prefs":{"due_soon_days":3,"important_people":["Sara Ali"]}}' $'A deadline is due soon within 3 days (was 7)\nImportant people: added Sara Ali'
chp '{"op":"settings","prefs":{"due_soon_days":3}}'; eq $RC 1 "same as the saved value"; eq "$PRV" "Nothing to change." "text"
both '{"op":"reset_settings"}' 'Put all settings back to their defaults?'
J $H/data/settings.json 'has("prefs") | not'
J $S '.edit_seq == 2 and .status.schedule.hours == [7,9,11,13,15,17,19,21]'
chp '{"op":"settings","prefs":{"due_soon_days":3}}'; eq $RC 0 "settable again after the reset"
# a source switch in the same file survives both ops
print -r -- '{"sources":{"gmail":false,"google_calendar":true,"outlook_mail":true,"outlook_calendar":true,"slack":true},"prefs":{"max_full_reads":9}}' > $H/data/settings.json
both '{"op":"reset_settings"}' 'Put all settings back to their defaults?'
J $H/data/settings.json '.sources.gmail == false and has("prefs") == false'
both '{"op":"settings","prefs":{"max_full_reads":20}}' 'Emails Claude reads in full per update: 20 (was 15)'
J $H/data/settings.json '.sources.gmail == false and .prefs.max_full_reads == 20'
finish

begin "settings: a config default shows as the starting value (REFRESH_HOURS, MAX_FULL_READS)"
seed_edit
cp $ROOT/app/config.default $H/config.default 2>/dev/null
mkdir -p $H/app && cp $ROOT/app/config.default $H/app/config.default
print -r -- $'REFRESH_HOURS="6 18"\nMAX_FULL_READS="12"' > $H/config
chp '{"op":"settings","prefs":{"refresh_hours":[6,18,20],"max_full_reads":12}}'; eq $RC 0 "preview"
eq "$PRV" 'Update times: 06:00, 18:00 -> 06:00, 18:00, 20:00' "only the hours changed"
finish

begin "settings: bad input exits 1 with a plain reason and changes nothing"
seed_edit
cp $EFIX/settings-prefs.json $H/data/settings.json
BEFORE=$(shasum $S $H/data/settings.json)
LONG1000=$(printf 'a%.0s' {1..1001})
typeset -a badset
badset=(
  '{"op":"settings"}' '{"op":"settings","prefs":[]}' '{"op":"settings","prefs":"x"}' '{"op":"settings","prefs":{},"extra":1}'
  '{"op":"settings","prefs":{"model":"opus"}}' '{"op":"settings","prefs":{"USAGE_PAUSE_AT":0.1}}'
  '{"op":"settings","prefs":{"refresh_hours":[]}}' '{"op":"settings","prefs":{"refresh_hours":[24]}}' '{"op":"settings","prefs":{"refresh_hours":[-1]}}'
  '{"op":"settings","prefs":{"refresh_hours":["7"]}}' '{"op":"settings","prefs":{"refresh_hours":[7.5]}}' '{"op":"settings","prefs":{"refresh_hours":7}}'
  '{"op":"settings","prefs":{"meetings_days_ahead":0}}' '{"op":"settings","prefs":{"meetings_days_ahead":31}}' '{"op":"settings","prefs":{"meetings_days_ahead":"7"}}'
  '{"op":"settings","prefs":{"due_soon_days":0}}' '{"op":"settings","prefs":{"due_soon_days":31}}' '{"op":"settings","prefs":{"due_soon_days":2.5}}'
  '{"op":"settings","prefs":{"max_full_reads":4}}' '{"op":"settings","prefs":{"max_full_reads":51}}' '{"op":"settings","prefs":{"max_full_reads":null}}'
  '{"op":"settings","prefs":{"important_people":"Sara"}}' '{"op":"settings","prefs":{"important_people":[5]}}'
  '{"op":"settings","prefs":{"important_people":["'$(printf 'a%.0s' {1..81})'"]}}'
  '{"op":"settings","prefs":{"important_people":["tab\there"]}}' '{"op":"settings","prefs":{"flag_topics":["line\nbreak"]}}'
  '{"op":"settings","prefs":{"flag_topics":'"[$(printf '"t%s",' {1..31} | sed 's/,$//')]"'}}'
  '{"op":"settings","prefs":{"ignore_senders":["not an email"]}}' '{"op":"settings","prefs":{"ignore_senders":["a@b"]}}'
  '{"op":"settings","prefs":{"ignore_senders":["-from:x.com y"]}}' '{"op":"settings","prefs":{"ignore_senders":["a@b.com)"]}}'
  '{"op":"settings","prefs":{"ignore_senders":['"$(printf '"d%s.com",' {1..51} | sed 's/,$//')"']}}'
  '{"op":"settings","prefs":{"own_instructions":"'$LONG1000'"}}' '{"op":"settings","prefs":{"own_instructions":"bell\u0007"}}'
  '{"op":"settings","prefs":{"own_instructions":5}}' '{"op":"settings","prefs":{"own_instructions":"tab\there"}}'
  '{"op":"reset_settings","prefs":{}}' '{"op":"reset_settings","x":1}'
)
for b in $badset; do
  chp "$b"; eq $RC 1 "preview exit for ${b:0:70}"
  [[ -n $PRV && $PRV != *$'\n'* && ${#PRV} -le 600 ]] || ERRS+=("reason is not one short line for ${b:0:70}: [$PRV]")
  chc "$b"; eq $CRC 1 "change exit for ${b:0:70}"
done
eq "$(shasum $S $H/data/settings.json)" "$BEFORE" "store.json and settings.json after every refusal"
# exactly 1000 characters and 50 senders are fine
chp '{"op":"settings","prefs":{"own_instructions":"'${LONG1000[1,1000]}'"}}'; eq $RC 0 "1000 characters"
chp '{"op":"settings","prefs":{"ignore_senders":['"$(printf '"d%s.com",' {1..50} | sed 's/,$//')"']}}'; eq $RC 0 "50 senders"
finish

begin "settings: a 999-character own_instructions text shows in full in the preview and is saved"
seed_edit
LONGTXT=$(printf 'Word%.0s ' {1..200}); LONGTXT=${LONGTXT%% }
chp '{"op":"settings","prefs":{"own_instructions":"'$LONGTXT'"}}'; eq $RC 0 "preview exit"
(( ${#PRV} <= 1600 )) || ERRS+=("preview has ${#PRV} characters")
[[ $PRV == "Your own instructions: \"$LONGTXT\"" ]] || ERRS+=("preview shape: ${PRV:0:60} ... ${PRV: -30}")
chc '{"op":"settings","prefs":{"own_instructions":"'$LONGTXT'"}}'; eq $CRC 0 "change exit"
J $H/data/settings.json --arg t "$LONGTXT" '.prefs.own_instructions == $t'
finish

begin "settings: Arabic text and quotes survive; a store write failure puts settings.json back"
seed_edit
ARAB2=$'اعتماد خطة التدريب \U0001F600 للربع'   # no U+2028 here: it is refused in settings text
both '{"op":"settings","prefs":{"important_people":["'$ARAB2'"],"own_instructions":"قل \"مرحبا\""}}' $'Important people: added '$ARAB2$'\nYour own instructions: "قل \"مرحبا\""'
J $H/data/settings.json --arg a "$ARAB2" '.prefs.important_people == [$a]'
SUM=$(shasum $S $H/data/settings.json)
mkdir -p $H/data/data.js.d; rm -rf $H/data/data.js.d; rm -f $H/data/data.js; mkdir $H/data/data.js
chc '{"op":"settings","prefs":{"due_soon_days":3}}'; eq $CRC 1 "write failure exit"
rmdir $H/data/data.js
eq "$(shasum $S $H/data/settings.json)" "$SUM" "store.json and settings.json after the failure"
finish

begin "status and apply use his update times for the next-update time"
seed_edit
both '{"op":"settings","prefs":{"refresh_hours":[12,20]}}' "Update times: $DEFAULT_TIMES -> 12:00, 20:00"
status $N1 failed timeout; eq $? 0 "status call"
J $S '.status.schedule.hours == [12,20]'
jq -e '.status.message | test("12:00")' $S >/dev/null || ERRS+=("message does not name 12:00: $(jq -r .status.message $S)")
finish

begin "apply never overwrites a locked field, keeps removed and user items, hides and removed findings stay"
seed_edit
M1=$(jq -r '.meetings[0].id' $S); F1=$(jq -r '.findings[0].id' $S)
chc '{"op":"edit_item","id":"i_edit02","fields":{"due_date":"2026-11-12"}}'; eq $CRC 0 "lock the due date"
chc '{"op":"remove_item","id":"i_edit01"}'; eq $CRC 0 "remove an AI item"
chc '{"op":"remove_meeting","id":"'$M1'"}'; eq $CRC 0 "hide a calendar meeting"
chc '{"op":"remove_finding","id":"'$F1'"}'; eq $CRC 0 "remove a finding"
jq '.hidden_meetings += ["m_gone"]' $S > $H/tmp.json && mv $H/tmp.json $S
USER_BEFORE=$(jq -S '.items[] | select(.id == "u_user00000001")' $S)
UPD_BEFORE=$(jq -r '.items[] | select(.id == "i_edit01") | .updated_at' $S)
apply $EFIX/edit-apply.jsonl $N2; eq $? 0 "apply exit"
J $S '.items[] | select(.id == "i_edit02") | .due_date == "2026-11-12" and .importance == "medium" and .summary == "Moved by the AI" and .locked == ["due_date"]'
J $S --arg u "$UPD_BEFORE" '.items[] | select(.id == "i_edit01") | .status == "removed" and .updated_at == $u and .importance == "high"'
eq "$(jq -S '.items[] | select(.id == "u_user00000001")' $S)" "$USER_BEFORE" "user item"
J $S '[.items[] | select(.origin == "user")] | length == 1'
J $S '.items[] | select(.id == "i_edit03") | .summary == "Still the same decision" and .origin == "ai" and .locked == []'
J $S '[.items[] | select(.title == "A new email")] | length == 1 and .[0].origin == "ai" and .[0].locked == []'
J $S --arg m $M1 '.hidden_meetings == [$m] and (.meetings | length == 2)'
J $S '.user_meetings | map(.id) == ["um_edit00000001"]'
J $S '.findings | map(.title) == ["Another pattern"]'
J $S --arg f $F1 '.removed_findings | map(.id) == [$f]'
J $S '.edit_seq == 4 and .edited_at == "2026-11-09T09:00:00+03:00"'
shape_checks
finish
EDIT_HOME=$H

begin "a removed item and a removed finding are forgotten 30 days later; user items expire by the normal rules"
H=$EDIT_HOME; S=$H/data/store.json
apply $EFIX/edit-apply.jsonl $N10; eq $? 0 "apply exit (29 days)"
J $S '[.items[] | select(.id == "i_edit01")] | length == 1'
J $S '.removed_findings | length == 1'
J $S '.findings | map(.title) == ["Another pattern"]'
apply $EFIX/edit-apply.jsonl $N11; eq $? 0 "apply exit (31 days)"
J $S '[.items[] | select(.id == "i_edit01")] | length == 0'
J $S '[.items[] | select(.id == "u_user00000001")] | length == 0'
J $S '.removed_findings == []'
finish

begin "apply keeps hidden ids only for stored meetings and clears user meetings 7 days after they end"
seed_edit
jq '.hidden_meetings = ["m_gone", .meetings[1].id]' $S > $H/tmp.json && mv $H/tmp.json $S
M2=$(jq -r '.meetings[1].id' $S)
apply $EFIX/edit-apply.jsonl $N1; eq $? 0 "apply exit"
J $S --arg m $M2 '.hidden_meetings == [$m]'
J $S '.user_meetings | map(.id) == ["um_edit00000001"]'
J $S '.edit_seq == 0 and .edited_at == null'
finish

# ---------------------------------------------------------------- common.js helpers used by T3 and T4

begin "common.js helpers: norm, hash36, dates, schedule, messages, config"
mkdir -p $H/app/bin $H/app/lib && cp $COMMON_JS $H/app/lib/common.js
print -r -- 'MODEL="opus" # comment
REFRESH_HOURS="8 20"
SKILLS_DIR="$HOME/.claude/skills"
QUOTED='"'"'$HOME/x'"'"'' > $H/config
cat > $H/app/lib/t.js <<'EOF'
var C = (function () {
  ObjC.import('Foundation');
  var a = $.NSProcessInfo.processInfo.arguments, file = null;
  for (var i = 1; i < a.count; i++) {
    var s = a.objectAtIndex(i).js;
    if (s === '-l' || s === '-s') { i++; continue; }
    if (s.charAt(0) !== '-') { file = s; break; }
  }
  var dir = $(file).stringByStandardizingPath.stringByDeletingLastPathComponent.js || '.';
  var t = $.NSString.stringWithContentsOfFileEncodingError(dir + '/common.js', $.NSUTF8StringEncoding, null);
  return (0, eval)(t.js + '\n;C');
})();
function run(argv) {
  var home = argv[0], now = C.parseISO('2026-11-09T09:00:00+03:00'), cfg = C.loadConfig(home);
  var out = {
    norm: C.norm('  Re: Q4 Budget -- FINAL!!  '),
    normArabic: C.norm('اِعتماد') === C.norm('اعتماد'),
    normLen: Array.from(C.norm(new Array(100).join('ab'))).length,
    hashEmpty: C.hash36(''),
    iso: C.isoLocal(now),
    isoZ: C.isoLocal(C.parseISO('2026-11-09T06:00:00Z')),
    noOffset: C.localDateTimeNoOffset(C.parseISO('2026-11-09T23:59:00')),
    localDate: C.localDate(now),
    bad: [C.parseISO('2026-02-30'), C.parseISO('nope'), C.parseISO('2026-11-09T25:00:00Z')],
    next: C.isoLocal(C.nextScheduledHour([7, 9, 11], now)),
    nextTomorrow: C.isoLocal(C.nextScheduledHour('7 9', C.parseISO('2026-11-09T21:30:00+03:00'))),
    tz: C.tzName(),
    msg: C.messageFor('usage_high', { pct: 85, time: '11:00' }),
    success: C.messageFor('success'),
    unknown: C.messageFor('nope'),
    cfg: { MODEL: cfg.MODEL, REFRESH_HOURS: cfg.REFRESH_HOURS, SKILLS_DIR: cfg.SKILLS_DIR, QUOTED: cfg.QUOTED, KEEP_RUN_LOGS: cfg.KEEP_RUN_LOGS },
    conn: [C.connectorOf('mcp__claude_ai_Gmail__get_thread'), C.connectorOf('ToolSearch'), C.connectorOfSource('teams'), C.connectorOfServer('claude.ai Google Calendar')],
    appDir: C.appDir(),
    paths: (function (p) { return [p.store, p.configDefault, p.schema('output'), p.prompt('analyze')]; })(C.paths(home))
  };
  return JSON.stringify(out);
}
EOF
cp $ROOT/app/config.default $H/app/config.default
OUT=$(HOME=/Users/tester osascript -l JavaScript $H/app/lib/t.js $H 2>>$H/stderr.log)
print -r -- "$OUT" > $H/out.json
J $H/out.json '.norm == "re q4 budget final" and .normArabic == true and .normLen == 60'
eq "$(jq -r .hashEmpty $H/out.json)" "$(node -e 'console.log((0x811c9dc5).toString(36))')" "hash36 of empty"
J $H/out.json '.iso == "2026-11-09T09:00:00+03:00" and .isoZ == "2026-11-09T09:00:00+03:00" and .noOffset == "2026-11-09T23:59:00" and .localDate == "2026-11-09"'
J $H/out.json '.bad == [null,null,null]'
J $H/out.json '.next == "2026-11-09T11:00:00+03:00" and .nextTomorrow == "2026-11-10T07:00:00+03:00" and .tz == "Asia/Qatar"'
J $H/out.json '.msg == {"message":"Skipped an update to save your Claude allowance (85% of the 5-hour limit used). Next try at 11:00.","level":"info"} and .success == {"message":null,"level":null} and .unknown == null'
J $H/out.json '.cfg == {"MODEL":"opus","REFRESH_HOURS":"8 20","SKILLS_DIR":"/Users/tester/.claude/skills","QUOTED":"$HOME/x","KEEP_RUN_LOGS":"5"}'
J $H/out.json '.conn == ["gmail",null,"microsoft_365","google_calendar"]'
J $H/out.json --arg h "$H" '.appDir == ($h + "/app") and .paths == [($h + "/data/store.json"), ($h + "/app/config.default"), ($h + "/app/prompt/output.schema.json"), ($h + "/app/prompt/analyze.md")]'
finish


# ---------- section 18: health warnings ----------
D4=2026-11-13T13:00:00+03:00
apv() { local v=$1; shift; BRIEFING_CLAUDE_VERSION=$v BRIEFING_HOME=$H osascript -l JavaScript $STORE_JS apply "" "$@" 2>>$H/stderr.log }
stv() { local v=$1; shift; BRIEFING_CLAUDE_VERSION=$v BRIEFING_HOME=$H osascript -l JavaScript $STORE_JS status "" "$@" 2>>$H/stderr.log }

begin "a Claude Code version change shows for 3 days: info while runs work, warning after a failure"
apv 2.1.309 $FIX/store-valid.jsonl $N1 >/dev/null
J $S '.status.claude == {"version":"2.1.309","previous":null,"changed_at":null} and .status.health == []'
apv 2.1.321 $FIX/store-valid.jsonl $N2 >/dev/null
J $S --arg n "$N2" '.status.claude == {"version":"2.1.321","previous":"2.1.309","changed_at":$n}'
J $S '.status.health | length == 1 and .[0].code == "claude_updated" and .[0].level == "info" and (.[0].text | test("from 2.1.309 to 2.1.321 on 9 Nov"))'
grep -q '"claude_updated"' $H/data/data.js || ERRS+=("data.js has no health entry")
stv 2.1.321 $N3 failed claude_missing >/dev/null
J $S '.status.health[0].level == "warning" and (.status.health[0].text | test("last update failed"))'
apv 2.1.321 $FIX/store-valid.jsonl $D4 >/dev/null
J $S '.status.health == [] and .status.claude.previous == "2.1.309"'
apv "not a version" $FIX/store-valid.jsonl $D4 >/dev/null
J $S '.status.claude.version == "2.1.321"'
finish

begin "an answer in the wrong format gives an error notice that names a recent Claude Code update"
apv 2.1.309 $FIX/store-valid.jsonl $N1 >/dev/null
apv 2.1.321 $FIX/store-invalid-nostructured.jsonl $N2 >/dev/null
J $S '.status.last_run_ok == false and (.status.health | map(.code)) == ["format","claude_updated"]'
J $S '.status.health[0].level == "error" and (.status.health[0].text | test("not in the expected format \\(No structured output\\).*updated to 2.1.321"))'
J $S '.status.health[1].level == "warning"'
apv 2.1.321 $FIX/store-invalid-noresult.jsonl $N3 >/dev/null
J $S '(.status.health | map(.code)) == ["claude_updated"]'
finish

begin "malformed records in an otherwise good answer give a warning; a clean run clears it"
node -e 'const fs=require("fs");process.stdout.write(fs.readFileSync(process.argv[1],"utf8").split("\n").map(l=>{let o;try{o=JSON.parse(l)}catch(e){return l}if(o.type==="result")o.structured_output.items.push({kind:"nonsense",title:"x"},{title:"no kind"});return JSON.stringify(o)}).join("\n"))' $FIX/store-valid.jsonl > $H/malformed.jsonl
apv 2.1.309 $H/malformed.jsonl $N1 >/dev/null
J $S '.status.last_run_ok == true and (.status.health | length) == 1 and .status.health[0].code == "malformed" and (.status.health[0].text | startswith("2 records"))'
apv 2.1.309 $FIX/store-valid.jsonl $N2 >/dev/null
J $S '.status.health == []'
finish

# ---------------------------------------------------------------- access requests (section 19)

AID() { jq -r --arg t "$1" '.items[] | select(.title == $t) | .id' $S }
ACCESS_BOOL_KEYS='["send_to_name","send_to_email","draft_subject","draft_body","sent_at","sent_ref","answer","answer_at","answer_ref"]'

begin "access apply: an address kept only when written in the tool results, links removed, unevidenced sent and answer refs dropped"
apply $FIX/access-valid.jsonl $N1; eq $? 0 "exit code"
shape_checks
J $S '[.items[] | select(.kind == "access_request")] | length == 5'
J $S '.items[] | select(.title == "SAP read access for Sara Ali") | .send_to_email == "omar.hassan@example.com" and .send_to_name == "Omar Hassan" and .sent_ref == "18fsent0000001" and .sent_at == "2026-11-08T12:00:00+03:00" and .answer == "accepted" and .answer_ref == "18freply000001" and .answer_at == "2026-11-08T15:30:00+03:00" and .status == "done" and .origin == "ai" and .locked == []'
J $S '.items[] | select(.title == "SAP read access for Sara Ali") | (.draft_body | contains("[link removed]") and (contains("http") | not)) and (.draft_body | test("^Hi Omar, Rana asked for SAP read access for Sara Ali \\(see \\[link removed\\] and \\[link removed\\] Please accept")) and .draft_subject == "Access request: SAP read access for Sara Ali"'
J $S '.items[] | select(.title == "Finance folder access for Khalid") | .send_to_email == null and .send_to_name == "Hamad Nasser" and .sent_at == null and .sent_ref == null and .answer == null and .answer_at == null and .answer_ref == null and .status == "open"'
J $S '.items[] | select(.kind == "access_request" and .source == "gmail" and .ref == "18faccess0003") | .send_to_email == "MONA.SALEM@example.com" and .send_to_name == "منى السالم" and (.draft_body | startswith("مرحبا منى")) and .draft_subject == "طلب صلاحية: النظام لأحمد"'
J $S '.items[] | select(.title == "Audit group access for Reem") | .send_to_email == null and .send_to_name == "The group owner" and .status == "open"'
J $S '.items[] | select(.title == "Shared mailbox for Faisal") | .source == "outlook_mail" and .send_to_email == "lina.saad@example.org"'
J $S --argjson k "$ACCESS_BOOL_KEYS" '.items[] | select(.kind == "important_email") | . as $i | $k | all(. as $f | $i[$f] == null)'
J $S '[.items[] | select(.title == "Missing message request")] | length == 0'
J $S '.status.runs[0].items_in == 7 and .status.runs[0].items_kept == 6 and .status.runs[0].dropped_unverified == 0'
J $S '.status.health | map(.code) | index("malformed") != null'
finish

begin "access apply: a locked send_to_email survives a later run; run updates change the rest; a locked status keeps an answered request open"
apply $FIX/access-valid.jsonl $N1 >/dev/null
SAP=$(AID "SAP read access for Sara Ali"); FIN=$(AID "Finance folder access for Khalid"); AUD=$(AID "Audit group access for Reem")
chc '{"op":"edit_item","id":"'$SAP'","fields":{"send_to_email":"mine@example.com","status":"open"}}'; eq $CRC 0 "edit exit ($COUT)"
J $S --arg i $SAP '.items[] | select(.id == $i) | .send_to_email == "mine@example.com" and .status == "open" and (.locked | index("send_to_email") != null)'
apply $FIX/access-update.jsonl $N2; eq $? 0 "exit code"
J $S --arg i $SAP '.items[] | select(.id == $i) | .send_to_email == "mine@example.com" and .status == "open" and .draft_subject == "New subject from the run" and .draft_body == "New text from the run." and .answer == "accepted" and .send_to_name == "Omar H."'
J $S --arg i $FIN '.items[] | select(.id == $i) | .send_to_email == null and .sent_ref == "18fsent0000001" and .sent_at == "2026-11-08T12:00:00+03:00" and .answer == null and .status == "open" and .draft_subject == "New subject from the run"'
J $S --arg i $AUD '.items[] | select(.id == $i) | .send_to_email == "omar.hassan@example.com" and .answer == null and .answer_ref == null and .status == "open"'
J $S '.items | map(select(.kind == "access_request")) | length == 5'
finish

begin "access apply: an accepted answer sets status done again when status is not locked"
apply $FIX/access-valid.jsonl $N1 >/dev/null
SAP=$(AID "SAP read access for Sara Ali")
jq --arg i $SAP '(.items[] | select(.id == $i)) |= (.status = "open")' $S > $S.new && mv $S.new $S
apply $FIX/access-update.jsonl $N2; eq $? 0 "exit code"
J $S --arg i $SAP '.items[] | select(.id == $i) | .status == "done" and .answer == "accepted" and .send_to_email == "omar.hassan@example.com"'
finish

begin "access expiry: open requests go 30 days after received_at, done ones 2 days after their last update"
apply $FIX/access-valid.jsonl $N1 >/dev/null
apply $FIX/access-update.jsonl $N10; eq $? 0 "exit code"
J $S '[.items[] | select(.kind == "access_request")] | length == 5'
apply $FIX/access-update.jsonl $N11; eq $? 0 "exit code"
J $S '[.items[] | select(.kind == "access_request") | .title] == ["SAP read access for Sara Ali"]'
J $S '.items[] | select(.title == "SAP read access for Sara Ali") | .status == "done"'
apply $FIX/access-valid.jsonl $N1 >/dev/null
jq '(.items[] | select(.title == "SAP read access for Sara Ali")) |= (.updated_at = "2026-11-06T09:00:00+03:00")' $S > $S.new && mv $S.new $S
apply $FIX/store-minimal.jsonl $N1 >/dev/null
J $S '[.items[] | select(.kind == "access_request") | .title] | index("SAP read access for Sara Ali") == null and length == 4'
finish

begin "access change channel: add_item for the kind, preview sentences, strict validation"
seed_edit
both '{"op":"add_item","kind":"access_request","title":"  SAP read access for Sara Ali ","send_to_name":"Omar Hassan","send_to_email":"omar@example.com","draft_subject":"Access: SAP for Sara","draft_body":"Hi Omar,\nplease accept or decline https://x.example/y by reply.","summary":"Asked by Rana"}' \
  'Add the access request "SAP read access for Sara Ali", to go to omar@example.com, to your page?'
J $S --arg n $N1 '.items[-1] | (.id | test("^u_[a-z0-9]{12}$")) and .kind == "access_request" and .origin == "user" and .source == "manual" and .status == "open" and .title == "SAP read access for Sara Ali" and .send_to_name == "Omar Hassan" and .send_to_email == "omar@example.com" and .draft_subject == "Access: SAP for Sara" and .draft_body == "Hi Omar,\nplease accept or decline [link removed] by reply." and .summary == "Asked by Rana" and .sent_at == null and .answer == null and .received_at == $n and .locked == []'
both '{"op":"add_item","kind":"access_request","title":"No address","draft_subject":"s","draft_body":"b"}' 'Add the access request "No address" to your page?'
J $S '.items[-1] | .send_to_email == null and .send_to_name == null and .summary == ""'
both '{"op":"add_item","kind":"access_request","title":"Empty address","send_to_email":"","draft_subject":"s","draft_body":"b"}' 'Add the access request "Empty address" to your page?'
J $S '.items[-1].send_to_email == null'
J $S --argjson k "$ITEM_KEYS" '.items | all(keys_unsorted == $k)'
finish

begin "access change channel: edit_item sets each field, locks it under its own name, and previews in plain words"
seed_edit
chc '{"op":"add_item","kind":"access_request","title":"SAP read access for Sara Ali","draft_subject":"Subj","draft_body":"Body"}'
AX=$(AID "SAP read access for Sara Ali")
both '{"op":"edit_item","id":"'$AX'","fields":{"send_to_email":"omar@example.com"}}' 'Change who "SAP read access for Sara Ali" goes to: omar@example.com (was nobody)?'
J $S --arg i $AX '.items[] | select(.id == $i) | .send_to_email == "omar@example.com" and .locked == ["send_to_email"]'
both '{"op":"edit_item","id":"'$AX'","fields":{"send_to_name":"Omar Hassan"}}' 'Change who "SAP read access for Sara Ali" goes to: Omar Hassan (was nobody)?'
both '{"op":"edit_item","id":"'$AX'","fields":{"send_to_email":""}}' 'Change who "SAP read access for Sara Ali" goes to: nobody (was omar@example.com)?'
J $S --arg i $AX '.items[] | select(.id == $i) | .send_to_email == null and .send_to_name == "Omar Hassan"'
both '{"op":"edit_item","id":"'$AX'","fields":{"draft_subject":"New subject"}}' 'Change the subject of the message for "SAP read access for Sara Ali" to "New subject"?'
both '{"op":"edit_item","id":"'$AX'","fields":{"draft_body":"Line one\nsee http://a.example/b"}}' 'Change the message for "SAP read access for Sara Ali"?'
J $S --arg i $AX '.items[] | select(.id == $i) | .draft_subject == "New subject" and .draft_body == "Line one\nsee [link removed]"'
both '{"op":"edit_item","id":"'$AX'","fields":{"sent":true}}' 'Mark "SAP read access for Sara Ali" as sent?'
J $S --arg i $AX --arg n $N1 '.items[] | select(.id == $i) | .sent_at == $n and .sent_ref == null and (.locked | index("sent") != null)'
both '{"op":"edit_item","id":"'$AX'","fields":{"answer":"declined"}}' 'Mark "SAP read access for Sara Ali" as declined?'
J $S --arg i $AX --arg n $N1 '.items[] | select(.id == $i) | .answer == "declined" and .answer_at == $n and .status == "done" and (.locked | index("answer") != null) and (.locked | index("status") == null)'
both '{"op":"edit_item","id":"'$AX'","fields":{"answer":""}}' 'Clear the answer to "SAP read access for Sara Ali"?'
J $S --arg i $AX '.items[] | select(.id == $i) | .answer == null and .answer_at == null and .answer_ref == null'
both '{"op":"edit_item","id":"'$AX'","fields":{"sent":false}}' 'Mark "SAP read access for Sara Ali" as not sent?'
J $S --arg i $AX '.items[] | select(.id == $i) | .sent_at == null and .sent_ref == null'
both '{"op":"edit_item","id":"'$AX'","fields":{"answer":"answered","send_to_email":"a@b.org","sent":true}}' \
  'Change the access request "SAP read access for Sara Ali": answer answered (was none); goes to a@b.org (was nobody); marked as sent (was not sent)?'
J $S --arg i $AX '.items[] | select(.id == $i) | .status == "done" and .answer == "answered" and (.locked | sort) == ["answer","draft_body","draft_subject","send_to_email","send_to_name","sent"]'
finish

begin "access change channel: bad input is refused, and these fields are refused on other kinds"
seed_edit
chc '{"op":"add_item","kind":"access_request","title":"SAP","draft_subject":"Subj","draft_body":"Body"}'
AX=$(AID "SAP")
BEFORE=$(shasum $S)
typeset -a abad
abad=(
  '{"op":"add_item","kind":"access_request","title":"x"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"s"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_body":"b"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"","draft_body":"b"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"s","draft_body":"'$(printf 'a%.0s' {1..601})'"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"'$(printf 'a%.0s' {1..121})'","draft_body":"b"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"two\nlines","draft_body":"b"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"s","draft_body":"bell\u0007"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"s","draft_body":"b","send_to_email":"not an address"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"s","draft_body":"b","send_to_email":"a@b"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"s","draft_body":"b","send_to_name":"'$(printf 'a%.0s' {1..81})'"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"s","draft_body":"b","due_date":"2026-11-12"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"s","draft_body":"b","sent_at":"2026-11-12T10:00:00+03:00"}'
  '{"op":"add_item","kind":"access_request","title":"x","draft_subject":"s","draft_body":"b","answer":"accepted"}'
  '{"op":"add_item","kind":"decision","title":"x","send_to_email":"a@b.org"}'
  '{"op":"add_item","kind":"decision","title":"x","draft_body":"b"}'
  '{"op":"edit_item","id":"'$AX'","fields":{"send_to_email":"nope"}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"send_to_email":5}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"send_to_name":"'$(printf 'a%.0s' {1..81})'"}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"draft_subject":""}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"draft_subject":"'$(printf 'a%.0s' {1..121})'"}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"draft_subject":"two\nlines"}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"draft_body":""}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"draft_body":"'$(printf 'a%.0s' {1..601})'"}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"sent":"yes"}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"answer":"maybe"}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"answer":5}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"sent_at":"2026-11-12T10:00:00+03:00"}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"sent_ref":"x"}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"answer_ref":"x"}}'
  '{"op":"edit_item","id":"'$AX'","fields":{"kind":"decision"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"kind":"access_request"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"send_to_email":"a@b.org"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"send_to_name":"Omar"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"draft_subject":"s"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"draft_body":"b"}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"sent":true}}'
  '{"op":"edit_item","id":"i_edit01","fields":{"answer":"accepted"}}'
  '{"op":"edit_item","id":"i_edit02","fields":{"sent":true,"owner":"Sara"}}'
)
typeset -i ak=0
for b in "${abad[@]}"; do
  (( ak++ ))
  chp "$b"; [[ $RC == 1 ]] || ERRS+=("preview #$ak exit $RC for: ${b[1,90]}")
  [[ -n $PRV && $PRV != *$'\n'* && ${#PRV} -le 200 ]] || ERRS+=("preview #$ak reason is not one plain line: [${PRV[1,80]}]")
  chc "$b"; [[ $CRC == 1 ]] || ERRS+=("change #$ak exit $CRC for: ${b[1,90]}")
done
eq "$(shasum $S)" "$BEFORE" "store.json after every refused change"
finish

# ---------------------------------------------------------------- Slack (contract section 20)

begin "slack apply: items kept only on a Message_ts from the search result; time from the ts; links only on slack.com hosts"
apply $FIX/slack-valid.jsonl $N1; eq $? 0 "exit code"
J $S '.status.sources.slack | .state == "ok" and .detail == null'
J $S '[.items[] | select(.source == "slack")] | length == 4'
J $S '[.items[] | .ref] | index("1794999999.999999") == null'
J $S '.items[] | select(.kind == "access_request" and .title == "Finance dashboard access for Omar Hassan") | .ref == "1794201000.123456" and .link == "https://example.slack.com/archives/C0123ABCDEF/p1794201000123456" and .send_to_email == "omar.hassan@example.com" and .send_to_name == "Omar Hassan"'
J $S '.items[] | select(.ref == "1794201000.123456" and .title == "Finance dashboard access for Omar Hassan") | .received_at == "2026-11-09T08:10:00+03:00"'
J $S '.items[] | select(.ref == "1794195000.000200") | .link == null and .received_at == "2026-11-09T06:30:00+03:00" and .needs_reply == true'
J $S '.items[] | select(.ref == "1794100000.000300") | .link == null'
J $S '.items[] | select(.title == "Audit group access for Reem") | .send_to_email == null and .source == "slack"'
J $S '.status.runs[0].dropped_unverified == 1 and .status.runs[0].items_in == 5 and .status.runs[0].items_kept == 4'
J $S '.status.sources | keys_unsorted == ["gmail","google_calendar","outlook_mail","outlook_calendar","slack"]'
finish

begin "slack apply: a run that leaves sources.slack out still applies; the source reads as an error, items still checked"
apply $FIX/slack-nosource.jsonl $N1; eq $? 0 "exit code"
J $S '.status.last_run_ok == true and .status.sources.slack.state == "error"'
J $S '[.items[] | select(.source == "slack")] | length == 4'
finish

begin "slack off: state off, nothing new from Slack, stored Slack items stay; on again goes back to unknown"
apply $FIX/slack-valid.jsonl $N1 >/dev/null
BEFORE=$(jq -c '[.items[] | select(.source == "slack")] | map(.id)' $S)
setsrc slack off $N2; eq $? 0 "set-source exit"
J $H/data/settings.json '.sources.slack == false and .sources.gmail == true'
J $S '.status.sources.slack.state == "off"'
rm -f $S
apply $FIX/slack-valid.jsonl $N2; eq $? 0 "apply exit"
J $S '.status.sources.slack.state == "off" and ([.items[] | select(.source == "slack")] | length == 0)'
J $S '.status.runs[0].note | contains("from sources turned off skipped")'
setsrc slack on $N2; eq $? 0 "set-source on exit"
J $S '.status.sources.slack.state == "unknown"'
setsrc nonsense on $N2; eq $? 1 "unknown source refused"
finish

begin "slack not connected: no Slack in the init event gives not_connected"
apply $FIX/store-valid.jsonl $N1; eq $? 0 "exit code"
J $S '.status.sources.slack | .state == "not_connected" and .detail == "Slack is not connected in Claude"'
finish

begin "link hosts: slack.com and *.slack.com over https only (cleanLink)"
cat > $H/link.js <<'JS'
ObjC.import('Foundation');
var t = $.NSString.stringWithContentsOfFileEncodingError($.NSProcessInfo.processInfo.environment.objectForKey("COMMON_JS").js, $.NSUTF8StringEncoding, null).js;
var C = (0, eval)(t + '\n;C');
var urls = ['https://example.slack.com/archives/C1/p1', 'https://slack.com/x', 'https://a.b.slack.com/x', 'http://example.slack.com/x',
  'https://slack.com.evil.example.net/x', 'https://evilslack.com/x', 'https://example.slack.com@evil.net/x', 'https://slack.com:8443/x', 'https://x.slack.com.evil.net/x'];
var raw = urls.join(' ');
var index = { connectors: { slack: { okCalls: 1, okByTool: {}, set: new Set(urls), raw: [raw], rawNorm: [raw] } } };
urls.map(function (u) { return C.cleanLink(index, 'slack', u) === u ? 1 : 0; }).join('');
JS
OUTX=$(COMMON_JS=$ROOT/app/lib/common.js osascript -l JavaScript $H/link.js 2>&1)
eq "$OUTX" "111000000" "cleanLink results"
finish


begin "slack: results that could hold direct messages are never evidence (no channel_types, or im in it)"
for variant in none im; do
  if [[ $variant == none ]]; then
    sed 's/"channel_types":"public_channel,private_channel,mpim",//' $FIX/slack-valid.jsonl > $H/slack-dm.jsonl
  else
    sed 's/"channel_types":"public_channel,private_channel,mpim"/"channel_types":"public_channel,im"/' $FIX/slack-valid.jsonl > $H/slack-dm.jsonl
  fi
  cmp -s $FIX/slack-valid.jsonl $H/slack-dm.jsonl && ERRS+=("test setup: fixture not changed ($variant)")
  rm -f $S
  apply $H/slack-dm.jsonl $N1; eq $? 0 "exit code ($variant)"
  J $S '[.items[] | select(.source == "slack")] | length == 0'
  J $S '.status.runs[0].note | contains("Slack result(s) ignored: they could include direct messages.")'
done
finish

begin "slack: which calls count (slackCallAllowed)"
cat > $H/slackcall.js <<'JS'
ObjC.import('Foundation');
var t = $.NSString.stringWithContentsOfFileEncodingError($.NSProcessInfo.processInfo.environment.objectForKey("COMMON_JS").js, $.NSUTF8StringEncoding, null).js;
var C = (0, eval)(t + '\n;C');
var P = 'mcp__claude_ai_Slack__';
[
  [P + 'slack_search_public_and_private', { channel_types: 'public_channel,private_channel,mpim' }],
  [P + 'slack_search_public_and_private', { channel_types: 'public_channel' }],
  [P + 'slack_search_public_and_private', {}],
  [P + 'slack_search_public_and_private', { channel_types: 'public_channel,private_channel,mpim,im' }],
  [P + 'slack_search_public_and_private', { channel_types: '' }],
  [P + 'slack_search_public', {}],
  [P + 'slack_read_thread', { channel_id: 'C0123ABCDEF', message_ts: '1.2' }],
  [P + 'slack_read_thread', { channel_id: 'G0123ABCDEF', message_ts: '1.2' }],
  [P + 'slack_read_thread', { channel_id: 'D0123ABCDEF', message_ts: '1.2' }],
  [P + 'slack_read_thread', {}],
  [P + 'slack_read_user_profile', { user_id: 'U1' }],
  [P + 'slack_read_channel', { channel_id: 'C1' }],
  [P + 'slack_send_message', {}]
].map(function (c) { return C.slackCallAllowed(c[0], c[1]) ? 1 : 0; }).join('');
JS
OUTX=$(COMMON_JS=$ROOT/app/lib/common.js osascript -l JavaScript $H/slackcall.js 2>&1)
eq "$OUTX" "1100011100100" "slackCallAllowed results"
finish


begin "tools.json keeps a connector's tools when a run starts before the connectors have loaded"
mkdir -p $H/data
cat > $H/wt.js <<'JS'
ObjC.import('Foundation');
var env = $.NSProcessInfo.processInfo.environment;
var t = $.NSString.stringWithContentsOfFileEncodingError(env.objectForKey("COMMON_JS").js, $.NSUTF8StringEncoding, null).js;
var C = (0, eval)(t + '\n;C');
var H = env.objectForKey("WT_HOME").js;
var G = 'mcp__claude_ai_Gmail__search_threads', S1 = 'mcp__claude_ai_Slack__slack_search_public', S2 = 'mcp__claude_ai_Slack__slack_read_thread';
function names() { return C.readJSON(C.paths(H).tools).tools.slice().sort().join(','); }
var out = [];
// 1. all loaded
C.writeTools(H, { tools: ['ToolSearch', G, S1, S2], mcp_servers: [{ name: 'claude.ai Gmail', status: 'connected' }, { name: 'claude.ai Slack', status: 'connected' }] }, 'n1');
out.push(names());
// 2. Slack still pending, Gmail loaded: Slack names kept
C.writeTools(H, { tools: ['ToolSearch', G], mcp_servers: [{ name: 'claude.ai Gmail', status: 'connected' }, { name: 'claude.ai Slack', status: 'pending' }] }, 'n2');
out.push(names());
// 3. no claude.ai connector listed at all (only a plugin server): everything kept
C.writeTools(H, { tools: ['ToolSearch'], mcp_servers: [{ name: 'plugin:data:hex', status: 'needs-auth' }] }, 'n3');
out.push(names());
// 4. Slack signed out: its names are forgotten, Gmail stays fresh
C.writeTools(H, { tools: ['ToolSearch', G], mcp_servers: [{ name: 'claude.ai Gmail', status: 'connected' }, { name: 'claude.ai Slack', status: 'needs-auth' }] }, 'n4');
out.push(names());
// 5. Slack gone from the list while Gmail is listed: forgotten
C.writeTools(H, { tools: ['ToolSearch', G, S1], mcp_servers: [{ name: 'claude.ai Gmail', status: 'connected' }, { name: 'claude.ai Slack', status: 'connected' }] }, 'n5');
C.writeTools(H, { tools: ['ToolSearch', G], mcp_servers: [{ name: 'claude.ai Gmail', status: 'connected' }] }, 'n6');
out.push(names());
// 6. a fresh list replaces the old one (a tool that disappeared is dropped)
C.writeTools(H, { tools: ['ToolSearch', G, S2], mcp_servers: [{ name: 'claude.ai Gmail', status: 'connected' }, { name: 'claude.ai Slack', status: 'connected' }] }, 'n7');
out.push(names());
out.join('\n');
JS
OUTX=$(COMMON_JS=$ROOT/app/lib/common.js WT_HOME=$H osascript -l JavaScript $H/wt.js 2>&1)
G=mcp__claude_ai_Gmail__search_threads; S1=mcp__claude_ai_Slack__slack_search_public; S2=mcp__claude_ai_Slack__slack_read_thread
eq "$OUTX" "ToolSearch,$G,$S2,$S1
ToolSearch,$G,$S2,$S1
ToolSearch,$G,$S2,$S1
ToolSearch,$G
ToolSearch,$G
ToolSearch,$G,$S2" "tools kept or forgotten"
finish


print
print "test-store: $PASS passed, $FAIL failed"
(( FAIL == 0 ))
