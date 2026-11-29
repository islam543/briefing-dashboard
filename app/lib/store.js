// store.js: check a run log against its own evidence, merge it into the store, write store.json and data.js.
// Usage (docs/contract.md sections 5 to 8 and 13):
//   osascript -l JavaScript store.js apply  HOME LOG NOW [timeout]
//       exit 0 valid run, 2 invalid run (status updated, data kept), 1 internal error (old files untouched)
//   osascript -l JavaScript store.js status HOME NOW KIND CODE [DETAIL]
//       KIND failed|skipped; CODE claude_missing|signed_out|usage_high|timeout|invalid_run. Data kept.
//   osascript -l JavaScript store.js set-source HOME SOURCE on|off NOW
//       turns one source on or off (section 15): writes data/settings.json and the source's status.
//       exit 0 done, 1 bad input or internal error
//   osascript -l JavaScript store.js change-preview HOME FILE NOW
//   osascript -l JavaScript store.js change HOME FILE NOW
//       FILE holds the percent-encoded JSON of one page edit (section 16). change-preview prints a one-line
//       summary (exit 0) or the reason it is refused (exit 1); change applies it under the store lock.
//       After a saved draft_request, change also prints "draft:<item id>" so the helper starts bin/draft-reply.sh.
//   osascript -l JavaScript store.js apply-draft HOME ITEM_ID LOG NOW [timeout]
//       checks the log of a reply-draft run (section 28) and saves the draft ("ready", source "asked") or marks
//       it "failed". exit 0 saved, 2 not usable (the item says so), 3 nothing to do (item gone, not drafting), 1 error
//   osascript -l JavaScript store.js recover-drafts HOME NOW
//       a draft that has been "drafting" for 10 minutes becomes "failed" (apply, status and change do this too)
// All logic uses NOW, never the system clock (the store lock's staleness check is the only exception).
// Model output is untrusted: only JSON.parse, never eval, and every ref and link must appear in this
// run's successful connector tool results (or, for outlook_mail refs, in this run's Outlook reader
// file, work/outlook.json; the reader's checked message or inbox link is set here).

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
  if (t.isNil()) throw new Error('common.js not found next to ' + file);
  return (0, eval)(t.js + '\n;C');
})();

var DAY = 86400000;
var SOURCES = ['gmail', 'google_calendar', 'outlook_mail', 'outlook_calendar', 'slack'];
var CALENDAR_SOURCES = ['google_calendar', 'outlook_calendar'];
var ITEM_SOURCES = ['gmail', 'outlook_mail', 'teams', 'slack'];
var REF_SOURCES = ['gmail', 'outlook_mail', 'google_calendar', 'outlook_calendar', 'teams', 'slack'];
var KINDS = ['deadline', 'decision', 'action_item', 'important_email', 'access_request'];
var EDIT_KINDS = ['deadline', 'decision', 'action_item', 'important_email']; // an item's type can't become or leave access_request
var ANSWERS = ['accepted', 'declined', 'answered'];
var EMAIL_RE = /^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/;
var ACCESS_KEYS = ['send_to_name', 'send_to_email', 'draft_subject', 'draft_body', 'sent_at', 'sent_ref',
  'answer', 'answer_at', 'answer_ref'];
// Page edits lock these groups under one name (section 19).
var ACCESS_LOCK = { sent_at: 'sent', sent_ref: 'sent', answer: 'answer', answer_at: 'answer', answer_ref: 'answer' };
// Reply drafts (section 28). Mail and Slack items only; access requests keep their own draft fields.
var REPLY_SOURCES = ['gmail', 'outlook_mail', 'teams', 'slack'];
var REPLY_MAX = 1500;          // characters of a draft body and of an excerpt
var ANSWER_MAX = 300;
var INSTRUCTION_MAX = 300;
var MAX_QUESTIONS = 6;
var DRAFT_KEY = /^[a-z0-9_]{1,40}$/;
var DRAFT_STUCK_MS = 10 * 60000;
var DRAFT_TIMEOUT = 'The draft took too long. Try again.';
var DRAFT_FAILED = "The draft didn't finish. Try again.";
var DRAFT_EMPTY = "Claude didn't write any text. Try again.";
var LEVELS = ['high', 'medium', 'low'];
var STATUSES = ['open', 'done', 'cancelled'];
var RESPONSES = ['accepted', 'declined', 'tentative', 'needs_action', 'organizer'];
var LABEL = { gmail: 'Gmail', google_calendar: 'Google Calendar', microsoft_365: 'Microsoft 365', slack: 'Slack' };
var TOP_KEYS = ['sources', 'meetings', 'meeting_outcomes', 'items', 'findings', 'processed'];
var ITEM_CAP = 300;
var OFF_DETAIL = 'Turned off on the page';
var ON_DETAIL = 'Turned on. The next update reads it.';
// A work Microsoft 365 account can't connect until an IT admin approves Claude once for the company.
var M365_HINT = {
  not_connected: '. With a work account, your IT admin needs to approve Claude for Microsoft 365 once ' +
    'before you can connect. To hide this, switch Outlook off.',
  error: '. Your company may be blocking Claude. Ask your IT admin, or switch Outlook off.'
};

// common.js only knows the four T1 source states and turns any other into "unknown".
// Keep "off" (section 15) whenever this script loads or saves the store.
(function () {
  var shape = C.shapeStore;
  C.shapeStore = function (s) {
    var out = shape(s);
    var src = isObj(s) && isObj(s.status) && isObj(s.status.sources) ? s.status.sources : {};
    SOURCES.forEach(function (k) {
      if (isObj(src[k]) && src[k].state === 'off') out.status.sources[k].state = 'off';
    });
    return out;
  };
})();

function usage() {
  C.stderr('usage: store.js apply HOME LOG NOW [timeout]\n' +
           '       store.js status HOME NOW failed|skipped CODE [DETAIL]\n' +
           '       store.js set-source HOME SOURCE on|off NOW\n' +
           '       store.js change-preview|change HOME FILE NOW\n' +
           '       store.js apply-draft HOME ITEM_ID LOG NOW [timeout]\n' +
           '       store.js recover-drafts HOME NOW\n');
  return 1;
}

function run(argv) {
  var code;
  try {
    code = main(argv || []);
  } catch (e) {
    C.stderr('store.js: internal error: ' + (e && e.message ? e.message : String(e)) +
             (e && e.line ? ' (line ' + e.line + ')' : '') + '\n');
    code = 1;
  }
  C.exit(code);
}

function main(argv) {
  var cmd = argv[0];
  if (cmd === 'apply') return cmdApply(argv.slice(1));
  if (cmd === 'status') return cmdStatus(argv.slice(1));
  if (cmd === 'set-source') return cmdSetSource(argv.slice(1));
  if (cmd === 'change-preview') return cmdChange(argv.slice(1), false);
  if (cmd === 'change') return cmdChange(argv.slice(1), true);
  if (cmd === 'apply-draft') return cmdApplyDraft(argv.slice(1));
  if (cmd === 'recover-drafts') return cmdRecoverDrafts(argv.slice(1));
  return usage();
}

// ---------- source switches (section 15) ----------

function settingsPath(H) { return C.paths(H).data + '/settings.json'; }

// {gmail: true, ...}: a missing file, key or non-false value means on.
function readSwitches(H) {
  var o = C.readJSON(settingsPath(H));
  var src = isObj(o) && isObj(o.sources) ? o.sources : {};
  var on = {};
  SOURCES.forEach(function (k) { on[k] = src[k] !== false; });
  return on;
}

// teams has no switch of its own: it is off only when both Outlook sources are off.
function isOff(on, source) {
  if (source === 'teams') return !on.outlook_mail && !on.outlook_calendar;
  return on[source] === false;
}

// Make the stored states agree with the switches: off sources show "off"; a source left "off"
// in the store but switched on goes back to "unknown" until the next update reads it.
function syncSwitches(sources, on, now) {
  SOURCES.forEach(function (k) {
    var cur = isObj(sources[k]) ? sources[k] : null;
    if (!on[k]) {
      if (!cur || cur.state !== 'off') sources[k] = { state: 'off', detail: OFF_DETAIL, checked_at: now };
    } else if (cur && cur.state === 'off') {
      sources[k] = { state: 'unknown', detail: ON_DETAIL, checked_at: now };
    }
  });
}

function cmdSetSource(args) {
  var home = args[0], source = args[1], value = args[2], now = args[3];
  if (args.length !== 4) return usage();
  if (SOURCES.indexOf(source) < 0) { C.stderr('store.js: SOURCE must be one of ' + SOURCES.join(', ') + '\n'); return 1; }
  if (value !== 'on' && value !== 'off') { C.stderr('store.js: the switch must be on or off\n'); return 1; }
  if (!C.parseISO(now)) { C.stderr('store.js: NOW is not an ISO date-time: ' + now + '\n'); return 1; }
  var H = C.home(home);

  return C.withStoreLock(H, function () {
    var path = settingsPath(H);
    var before = C.readText(path);
    var file = C.readJSON(path);
    var settings = isObj(file) ? file : {};
    var on = readSwitches(H);
    on[source] = value === 'on';
    settings.sources = {};
    SOURCES.forEach(function (k) { settings.sources[k] = on[k]; });
    C.writeJSONAtomic(path, settings);

    try {
      var store = C.loadStore(H, C.parseISO(now));
      store.status.sources[source] = value === 'on'
        ? { state: 'unknown', detail: ON_DETAIL, checked_at: now }
        : { state: 'off', detail: OFF_DETAIL, checked_at: now };
      C.saveStore(H, store, now);
    } catch (e) {
      // The helper then says it couldn't change the source, so the switch must not change either.
      bestEffort(function () { if (before === null) C.remove(path); else C.writeTextAtomic(path, before); });
      throw e;
    }
    return 0;
  });
}

// ---------- small validators ----------

function isObj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
function arr(v) { return Array.isArray(v) ? v : []; }
function str(v, max) {
  if (typeof v !== 'string') return null;
  var s = v.trim();
  if (!s) return null;
  return max && s.length > max ? Array.from(s).slice(0, max).join('') : s;
}
function oneOf(v, list, dflt) { return list.indexOf(v) >= 0 ? v : dflt; }
function dateOnly(v) {
  if (typeof v !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return null;
  return C.parseISO(v) ? v : null;
}
function timeOnly(v) {
  if (typeof v !== 'string') return null;
  var m = /^(\d{2}):(\d{2})$/.exec(v);
  return m && +m[1] < 24 && +m[2] < 60 ? v : null;
}
function isoOrNull(v) { return typeof v === 'string' && C.parseISO(v) ? v.trim() : null; }
function intOrNull(v) { return typeof v === 'number' && isFinite(v) ? Math.round(v) : null; }
function numOrNull(v) { return typeof v === 'number' && isFinite(v) ? v : null; }

function timeOf(iso) { var d = C.parseISO(iso); return d ? d.getTime() : null; }

// Whole days from date-only `due` (YYYY-MM-DD) to the date part of NOW.
function daysPastDue(due, nowIso) {
  var a = /^(\d{4})-(\d{2})-(\d{2})/.exec(due), b = /^(\d{4})-(\d{2})-(\d{2})/.exec(nowIso);
  if (!a || !b) return null;
  return Math.round((Date.UTC(+b[1], +b[2] - 1, +b[3]) - Date.UTC(+a[1], +a[2] - 1, +a[3])) / DAY);
}

function hhmm(d) {
  var h = d.getHours(), m = d.getMinutes();
  return (h < 10 ? '0' : '') + h + ':' + (m < 10 ? '0' : '') + m;
}

function context(H, now, nowD) {
  var cfg = C.loadConfig(H);
  var hours = C.loadPrefs(H, cfg).prefs.refresh_hours;   // his page settings over config (section 17)
  var stale = parseFloat(cfg.STALE_AFTER_HOURS);
  return {
    now: now,
    nowD: nowD,
    hours: hours,
    schedule: { hours: hours, stale_after_hours: isFinite(stale) && stale > 0 ? stale : 3 },
    nextTime: hhmm(C.nextScheduledHour(hours, nowD))
  };
}

function runRecord(at, kind, ok, extra) {
  var r = { at: at, kind: kind, ok: ok, secs: null, model: null, turns: null, tool_calls: null,
            threads_seen: null, threads_read: null, items_in: null, items_kept: null,
            dropped_unverified: null, out_tokens: null, note: null };
  Object.keys(extra || {}).forEach(function (k) { if (k in r) r[k] = extra[k]; });
  return r;
}

function pushRun(store, rec) {
  store.status.runs = [rec].concat(arr(store.status.runs)).slice(0, 30);
}

// ---------- health warnings for the page (section 18) ----------

// refresh.sh passes `claude --version` in BRIEFING_CLAUDE_VERSION. A change is remembered with
// the old version so the page can say so for 3 days, and blame the update if runs start failing.
function noteClaudeVersion(st, now) {
  var v = C.env('BRIEFING_CLAUDE_VERSION');
  if (typeof v !== 'string' || !/^\d+\.\d+\.\d+[0-9A-Za-z.+-]{0,30}$/.test(v)) return;
  var cur = isObj(st.claude) ? st.claude : {};
  if (typeof cur.version === 'string' && cur.version && cur.version !== v) {
    st.claude = { version: v, previous: cur.version, changed_at: now };
  } else {
    st.claude = { version: v, previous: cur.previous || null, changed_at: cur.changed_at || null };
  }
}

function recentClaudeUpdate(st, nowD) {
  var c = isObj(st.claude) ? st.claude : null;
  if (!c || !c.previous || !c.changed_at) return null;
  var t = timeOf(c.changed_at);
  return t !== null && nowD.getTime() - t <= 3 * DAY ? c : null;
}

// `extra`: warnings found by this run. Returns the list the page shows (most serious first).
function healthList(st, nowD, extra) {
  var out = arr(extra).slice();
  var up = recentClaudeUpdate(st, nowD);
  if (up) {
    var when = dmy(String(up.changed_at).slice(0, 10), false);
    out.push(st.last_run_ok === false
      ? { code: 'claude_updated', level: 'warning', at: up.changed_at,
          text: 'Claude Code updated from ' + up.previous + ' to ' + up.version + ' on ' + when +
            ', and the last update failed. If it keeps failing, tell Islam.' }
      : { code: 'claude_updated', level: 'info', at: up.changed_at,
          text: 'Claude Code updated from ' + up.previous + ' to ' + up.version + ' on ' + when +
            '. Updates since then worked.' });
  }
  return out;
}

function formatWarning(bad, st, ctx) {
  if (!/^(No structured output|Structured output)/.test(bad)) return null;
  var up = recentClaudeUpdate(st, ctx.nowD);
  return { code: 'format', level: 'error', at: ctx.now,
    text: "Claude's answer was not in the expected format (" + bad + '), so this update was not used.' +
      (up ? ' This started after Claude Code updated to ' + up.version + '.' : '') +
      ' Tell Islam if it happens again.' };
}

// ---------- status command ----------

function cmdStatus(args) {
  var home = args[0], now = args[1], kind = args[2], code = args[3], detail = args[4];
  if (!now || !kind || !code) return usage();
  if (kind !== 'failed' && kind !== 'skipped') { C.stderr('store.js: KIND must be failed or skipped\n'); return 1; }
  if (code === 'success' || C.MESSAGE_CODES.indexOf(code) < 0) { C.stderr('store.js: unknown CODE ' + code + '\n'); return 1; }
  var nowD = C.parseISO(now);
  if (!nowD) { C.stderr('store.js: NOW is not an ISO date-time: ' + now + '\n'); return 1; }
  var H = C.home(home);
  var ctx = context(H, now, nowD);

  return C.withStoreLock(H, function () {
    var store = C.loadStore(H, nowD);
    var vars = { time: ctx.nextTime };
    var msg;
    if (code === 'usage_high') {
      var pct = percent(detail);
      if (pct === null && store.status.usage && typeof store.status.usage.five_hour === 'number') {
        pct = Math.round(store.status.usage.five_hour * 100);
      }
      if (pct === null) {
        msg = { message: 'Skipped an update to save your Claude allowance. Next try at ' + ctx.nextTime + '.', level: 'info' };
      } else {
        vars.pct = pct;
      }
    }
    msg = msg || C.messageFor(code, vars);
    var st = store.status;
    st.last_run_at = now;
    st.last_run_kind = kind;
    st.last_run_ok = kind === 'failed' ? false : null;
    st.message = msg.message;
    st.message_level = msg.level;
    st.schedule = ctx.schedule;
    noteClaudeVersion(st, now);
    st.health = healthList(st, nowD, []);
    syncSwitches(st.sources, readSwitches(H), now);
    var note = code + (detail ? ': ' + String(detail).slice(0, 200) : '');
    pushRun(store, runRecord(now, kind, st.last_run_ok, { note: note }));
    var stuck = recoverDrafts(store, nowD);
    C.saveStore(H, store, now);
    forgetRequests(H, stuck);
    return 0;
  });
}

// "85", "85%", "85.4" or a share like "0.85" to a whole percentage.
function percent(v) {
  if (v === undefined || v === null) return null;
  var s = String(v).trim().replace(/%$/, '');
  if (!/^\d+(\.\d+)?$/.test(s)) return null;
  var n = parseFloat(s);
  if (n <= 1 && s.indexOf('.') >= 0) n = n * 100;
  return Math.round(n);
}

// ---------- apply command ----------

function cmdApply(args) {
  var home = args[0], log = args[1], now = args[2], extra = args[3];
  if (!log || !now) return usage();
  var nowD = C.parseISO(now);
  if (!nowD) { C.stderr('store.js: NOW is not an ISO date-time: ' + now + '\n'); return 1; }
  var H = C.home(home);
  var P = C.paths(H);
  var ctx = context(H, now, nowD);
  ctx.timeout = extra === 'timeout';
  var parsed = C.parseRunLog(log);

  return C.withStoreLock(H, function () {
    ctx.on = readSwitches(H);
    // The Outlook reader's file of this run (sections 22 and 25): null when the reader did not run.
    ctx.reader = C.readOutlook(H, now);
    var store = C.loadStore(H, nowD);
    var out = applyRun(store, parsed, ctx);
    var stuck = recoverDrafts(store, nowD);
    if (ctx.reader && ctx.reader.body_reason === 'unread_changed') {
      // Stop future full reads as soon as the browser reports a change, even if analysis failed.
      writeSettings(H, function (s) {
        if (isObj(s.prefs) && s.prefs.outlook_web_full === true) s.prefs.outlook_web_full = false;
      });
      if (!isOff(ctx.on, 'outlook_mail')) {
        store.status.sources.outlook_mail = readerSource(ctx.reader, null, now);
      }
    }
    C.saveStore(H, store, now);
    forgetRequests(H, stuck);
    // Side files help the next run; a failure here must not undo the saved store.
    if (parsed.init) bestEffort(function () { C.writeTools(H, parsed.init, now); });
    if (out.usageFile) bestEffort(function () { C.writeJSONAtomic(P.usage, out.usageFile); });
    // Only an applied run moves the seen list on, so a failed run offers the same rows again.
    if (out.valid && ctx.reader && ctx.reader.state === 'ok' && ctx.reader.body_reason !== 'unread_changed' &&
        !isOff(ctx.on, 'outlook_mail')) {
      bestEffort(function () { C.writeJSONAtomic(P.outlookSeen, C.outlookSeenNext(ctx.reader, C.readOutlookSeen(H))); });
    }
    return out.valid ? 0 : 2;
  });
}

function bestEffort(fn) {
  try { fn(); } catch (e) { C.stderr('store.js: warning: ' + (e && e.message ? e.message : e) + '\n'); }
}

function validity(parsed) {
  if (parsed.missing) return 'The run log is missing';
  var r = parsed.result;
  if (!r) return 'No result event: the run did not finish';
  if (r.is_error !== false) return 'The run ended with an error (' + (str(r.subtype, 60) || 'unknown') + ')';
  var so = r.structured_output;
  if (!isObj(so)) return 'No structured output';
  for (var i = 0; i < TOP_KEYS.length; i++) {
    if (!(TOP_KEYS[i] in so)) return 'Structured output has no ' + TOP_KEYS[i];
  }
  if (!isObj(so.sources) || !isObj(so.processed) || !Array.isArray(so.meetings) ||
      !Array.isArray(so.meeting_outcomes) || !Array.isArray(so.items) || !Array.isArray(so.findings)) {
    return 'Structured output has the wrong shape';
  }
  return null;
}

function usageFrom(rl, now) {
  var w = isObj(rl) && isObj(rl.unifiedWindows) ? rl.unifiedWindows : null;
  if (!w) return null;
  var fh = isObj(w.five_hour) ? w.five_hour : {}, sd = isObj(w.seven_day) ? w.seven_day : {};
  var u = { five_hour: numOrNull(fh.utilization), seven_day: numOrNull(sd.utilization) };
  if (u.five_hour === null && u.seven_day === null) return null;
  return {
    status: { five_hour: u.five_hour, seven_day: u.seven_day, five_hour_resets_at: resetIso(fh.resetsAt) },
    file: { five_hour: u.five_hour, seven_day: u.seven_day, five_hour_resets_at: resetIso(fh.resetsAt),
            seven_day_resets_at: resetIso(sd.resetsAt), checked_at: now }
  };
}

function resetIso(v) {
  if (typeof v === 'number' && isFinite(v) && v > 0) return C.isoLocal(new Date(v > 1e12 ? v : v * 1000));
  if (typeof v === 'string' && C.parseISO(v)) return C.isoLocal(C.parseISO(v));
  return null;
}

function modelOf(parsed) {
  if (parsed.init && typeof parsed.init.model === 'string') return parsed.init.model;
  var mu = parsed.result && isObj(parsed.result.modelUsage) ? Object.keys(parsed.result.modelUsage) : [];
  return mu.length ? mu[0] : null;
}

function baseRun(parsed, ctx) {
  var r = parsed.result || {};
  return {
    secs: typeof r.duration_ms === 'number' ? Math.round(r.duration_ms / 1000) : null,
    model: modelOf(parsed),
    turns: intOrNull(r.num_turns),
    tool_calls: parsed.toolUses.length,
    out_tokens: isObj(r.usage) ? intOrNull(r.usage.output_tokens) : null
  };
}

function applyRun(store, parsed, ctx) {
  var st = store.status;
  var u = usageFrom(parsed.rateLimit, ctx.now);
  st.last_run_at = ctx.now;
  st.last_run_kind = 'refresh';
  st.schedule = ctx.schedule;
  if (u) st.usage = u.status;
  noteClaudeVersion(st, ctx.now);
  var out = { valid: false, usageFile: u ? u.file : null };

  var bad = validity(parsed);
  if (bad) {
    st.last_run_ok = false;
    st.health = healthList(st, ctx.nowD, ctx.timeout ? [] : [formatWarning(bad, st, ctx)].filter(Boolean));
    var msg = C.messageFor(ctx.timeout ? 'timeout' : 'invalid_run', { time: ctx.nextTime });
    st.message = msg.message;
    st.message_level = msg.level;
    syncSwitches(st.sources, ctx.on, ctx.now);
    var info = baseRun(parsed, ctx);
    info.note = (ctx.timeout ? 'Stopped by the watchdog. ' : '') + bad;
    pushRun(store, runRecord(ctx.now, 'refresh', false, info));
    return out;
  }

  out.valid = true;
  var so = parsed.result.structured_output;
  var index = C.evidenceIndex(parsed);
  index.reader = isOff(ctx.on, 'outlook_mail') ? null : readerEvidence(ctx.reader);
  var counts = { meetings: 0, outcomes: 0, findings: 0, malformed: 0, switchedOff: 0, excerpts: 0 };
  // Text the Outlook reader file holds (section 28): an excerpt of an outlook_mail item may come from it.
  index.readerText = isOff(ctx.on, 'outlook_mail') ? [] : readerTexts(ctx.reader);
  var oldMeetings = arr(store.meetings);
  var oldItems = arr(store.items).map(function (it) { return { source: it.source, ref: it.ref, link: it.link }; });

  var sources = finalSources(parsed, index, so, ctx.now);
  if (ctx.reader) sources.outlook_mail = readerSource(ctx.reader, sources.outlook_mail, ctx.now);
  syncSwitches(sources, ctx.on, ctx.now);
  // Nothing new from a source he turned off, even if this run read it before the switch.
  var runMeetings = checkMeetings(so.meetings, index, counts).filter(function (m) {
    if (!isOff(ctx.on, m.source)) return true;
    counts.switchedOff++;
    return false;
  });
  store.meetings = mergeMeetings(oldMeetings, runMeetings, sources, ctx);
  var itemStats = mergeItems(store, so.items, index, ctx, counts);
  mergeOutcomes(store, so.meeting_outcomes, index, runMeetings, oldMeetings, ctx, counts);
  mergeFindings(store, so.findings, index, oldItems, oldMeetings, ctx, counts);
  pruneEdits(store, ctx);

  st.sources = sources;
  st.last_run_ok = true;
  st.last_success_at = ctx.now;
  st.message = null;
  st.message_level = null;

  var info = baseRun(parsed, ctx);
  var p = so.processed;
  info.threads_seen = intOrNull(p.threads_seen);
  info.threads_read = intOrNull(p.threads_read);
  info.items_in = so.items.length;
  info.items_kept = itemStats.kept;
  info.dropped_unverified = itemStats.dropped;
  var notes = [];
  var modelNote = str(p.note, 300);
  if (modelNote) notes.push(modelNote);
  var drops = [];
  if (counts.meetings) drops.push(counts.meetings + ' meeting' + (counts.meetings > 1 ? 's' : ''));
  if (counts.outcomes) drops.push(counts.outcomes + ' outcome' + (counts.outcomes > 1 ? 's' : ''));
  if (counts.findings) drops.push(counts.findings + ' finding' + (counts.findings > 1 ? 's' : ''));
  if (counts.excerpts) drops.push(counts.excerpts + ' excerpt' + (counts.excerpts > 1 ? 's' : ''));
  if (drops.length) notes.push('Not found in tool results, dropped: ' + drops.join(', ') + '.');
  var slackSkipped = index.connectors.slack ? (index.connectors.slack.skipped || 0) : 0;
  if (slackSkipped) notes.push(slackSkipped + ' Slack result(s) ignored: they could include direct messages.');
  if (counts.malformed) notes.push(counts.malformed + ' malformed record(s) skipped.');
  st.health = healthList(st, ctx.nowD, counts.malformed ? [{ code: 'malformed', level: 'warning', at: ctx.now,
    text: counts.malformed + (counts.malformed > 1 ? ' records' : ' record') + " in Claude's last answer had an unexpected format and " +
      (counts.malformed > 1 ? 'were' : 'was') + ' skipped. If this keeps happening, tell Islam.' }] : []);
  if (counts.switchedOff) notes.push(counts.switchedOff + ' record(s) from sources turned off skipped.');
  info.note = notes.length ? notes.join(' ') : null;
  pushRun(store, runRecord(ctx.now, 'refresh', true, info));
  return out;
}

// ---------- sources (section 5) ----------

function readInRun(index, connector, source) {
  var c = index.connectors[connector];
  if (!c || c.okCalls === 0) return false;
  if (connector !== 'microsoft_365') return true;
  var prefix = C.CONNECTOR_PREFIX.microsoft_365, mail = 0, cal = 0;
  Object.keys(c.okByTool).forEach(function (name) {
    var short = name.slice(prefix.length);
    if (/mail|message|email|inbox/i.test(short)) mail += c.okByTool[name];
    if (/calendar|event|meeting/i.test(short)) cal += c.okByTool[name];
  });
  if (mail === 0 && cal === 0) return true; // some call worked but matched neither group: use the model's state
  return source === 'outlook_mail' ? mail > 0 : cal > 0;
}

function finalSources(parsed, index, so, now) {
  var out = {};
  SOURCES.forEach(function (s) {
    var conn = C.connectorOfSource(s);
    var status = parsed.init ? C.serverStatus(parsed.init, conn)
      : (index.connectors[conn].okCalls > 0 ? 'connected' : 'absent');
    var state, detail = null;
    if (status === 'absent' || status === 'needs-auth') {
      state = 'not_connected';
      detail = LABEL[conn] + ' is not connected in Claude' + (conn === 'microsoft_365' ? M365_HINT.not_connected : '');
    } else if (status === 'failed') {
      state = 'error';
      detail = 'Connection failed' + (conn === 'microsoft_365' ? M365_HINT.error : '');
    } else if (!readInRun(index, conn, s)) {
      state = 'error';
      detail = 'Not read in this run';
    } else {
      var m = isObj(so.sources[s]) ? so.sources[s] : {};
      if (m.state === 'ok') {
        state = 'ok';
      } else {
        state = 'error';
        detail = str(m.detail, 200) || (m.state === 'not_available' ? 'Reported as not available in this run' : 'Reported an error in this run');
      }
    }
    out[s] = { state: state, detail: detail, checked_at: now };
  });
  return out;
}

// ---------- Outlook readers (sections 22 and 25) ----------

var READER_OPEN_TAB = 'Open Outlook in Safari or Chrome and leave the tab open.';
var READER_STATE = {
  browser_closed: ['not_connected', READER_OPEN_TAB],
  no_tab: ['not_connected', READER_OPEN_TAB],
  signed_out: ['not_connected', 'Sign in to Outlook in your browser.'],
  js_off: ['error', 'Outlook can\'t be read until "Allow JavaScript from Apple Events" is on. See the Start here page.'],
  not_inbox: ['error', 'Open your Outlook inbox in the browser tab.'],
  layout_changed: ['error', "Outlook's page changed. Tell Islam."],
  // Section 26: the Outlook tab is not shown and the reader could not (or must not) show it.
  tab_hidden: ['error', "Outlook is behind another tab or its window is minimised, so new mail can't be seen. Keep Outlook in its own browser window."],
  // Section 25: Outlook runs but gives no inbox to scripts (New Outlook), and no browser tab is open.
  app_scripting_off: ['error', "Outlook's app can't be read on this Mac. Keep Outlook open in Chrome or Safari instead."],
  error: ['error', 'Outlook could not be read in the last update.']
};

var OUTLOOK_BODY_DETAIL = {
  browser_in_use: 'Full messages are read when Chrome is in the background.',
  compose: 'Full messages will be read after you close the draft in Outlook Web.',
  pane_unavailable: 'Some message bodies could not be opened in Outlook Web. Check that the reading pane is on.',
  unread_changed: 'Full-message reading was turned off after a read-status change. Check Outlook’s Mark as read setting before turning it back on.',
  limit: 'The update reached its reading limit. More Outlook messages may need review.',
  inbox_view: 'Leave the Outlook inbox open in an unminimized Chrome window with the reading pane on.',
  chrome_needed: 'Open Outlook in Chrome to read full messages.'
};

// Use the verified browser message URL when available. A preview links to the inbox.
// App items have no web address. Values from the message text are never link evidence.
function readerEvidence(reader) {
  if (!reader || reader.state !== 'ok') return null;
  var links = Object.create(null);
  var inbox = reader.route === 'app' ? null : C.outlookLink(reader.host);
  reader.mails.forEach(function (m) { links[m.ref] = inbox; });
  arr(reader.messages).forEach(function (m) { links[m.ref] = m.link || inbox; });
  return links;
}

// 'tool' when a connector result of this run has the ref, 'reader' when this run's Outlook reader file has it
// (outlook_mail only), else null.
function evidenceOf(index, source, ref) {
  if (C.isEvidenced(index, C.connectorOfSource(source), ref)) return 'tool';
  if (source === 'outlook_mail' && index.reader && Object.prototype.hasOwnProperty.call(index.reader, ref)) return 'reader';
  return null;
}

// outlook_mail when the reader ran: its state decides (the table in section 22), unless the Microsoft 365
// connector itself read his mail in this run. A failed read keeps the stored items (they expire as usual).
function readerSource(reader, fromConnector, now) {
  if (reader.state === 'ok') {
    var body = reader.body_mode === 'full' && !reader.body_complete;
    var detail = body ? (OUTLOOK_BODY_DETAIL[reader.body_reason] ||
      (reader.focused_inbox ? null : 'Some Outlook messages were only available as previews.')) : null;
    if (reader.focused_inbox) {
      detail = (detail ? detail + ' ' : '') + 'Turn off Focused Inbox in Outlook Web so the next update can check all inbox messages.';
    }
    return { state: reader.body_reason === 'unread_changed' ? 'error' : 'ok', detail: detail, checked_at: now };
  }
  if (fromConnector && fromConnector.state === 'ok') return fromConnector;
  var d = READER_STATE[reader.state] || READER_STATE.error;
  return { state: d[0], detail: d[1], checked_at: now };
}

// ---------- meetings ----------

function meetingId(source, ref) { return 'm_' + C.hash36(source + '|' + ref); }

function checkMeetings(list, index, counts) {
  var byId = {}, order = [];
  arr(list).forEach(function (m) {
    if (!isObj(m)) { counts.malformed++; return; }
    var source = oneOf(m.source, CALENDAR_SOURCES, null);
    var ref = typeof m.ref === 'string' && m.ref.trim() ? m.ref : null;
    var start = isoOrNull(m.start);
    if (!source || !ref || !start) { counts.malformed++; return; }
    var conn = C.connectorOfSource(source);
    if (!C.isEvidenced(index, conn, ref)) { counts.meetings++; return; }
    var rec = {
      id: meetingId(source, ref),
      source: source,
      ref: ref,
      title: str(m.title, 200) || '(no title)',
      start: start,
      end: isoOrNull(m.end) || start,
      all_day: m.all_day === true,
      online: m.online === true,
      location: str(m.location, 200),
      organizer: str(m.organizer, 120),
      attendee_count: typeof m.attendee_count === 'number' && m.attendee_count >= 0 ? Math.round(m.attendee_count) : null,
      my_response: oneOf(m.my_response, RESPONSES, null),
      link: C.cleanLink(index, conn, m.link)
    };
    if (!(rec.id in byId)) order.push(rec.id);
    byId[rec.id] = rec;
  });
  return order.map(function (id) { return byId[id]; });
}

function mergeMeetings(oldMeetings, runMeetings, sources, ctx) {
  var out = [];
  CALENDAR_SOURCES.forEach(function (s) {
    if (sources[s].state === 'off') return; // a calendar he turned off: its meetings go
    var from = sources[s].state === 'ok' ? runMeetings : oldMeetings;
    from.forEach(function (m) { if (m.source === s) out.push(m); });
  });
  out = out.filter(function (m) {
    var end = timeOf(m.end) || timeOf(m.start);
    return end === null || ctx.nowD.getTime() - end <= 7 * DAY;
  });
  out.sort(function (a, b) { return (timeOf(a.start) || 0) - (timeOf(b.start) || 0); });
  return out;
}

function findMeeting(lists, source, ref) {
  for (var i = 0; i < lists.length; i++) {
    for (var j = 0; j < lists[i].length; j++) {
      var m = lists[i][j];
      if (m.ref === ref && (!source || m.source === source)) return m;
    }
  }
  return null;
}

// ---------- items ----------

function itemId(source, ref, kind, title) {
  return 'i_' + C.hash36(source + '|' + ref + '|' + kind + '|' + C.norm(title));
}

// A Slack ref is the message ts (seconds.microseconds): its time comes from the ts, not from the model.
function slackTime(source, ref) {
  if (source !== 'slack' || !/^\d{10}\.\d{6}$/.test(ref)) return null;
  return C.isoLocal(new Date(parseInt(ref.slice(0, 10), 10) * 1000));
}

function stripLinks(s) { return s.replace(/https?:\/\/\S+/gi, '[link removed]'); }

// `email` (ignoring case) is written in this run's tool results for the connector, as a whole address.
function emailInResults(index, conn, email) {
  var e = index && index.connectors && index.connectors[conn];
  if (!e || typeof email !== 'string' || !email) return false;
  var needle = email.toLowerCase();
  var texts = e.raw.concat(e.rawNorm);
  for (var t = 0; t < texts.length; t++) {
    var hay = texts[t].toLowerCase(), from = 0, i;
    while ((i = hay.indexOf(needle, from)) !== -1) {
      var before = i > 0 ? hay.charAt(i - 1) : '';
      var after = hay.charAt(i + needle.length), after2 = hay.charAt(i + needle.length + 1);
      var startOk = !before || !/[a-z0-9._%+@-]/.test(before);
      var endOk = !after || (!/[a-z0-9_%+@-]/.test(after) && !(after === '.' && /[a-z0-9]/.test(after2)));
      if (startOk && endOk) return true;
      from = i + 1;
    }
  }
  return false;
}

// JXA reads a literal U+2028 in a regex as a line break, so these two are built from strings.
var LINE_CTRL = new RegExp('[\\u0000-\\u001F\\u007F\\u2028\\u2029]+', 'g');
var BODY_CTRL = new RegExp('[\\u0000-\\u0009\\u000B-\\u001F\\u007F\\u2028\\u2029]', 'g');

function oneLine(v, max) {
  return typeof v === 'string' ? str(v.replace(LINE_CTRL, ' '), max) : null;
}

// The access_request fields of one run item (section 19). `target` is the stored item being updated, or
// null for a new one. Returns the fields to set, or null when a new item lacks its subject or message.
function accessFields(x, index, conn, ctx, target) {
  var out = {};
  var subject = oneLine(typeof x.draft_subject === 'string' ? stripLinks(x.draft_subject) : null, 120);
  var body = typeof x.draft_body === 'string'
    ? str(stripLinks(x.draft_body).replace(/\r\n?/g, '\n').replace(BODY_CTRL, ' '), 600) : null;
  if (!target && (!subject || !body)) return null;
  if (subject) out.draft_subject = subject;
  if (body) out.draft_body = body;
  var name = oneLine(x.send_to_name, 80);
  if (name) out.send_to_name = name;
  else if (!target) out.send_to_name = null;
  // An address is kept only when this run's tool results contain it. Never guessed.
  var email = typeof x.send_to_email === 'string' ? x.send_to_email.trim() : '';
  var okEmail = email.length <= 120 && EMAIL_RE.test(email) && emailInResults(index, conn, email);
  if (okEmail) out.send_to_email = email;
  else if (!target) out.send_to_email = null;
  if (!target) { out.sent_at = null; out.sent_ref = null; out.answer = null; out.answer_at = null; out.answer_ref = null; }
  var sentRef = typeof x.sent_ref === 'string' ? x.sent_ref.trim() : '';
  if (sentRef && C.isEvidenced(index, conn, sentRef)) {
    out.sent_ref = sentRef;
    out.sent_at = isoOrNull(x.sent_at) || ctx.now;
  }
  var ansRef = typeof x.answer_ref === 'string' ? x.answer_ref.trim() : '';
  if (ANSWERS.indexOf(x.answer) >= 0 && ansRef && C.isEvidenced(index, conn, ansRef)) {
    out.answer = x.answer;
    out.answer_ref = ansRef;
    out.answer_at = isoOrNull(x.answer_at) || ctx.now;
  }
  return out;
}

function isLocked(locked, k) {
  return locked.indexOf(k) >= 0 || (ACCESS_LOCK[k] !== undefined && locked.indexOf(ACCESS_LOCK[k]) >= 0);
}

// ---------- reply drafts and excerpts (section 28) ----------

function collapse(s) { return String(s).replace(/\s+/g, ' ').trim(); }

// Sentence ends: . ! ? and the Arabic question mark, Urdu full stop, CJK marks and the ellipsis character.
var SENTENCE_END = /^[.!?؟۔。！？…]$/;
var CLOSER = /^[\s"'”’)\]»]$/;
var CLOSE_MARK = /^["'”’)\]»]$/;

// At most `max` characters. A longer text is cut after the last sentence end that fits (a full stop must be
// followed by a space or the end, so "3.5" stays whole); with none, at the last space; with none, hard.
function cutReply(text, max) {
  var cps = Array.from(text);
  if (cps.length <= max) return text;
  var best = -1, i;
  for (i = 0; i < max; i++) {
    if (!SENTENCE_END.test(cps[i])) continue;
    var next = i + 1 < cps.length ? cps[i + 1] : '';
    if (!next || CLOSER.test(next)) best = i;
  }
  if (best >= 0) {
    var end = best;
    while (end + 1 < max && end + 1 < cps.length && CLOSE_MARK.test(cps[end + 1])) end++;
    return cps.slice(0, end + 1).join('').trim();
  }
  for (i = max - 1; i > 0; i--) if (/^\s$/.test(cps[i])) return cps.slice(0, i).join('').trim();
  return cps.slice(0, max).join('').trim();
}

// A reply body as saved: no link (every http or https address becomes [link removed]), no control characters
// (line breaks stay), runs of blank lines shortened, trimmed, cut to 1500 characters. null when nothing is left.
function cleanBody(v) {
  if (typeof v !== 'string') return null;
  var t = stripLinks(v).replace(/\r\n?/g, '\n').replace(BODY_CTRL, ' ')
    .replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
  return t ? cutReply(t, REPLY_MAX) : null;
}

// Plain text for the model's question labels and hints: one line, cut.
function cleanQuestions(list) {
  var out = [], seen = {};
  arr(list).forEach(function (q) {
    if (!isObj(q) || out.length >= MAX_QUESTIONS) return;
    var key = typeof q.key === 'string' ? q.key.trim() : '';
    var label = oneLine(q.label, 80);
    if (!DRAFT_KEY.test(key) || !label || seen[key]) return;
    seen[key] = true;
    out.push({ key: key, label: label, hint: oneLine(q.hint, 120) });
  });
  return out;
}

// The draft a run returned, checked: a ready one with text, or needs_input with at least one question.
// null for none; a draft that is not usable counts as malformed.
function readRunDraft(d, ctx, counts) {
  if (!isObj(d)) return null;
  if (d.state === 'ready') {
    var body = cleanBody(d.body);
    if (!body) { counts.malformed++; return null; }
    return { state: 'ready', body: body, questions: [], answers: {}, source: 'auto', made_at: ctx.now, detail: null };
  }
  if (d.state === 'needs_input') {
    var qs = cleanQuestions(d.questions);
    if (!qs.length) { counts.malformed++; return null; }
    return { state: 'needs_input', body: null, questions: qs, answers: {}, source: 'auto', made_at: null, detail: null };
  }
  counts.malformed++;
  return null;
}

// A run never overwrites a draft that is being written, a ready draft he asked for or a body he edited
// (locked). It may turn needs_input into ready, refresh an auto draft and replace a failed one.
function applyRunDraft(rec, draft) {
  if (!draft || rec.needs_reply !== true || rec.status !== 'open') return;
  if (isLocked(arr(rec.locked), 'reply_draft_body')) return;
  var cur = rec.reply_draft;
  if (isObj(cur) && (cur.state === 'drafting' || (cur.state === 'ready' && cur.source === 'asked'))) return;
  rec.reply_draft = draft;
}

// Text of the Outlook reader file (whitespace collapsed), for excerpt evidence.
function readerTexts(reader) {
  var out = [];
  if (!reader || reader.state !== 'ok') return out;
  function add(v) { if (typeof v === 'string' && v) out.push(collapse(v)); }
  arr(reader.mails).forEach(function (m) { add(m.label); add(m.subject); add(m.body); });
  arr(reader.messages).forEach(function (m) { add(m.subject); add(m.body); });
  return out;
}

// Every string of this run's results for one connector, whitespace collapsed (built once per run).
function connectorTexts(index, conn) {
  var e = index.connectors[conn];
  if (!e) return [];
  if (!e.collapsed) {
    var list = [];
    e.set.forEach(function (v) { if (typeof v === 'string' && v) list.push(collapse(v)); });
    e.raw.forEach(function (t) { list.push(collapse(t)); });
    e.rawNorm.forEach(function (t) { list.push(collapse(t)); });
    e.collapsed = list;
  }
  return e.collapsed;
}

// The excerpt a run gave, kept only when its text (whitespace collapsed) is in this run's tool results for the item's
// connector or, for Outlook mail, in the reader file. Shorter than 8 characters it must be a whole value. A run
// excerpt over 1500 characters is cut first. null for none or not found (counted when it was given).
function runExcerpt(v, index, source, counts) {
  if (typeof v !== 'string' || !v.trim()) return null;
  var ex = str(collapse(v), REPLY_MAX);
  if (!ex) return null;
  var whole = ex.length < 8;
  var texts = connectorTexts(index, C.connectorOfSource(source));
  if (source === 'outlook_mail') texts = texts.concat(arr(index.readerText));
  for (var i = 0; i < texts.length; i++) {
    if (whole ? texts[i] === ex : texts[i].indexOf(ex) >= 0) return ex;
  }
  counts.excerpts++;
  return null;
}

// A draft that has been "drafting" for 10 minutes becomes "failed". The start is made_at (set when the request is
// saved), else the item's updated_at; with neither it counts as stuck. Changes the loaded copy only and returns the
// ids it recovered; the caller deletes their request files (forgetRequests) once the store is saved.
function recoverDrafts(store, nowD) {
  var ids = [];
  arr(store.items).forEach(function (it) {
    var d = it.reply_draft;
    if (!isObj(d) || d.state !== 'drafting') return;
    var t = timeOf(d.made_at);
    if (t === null) t = timeOf(it.updated_at);
    if (t !== null && nowD.getTime() - t < DRAFT_STUCK_MS) return;
    it.reply_draft = { state: 'failed', body: d.body, questions: d.questions, answers: d.answers, source: d.source,
      made_at: d.made_at, detail: DRAFT_TIMEOUT };
    ids.push(it.id);
  });
  return ids;
}
function forgetRequests(H, ids) { ids.forEach(function (id) { bestEffort(function () { removeDraftRequest(H, id); }); }); }

// His optional instruction for one draft waits in data/.draft-<id>.json until the run has used it.
function draftRequestPath(H, id) { return C.paths(H).data + '/.draft-' + id + '.json'; }
function removeDraftRequest(H, id) { if (/^[a-z0-9_]{2,64}$/.test(id)) C.remove(draftRequestPath(H, id)); }

// An accepted or declined answer finishes the request, unless he set the status himself.
function answerDone(it) {
  if ((it.answer === 'accepted' || it.answer === 'declined') && it.status === 'open' && arr(it.locked).indexOf('status') < 0) {
    it.status = 'done';
  }
}

function mergeItems(store, list, index, ctx, counts) {
  var items = arr(store.items);
  var byId = {};
  items.forEach(function (it) { byId[it.id] = it; });
  var kept = 0, dropped = 0;

  arr(list).forEach(function (x) {
    if (!isObj(x)) { counts.malformed++; return; }
    var kind = oneOf(x.kind, KINDS, null);
    var source = oneOf(x.source, ITEM_SOURCES, null);
    var ref = typeof x.ref === 'string' && x.ref.trim() ? x.ref : null;
    var title = str(x.title, 140);
    if (!kind || !source || !ref || !title) { counts.malformed++; return; }
    if (isOff(ctx.on, source)) { counts.switchedOff++; return; } // stored ones stay until they expire
    var conn = C.connectorOfSource(source);
    var ev = evidenceOf(index, source, ref);
    if (!ev) { dropped++; return; }
    kept++;

    var meetingRef = typeof x.meeting_ref === 'string' && x.meeting_ref ? x.meeting_ref : null;
    var meeting = meetingRef ? findMeeting([store.meetings], null, meetingRef) : null;
    var fields = {
      kind: kind,
      title: title,
      summary: str(x.summary, 400) || '',
      importance: oneOf(x.importance, LEVELS, 'medium'),
      status: oneOf(x.status, STATUSES, 'open'),
      due_date: dateOnly(x.due_date),
      due_time: timeOnly(x.due_time),
      owner: str(x.owner, 80),
      from: str(x.from, 120),
      source: source,
      ref: ref,
      link: ev === 'reader' ? index.reader[ref] : C.cleanLink(index, conn, x.link),
      received_at: slackTime(source, ref) || isoOrNull(x.received_at),
      meeting_id: meeting ? meeting.id : null,
      needs_reply: x.needs_reply === true
    };

    var target = null;
    if (typeof x.existing_id === 'string' && byId[x.existing_id]) target = byId[x.existing_id];
    var id = itemId(source, ref, kind, title);
    if (!target && byId[id]) target = byId[id];

    // Access requests (section 19): extra fields, checked against this run's tool results.
    // A user item or a removed one is never changed, so its fields are not read.
    var live = target && (target.origin === 'user' || target.status === 'removed') ? null : target;
    // Reply drafts (section 28): an excerpt and a draft, for mail and Slack items that are not access requests.
    var excerpt = null, draft = null;
    if (kind === 'access_request') {
      var extra = (target && !live) ? {} : accessFields(x, index, conn, ctx, live);
      if (!extra) { counts.malformed++; kept--; return; }
      Object.keys(extra).forEach(function (k) { fields[k] = extra[k]; });
    } else {
      ACCESS_KEYS.forEach(function (k) { fields[k] = null; });
      if (!(target && !live)) {   // his own items and removed ones are never changed, so nothing is read for them
        excerpt = runExcerpt(x.excerpt, index, source, counts);
        draft = readRunDraft(x.reply_draft, ctx, counts);
      }
    }

    if (target) {
      if (!byId[id]) byId[id] = target; // a later duplicate in this run updates the same record
      // His own items and the ones he removed are never changed by a run (section 16).
      if (target.origin === 'user' || target.status === 'removed') return;
      // Keep a link already checked for the same message when this run gave none that checks out.
      if (fields.link === null && target.source === source && target.ref === ref) fields.link = target.link || null;
      var locked = arr(target.locked);
      Object.keys(fields).forEach(function (k) { if (!isLocked(locked, k)) target[k] = fields[k]; });
      if (excerpt) target.excerpt = excerpt;   // a run that gives none leaves the stored one alone
      applyRunDraft(target, draft);
      answerDone(target);
      target.updated_at = ctx.now;
    } else {
      var rec = { id: id };
      Object.keys(fields).forEach(function (k) { rec[k] = fields[k]; });
      rec.reply_draft = null;
      rec.excerpt = excerpt;
      applyRunDraft(rec, draft);
      rec.first_seen_at = ctx.now;
      rec.updated_at = ctx.now;
      answerDone(rec);
      items.push(rec);
      byId[id] = rec;
    }
  });

  // An access request never has a reply draft or an excerpt; the excerpt of a finished or removed item is deleted.
  items.forEach(function (it) {
    if (it.kind === 'access_request') { it.reply_draft = null; it.excerpt = null; }
    if (it.status === 'done' || it.status === 'cancelled' || it.status === 'removed') it.excerpt = null;
  });
  items = items.filter(function (it) { return !expired(it, ctx); });
  store.items = capItems(items);
  return { kept: kept, dropped: dropped };
}

function ageMs(iso, ctx) {
  var t = timeOf(iso);
  return t === null ? null : ctx.nowD.getTime() - t;
}

function expired(it, ctx) {
  if (it.status === 'removed') {
    var gone = ageMs(it.updated_at, ctx);
    return gone !== null && gone > 30 * DAY;
  }
  if ((it.status === 'done' || it.status === 'cancelled')) {
    var upd = ageMs(it.updated_at, ctx);
    if (upd !== null && upd > 2 * DAY) return true;
  }
  var recv = ageMs(it.received_at || it.first_seen_at, ctx);
  if (it.kind === 'important_email') return recv !== null && recv > 7 * DAY;
  if (it.kind === 'access_request') return it.status === 'open' && recv !== null && recv > 30 * DAY;
  if (it.kind === 'decision') return recv !== null && recv > 30 * DAY;
  if (it.kind === 'deadline' || it.kind === 'action_item') {
    if (it.due_date) {
      var past = daysPastDue(it.due_date, ctx.now);
      return past !== null && past > 14;
    }
    return recv !== null && recv > 30 * DAY;
  }
  return false;
}

// Over the cap: drop low before medium before high, oldest received_at first.
function capItems(items) {
  if (items.length <= ITEM_CAP) return items;
  var rank = { low: 0, medium: 1, high: 2 };
  var order = items.map(function (it, i) { return i; });
  order.sort(function (a, b) {
    var ra = rank[items[a].importance] === undefined ? 1 : rank[items[a].importance];
    var rb = rank[items[b].importance] === undefined ? 1 : rank[items[b].importance];
    if (ra !== rb) return ra - rb;
    var ta = timeOf(items[a].received_at || items[a].first_seen_at), tb = timeOf(items[b].received_at || items[b].first_seen_at);
    ta = ta === null ? -Infinity : ta;
    tb = tb === null ? -Infinity : tb;
    if (ta !== tb) return ta < tb ? -1 : 1;
    return a - b;
  });
  var drop = {};
  order.slice(0, items.length - ITEM_CAP).forEach(function (i) { drop[i] = true; });
  return items.filter(function (it, i) { return !drop[i]; });
}

// ---------- evidence refs (outcomes, findings) ----------

// Keep refs evidenced in this run; `known(source, ref)` may also accept a ref already in the store
// and return its stored record (its link then counts as checked).
function checkRefs(list, index, known, max) {
  var out = [], seen = {};
  arr(list).forEach(function (r) {
    if (!isObj(r)) return;
    var source = oneOf(r.source, REF_SOURCES, null);
    var ref = typeof r.ref === 'string' && r.ref.trim() ? r.ref : null;
    if (!source || !ref || seen[source + '|' + ref]) return;
    var conn = C.connectorOfSource(source);
    var link = null;
    var ev = evidenceOf(index, source, ref);
    if (ev === 'reader') {
      link = index.reader[ref];
    } else if (ev === 'tool') {
      link = C.cleanLink(index, conn, r.link);
    } else {
      var rec = known ? known(source, ref) : null;
      if (!rec) return;
      link = C.cleanLink(index, conn, r.link);
      if (link === null && typeof r.link === 'string' && rec.link && r.link.trim() === rec.link) link = rec.link;
    }
    seen[source + '|' + ref] = true;
    out.push({ source: source, ref: ref, link: link, label: str(r.label, 140) });
  });
  return max ? out.slice(0, max) : out;
}

function mergeOutcomes(store, list, index, runMeetings, oldMeetings, ctx, counts) {
  var outcomes = arr(store.meeting_outcomes);
  var byId = {};
  outcomes.forEach(function (o, i) { byId[o.id] = i; });

  arr(list).forEach(function (x) {
    if (!isObj(x)) { counts.malformed++; return; }
    var source = oneOf(x.meeting_source, CALENDAR_SOURCES, null);
    var ref = typeof x.meeting_ref === 'string' && x.meeting_ref ? x.meeting_ref : null;
    var summary = str(x.summary, 600);
    if (!source || !ref || !summary) { counts.malformed++; return; }
    var meeting = findMeeting([store.meetings, runMeetings, oldMeetings], source, ref);
    var evidence = meeting ? checkRefs(x.evidence, index, null, 6) : [];
    if (!meeting || !evidence.length) { counts.outcomes++; return; }
    var rec = {
      id: 'o_' + meeting.id,
      meeting_id: meeting.id,
      meeting_title: meeting.title,
      meeting_start: meeting.start,
      summary: summary,
      decisions: arr(x.decisions).map(function (d) { return str(d, 300); }).filter(Boolean).slice(0, 10),
      action_items: arr(x.action_items).filter(isObj).map(function (a) {
        return { task: str(a.task, 300), owner: str(a.owner, 80), due_date: dateOnly(a.due_date) };
      }).filter(function (a) { return a.task; }).slice(0, 15),
      evidence: evidence,
      updated_at: ctx.now
    };
    if (rec.id in byId) outcomes[byId[rec.id]] = rec;
    else { byId[rec.id] = outcomes.length; outcomes.push(rec); }
  });

  outcomes = outcomes.filter(function (o) {
    var age = ageMs(o.meeting_start, ctx);
    return age === null || age <= 14 * DAY;
  });
  outcomes.sort(function (a, b) { return (timeOf(b.meeting_start) || 0) - (timeOf(a.meeting_start) || 0); });
  store.meeting_outcomes = outcomes;
}

function mergeFindings(store, list, index, oldItems, oldMeetings, ctx, counts) {
  var pool = oldItems.concat(arr(store.items), oldMeetings, arr(store.meetings));
  function known(source, ref) {
    for (var i = 0; i < pool.length; i++) if (pool[i].source === source && pool[i].ref === ref) return pool[i];
    return null;
  }
  var kept = [], ids = {}, removedIds = {};
  arr(store.removed_findings).forEach(function (r) { if (isObj(r) && typeof r.id === 'string') removedIds[r.id] = true; });
  arr(list).forEach(function (x) {
    if (!isObj(x)) { counts.malformed++; return; }
    var title = str(x.title, 140);
    if (!title) { counts.malformed++; return; }
    var evidence = checkRefs(x.evidence, index, known, 8);
    if (!evidence.length) { counts.findings++; return; }
    var id = 'f_' + C.hash36(C.norm(title));
    if (ids[id] || removedIds[id]) return;
    ids[id] = true;
    kept.push({
      id: id,
      title: title,
      detail: str(x.detail, 500) || '',
      importance: oneOf(x.importance, LEVELS, 'medium'),
      evidence: evidence,
      updated_at: ctx.now
    });
  });
  if (kept.length) {
    store.findings = kept.slice(0, 5);
  } else {
    store.findings = arr(store.findings).filter(function (f) {
      var age = ageMs(f.updated_at, ctx);
      return age !== null && age <= 3 * DAY;
    });
  }
}

// ---------- page edits (section 16) ----------

// His own meetings go 7 days after they end, hidden calendar meetings that are no longer
// stored are forgotten, and a removed finding is remembered for 30 days.
function pruneEdits(store, ctx) {
  store.user_meetings = arr(store.user_meetings).filter(function (m) {
    var end = timeOf(m.end) || timeOf(m.start);
    return end === null || ctx.nowD.getTime() - end <= 7 * DAY;
  });
  var present = {};
  arr(store.meetings).forEach(function (m) { present[m.id] = true; });
  store.hidden_meetings = arr(store.hidden_meetings).filter(function (id) { return present[id]; });
  store.removed_findings = arr(store.removed_findings).filter(function (r) {
    var age = ageMs(r.removed_at, ctx);
    return age === null || age <= 30 * DAY;
  });
}

var ITEM_LABEL = { deadline: 'deadline', action_item: 'action item', decision: 'decision', important_email: 'important email',
  access_request: 'access request' };
var ACCESS_ADD_FIELDS = ['title', 'kind', 'importance', 'summary', 'send_to_name', 'send_to_email', 'draft_subject', 'draft_body'];
var ACCESS_EDIT_FIELDS = ['send_to_name', 'send_to_email', 'draft_subject', 'draft_body', 'sent', 'answer'];
var ITEM_ADD_FIELDS = ['kind', 'title', 'due_date', 'due_time', 'owner', 'importance', 'summary'];
var ITEM_EDIT_FIELDS = ['title', 'kind', 'due_date', 'due_time', 'owner', 'importance', 'summary', 'status', 'needs_reply'];
var REPLY_EDIT_FIELDS = ['reply_draft_body'];   // every kind but access_request (section 28)
var MEETING_ADD_FIELDS = ['title', 'date', 'start', 'end', 'location', 'notes'];

function fail(msg) { var e = new Error(msg); e.plain = true; throw e; }

function codePoints(s) { return Array.from(s).length; }

// A trimmed string of min..max characters. Only summary and notes may hold newlines.
function cleanText(v, label, min, max, multiline) {
  if (v === null || v === undefined) v = '';
  if (typeof v !== 'string') fail('The ' + label + ' must be text.');
  var t = v.trim();
  var bad = multiline ? /[\u0000-\u0009\u000B-\u001F\u007F]/ : /[\u0000-\u001F\u007F]/;
  if (bad.test(t)) fail('The ' + label + ' has characters that are not allowed.');
  var n = codePoints(t);
  if (n < min) fail('The ' + label + ' is needed.');
  if (n > max) fail('The ' + label + ' is too long (at most ' + max + ' characters).');
  return t;
}

function cleanDate(v, label, needed) {
  if (v === null || v === undefined || v === '') {
    if (needed) fail('The ' + label + ' is needed.');
    return null;
  }
  var d = dateOnly(v);
  if (!d) fail('The ' + label + ' is not a real date (use YYYY-MM-DD).');
  return d;
}

function cleanTime(v, label, needed) {
  if (v === null || v === undefined || v === '') {
    if (needed) fail('The ' + label + ' is needed.');
    return null;
  }
  var t = timeOnly(v);
  if (!t) fail('The ' + label + ' is not a time (use HH:MM).');
  return t;
}

function cleanChoice(v, list, label) {
  if (list.indexOf(v) < 0) fail('The ' + label + ' must be one of: ' + list.join(', ') + '.');
  return v;
}

function cleanId(v, prefixes) {
  if (typeof v !== 'string' || !/^[a-z0-9_]{2,64}$/.test(v)) fail('That item is not known.');
  if (prefixes && !prefixes.some(function (p) { return v.indexOf(p) === 0; })) fail('That item is not known.');
  return v;
}

function onlyKeys(o, allowed, label) {
  Object.keys(o).forEach(function (k) {
    if (allowed.indexOf(k) < 0) fail('Unknown ' + label + ': ' + String(k).slice(0, 40) + '.');
  });
}

// "10 Nov" and "Tue 10 Nov" from YYYY-MM-DD.
function dmy(ymd, weekday) {
  var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(ymd);
  var mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  var day = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  var d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
  return (weekday ? day[d.getUTCDay()] + ' ' : '') + (+m[3]) + ' ' + mon[+m[2] - 1];
}

function q(t) { return '"' + t + '"'; }

function findById(list, id) {
  for (var i = 0; i < list.length; i++) if (list[i].id === id) return list[i];
  return null;
}

function newId(prefix, taken) {
  for (var n = 0; n < 20; n++) {
    var hex = C.randomHex(12), id = prefix;
    for (var i = 0; i < 12; i++) id += (parseInt(hex.substr(i * 2, 2), 16) % 36).toString(36);
    if (!taken(id)) return id;
  }
  throw new Error('could not make a new id');
}

// Local ISO date-time with offset from YYYY-MM-DD and HH:MM.
function localIso(date, time) {
  var d = C.parseISO(date + 'T' + time + ':00');
  return d ? C.isoLocal(d) : null;
}

function localHhmm(iso) {
  var d = C.parseISO(iso);
  return d ? hhmm(d) : null;
}

// Each op returns {text, apply(store)}; it throws fail(...) for anything it won't do.
function planOp(store, op, now, H) {
  if (!isObj(op) || typeof op.op !== 'string') fail('That change could not be read.');
  switch (op.op) {
    case 'add_item': return planAddItem(store, op, now);
    case 'edit_item': return planEditItem(store, op, now);
    case 'remove_item': return planRemoveItem(store, op, now);
    case 'add_meeting': return planAddMeeting(store, op);
    case 'edit_meeting': return planEditMeeting(store, op);
    case 'remove_meeting': return planRemoveMeeting(store, op);
    case 'unhide_meetings': return planUnhide(store, op);
    case 'remove_finding': return planRemoveFinding(store, op, now);
    case 'settings': return planSettings(store, op, now, H);
    case 'reset_settings': return planResetSettings(store, op, now, H);
    case 'draft_request': return planDraftRequest(store, op, now, H);
    case 'forget_fact': return planForgetFact(store, op, now, H);
  }
  fail('Unknown change: ' + op.op.slice(0, 40) + '.');
}

function planAddItem(store, op, now) {
  var kind = cleanChoice(op.kind, KINDS, 'type');
  if (kind === 'access_request') return planAddAccess(store, op, now);
  onlyKeys(op, ['op'].concat(ITEM_ADD_FIELDS), 'field');
  var rec = {
    kind: kind,
    title: cleanText(op.title, 'title', 1, 140, false),
    due_date: cleanDate(op.due_date, 'due date', kind === 'deadline'),
    due_time: cleanTime(op.due_time, 'due time', false),
    owner: cleanText(op.owner, 'owner', 0, 80, false) || null,
    importance: op.importance === undefined || op.importance === null ? 'medium' : cleanChoice(op.importance, LEVELS, 'importance'),
    summary: cleanText(op.summary, 'summary', 0, 400, true)
  };
  var text = 'Add the ' + ITEM_LABEL[kind] + ' ' + q(rec.title) + (rec.due_date ? ', due ' + dmy(rec.due_date) + ',' : '') + ' to your page?';
  return {
    text: text,
    apply: function (st) {
      var id = newId('u_', function (x) { return !!findById(st.items, x); });
      st.items.push({
        id: id, kind: rec.kind, title: rec.title, summary: rec.summary, importance: rec.importance, status: 'open',
        due_date: rec.due_date, due_time: rec.due_time, owner: rec.owner, from: null, source: 'manual', ref: null,
        link: null, received_at: now, meeting_id: null, needs_reply: false, first_seen_at: now, updated_at: now,
        origin: 'user', locked: [], send_to_name: null, send_to_email: null, draft_subject: null, draft_body: null,
        sent_at: null, sent_ref: null, answer: null, answer_at: null, answer_ref: null
      });
    }
  };
}

// An address typed on the page: empty means none, anything else must look like an address.
function cleanEmail(v) {
  var t = cleanText(v, 'address', 0, 120, false);
  if (!t) return null;
  if (!EMAIL_RE.test(t)) fail('That is not a valid email address.');
  return t;
}

// Text for the message he passes on: links are removed (section 19).
function cleanDraft(v, label, max, multiline) {
  var t = stripLinks(cleanText(v, label, 1, 2000, multiline));
  if (codePoints(t) > max) fail('The ' + label + ' is too long (at most ' + max + ' characters).');
  return t;
}

// The reply he typed or changed on the page (section 28): empty means clear the draft (null), else 1 to 1500
// characters with every http(s) link replaced by [link removed] (the length is checked after that).
function cleanReply(v) {
  var t = cleanText(v, 'reply', 0, REPLY_MAX, true);
  if (!t) return null;
  t = stripLinks(t);
  if (codePoints(t) > REPLY_MAX) fail('The reply is too long (at most ' + REPLY_MAX + ' characters).');
  return t;
}

function planAddAccess(store, op, now) {
  onlyKeys(op, ['op'].concat(ACCESS_ADD_FIELDS), 'field');
  var rec = {
    title: cleanText(op.title, 'title', 1, 140, false),
    importance: op.importance === undefined || op.importance === null ? 'medium' : cleanChoice(op.importance, LEVELS, 'importance'),
    summary: cleanText(op.summary, 'summary', 0, 400, true),
    send_to_name: cleanText(op.send_to_name, 'name', 0, 80, false) || null,
    send_to_email: cleanEmail(op.send_to_email),
    draft_subject: cleanDraft(op.draft_subject, 'subject', 120, false),
    draft_body: cleanDraft(op.draft_body, 'message', 600, true)
  };
  return {
    text: 'Add the access request ' + q(rec.title) + (rec.send_to_email ? ', to go to ' + rec.send_to_email + ',' : '') + ' to your page?',
    apply: function (st) {
      var id = newId('u_', function (x) { return !!findById(st.items, x); });
      st.items.push({
        id: id, kind: 'access_request', title: rec.title, summary: rec.summary, importance: rec.importance, status: 'open',
        due_date: null, due_time: null, owner: null, from: null, source: 'manual', ref: null,
        link: null, received_at: now, meeting_id: null, needs_reply: false, first_seen_at: now, updated_at: now,
        origin: 'user', locked: [], send_to_name: rec.send_to_name, send_to_email: rec.send_to_email,
        draft_subject: rec.draft_subject, draft_body: rec.draft_body, sent_at: null, sent_ref: null,
        answer: null, answer_at: null, answer_ref: null
      });
    }
  };
}

function shown(v, empty) { return v === null || v === undefined || v === '' ? empty : String(v); }

function planEditItem(store, op, now) {
  onlyKeys(op, ['op', 'id', 'fields'], 'field');
  var it = findById(store.items, cleanId(op.id, ['i_', 'u_']));
  if (!it || it.status === 'removed') fail('That item is not on your page any more.');
  if (!isObj(op.fields)) fail('There is nothing to change.');
  var isAccess = it.kind === 'access_request';
  onlyKeys(op.fields, isAccess ? ITEM_EDIT_FIELDS.concat(ACCESS_EDIT_FIELDS) : ITEM_EDIT_FIELDS.concat(REPLY_EDIT_FIELDS), 'field');
  var f = op.fields, set = {}, parts = [], solo = [];
  var who = function (n, e) { return e || n || 'nobody'; };
  Object.keys(f).forEach(function (k) {
    var v = f[k];
    switch (k) {
      case 'title':
        set.title = cleanText(v, 'title', 1, 140, false);
        parts.push('title ' + q(set.title) + ' (was ' + q(it.title) + ')');
        break;
      case 'kind':
        if (isAccess) fail('An access request can not become another type.');
        set.kind = cleanChoice(v, EDIT_KINDS, 'type');
        parts.push('type ' + ITEM_LABEL[set.kind] + ' (was ' + ITEM_LABEL[it.kind] + ')');
        break;
      case 'due_date':
        set.due_date = cleanDate(v, 'due date', false);
        parts.push('due date ' + (set.due_date ? dmy(set.due_date) : 'cleared') + ' (was ' + shown(it.due_date && dmy(it.due_date), 'not set') + ')');
        break;
      case 'due_time':
        set.due_time = cleanTime(v, 'due time', false);
        parts.push('due time ' + (set.due_time || 'cleared') + ' (was ' + shown(it.due_time, 'not set') + ')');
        break;
      case 'owner':
        set.owner = cleanText(v, 'owner', 0, 80, false) || null;
        parts.push('owner ' + (set.owner || 'cleared') + ' (was ' + shown(it.owner, 'not set') + ')');
        break;
      case 'importance':
        set.importance = cleanChoice(v, LEVELS, 'importance');
        parts.push('importance ' + set.importance + ' (was ' + shown(it.importance, 'not set') + ')');
        break;
      case 'summary':
        set.summary = cleanText(v, 'summary', 0, 400, true);
        parts.push('summary changed');
        break;
      case 'status':
        set.status = cleanChoice(v, STATUSES, 'status');
        parts.push('status ' + set.status + ' (was ' + shown(it.status, 'open') + ')');
        break;
      case 'needs_reply':
        if (typeof v !== 'boolean') fail('Waiting for your reply must be yes or no.');
        set.needs_reply = v;
        parts.push('waiting for your reply: ' + (v ? 'yes' : 'no') + ' (was ' + (it.needs_reply === true ? 'yes' : 'no') + ')');
        break;
      case 'send_to_name':
        set.send_to_name = cleanText(v, 'name', 0, 80, false) || null;
        parts.push('goes to name ' + (set.send_to_name || 'cleared') + ' (was ' + shown(it.send_to_name, 'nobody') + ')');
        solo.push('Change who ' + q(it.title) + ' goes to: ' + (set.send_to_name || 'nobody') + ' (was ' + who(it.send_to_name, null) + ')?');
        break;
      case 'send_to_email':
        set.send_to_email = cleanEmail(v);
        parts.push('goes to ' + (set.send_to_email || 'no address') + ' (was ' + shown(it.send_to_email, 'nobody') + ')');
        solo.push('Change who ' + q(it.title) + ' goes to: ' + (set.send_to_email || 'nobody') + ' (was ' + who(null, it.send_to_email) + ')?');
        break;
      case 'draft_subject':
        set.draft_subject = cleanDraft(v, 'subject', 120, false);
        parts.push('message subject ' + q(set.draft_subject));
        solo.push('Change the subject of the message for ' + q(it.title) + ' to ' + q(set.draft_subject) + '?');
        break;
      case 'draft_body':
        set.draft_body = cleanDraft(v, 'message', 600, true);
        parts.push('message changed');
        solo.push('Change the message for ' + q(it.title) + '?');
        break;
      case 'sent':
        if (typeof v !== 'boolean') fail('Sent must be yes or no.');
        set.sent = v;
        parts.push('marked as ' + (v ? 'sent' : 'not sent') + ' (was ' + (it.sent_at ? 'sent' : 'not sent') + ')');
        solo.push('Mark ' + q(it.title) + ' as ' + (v ? 'sent' : 'not sent') + '?');
        break;
      case 'answer':
        if (v === null || v === '') set.answer = null;
        else set.answer = cleanChoice(v, ANSWERS, 'answer');
        parts.push('answer ' + (set.answer || 'cleared') + ' (was ' + shown(it.answer, 'none') + ')');
        solo.push(set.answer ? 'Mark ' + q(it.title) + ' as ' + set.answer + '?' : 'Clear the answer to ' + q(it.title) + '?');
        break;
      case 'reply_draft_body':
        if (REPLY_SOURCES.indexOf(it.source) < 0) fail('A reply can only be written for a mail or Slack item.');
        if (it.reply_draft && it.reply_draft.state === 'drafting') fail('Claude is writing a reply for this item. Try again in a minute.');
        set.reply_draft_body = cleanReply(v);
        parts.push(set.reply_draft_body === null ? 'draft reply cleared' : 'draft reply changed');
        solo.push((set.reply_draft_body === null ? 'Clear' : 'Change') + ' the draft reply for ' + q(it.title) + '?');
        break;
    }
  });
  if (!parts.length) fail('There is nothing to change.');
  var kind = 'kind' in set ? set.kind : it.kind;
  var due = 'due_date' in set ? set.due_date : it.due_date;
  if (kind === 'deadline' && !due && ('kind' in set || 'due_date' in set)) fail('A deadline needs a due date.');
  return {
    text: parts.length === 1 && solo.length === 1 ? solo[0]
      : 'Change the ' + ITEM_LABEL[it.kind] + ' ' + q(it.title) + ': ' + parts.join('; ') + '?',
    apply: function (st) {
      var cur = findById(st.items, it.id);
      var locked = arr(cur.locked).slice();
      Object.keys(set).forEach(function (k) {
        if (k === 'sent') {
          cur.sent_at = set.sent ? (cur.sent_at || now) : null;
          if (!set.sent) cur.sent_ref = null;
        } else if (k === 'answer') {
          cur.answer = set.answer;
          cur.answer_at = set.answer ? now : null;
          if (!set.answer) cur.answer_ref = null;
        } else if (k === 'reply_draft_body') {
          var old = isObj(cur.reply_draft) ? cur.reply_draft : null;
          if (set[k] === null) {
            // Empty clears the draft, and a later run may write a new one.
            cur.reply_draft = null;
            locked = locked.filter(function (f) { return f !== k; });
            return;
          }
          cur.reply_draft = { state: 'ready', body: set[k], questions: old ? old.questions : [], answers: old ? old.answers : {},
            source: 'asked', made_at: now, detail: null };
        } else {
          cur[k] = set[k];
          if (k === 'status' && set[k] !== 'open') cur.excerpt = null;
        }
        if (locked.indexOf(k) < 0) locked.push(k);
      });
      cur.locked = locked;
      answerDone(cur);
      cur.updated_at = now;
    }
  };
}

function planRemoveItem(store, op, now) {
  onlyKeys(op, ['op', 'id'], 'field');
  var it = findById(store.items, cleanId(op.id, ['i_', 'u_']));
  if (!it || it.status === 'removed') fail('That item is not on your page any more.');
  return {
    text: 'Remove ' + q(it.title) + ' from your page?',
    apply: function (st) {
      var cur = findById(st.items, it.id);
      cur.status = 'removed';
      cur.excerpt = null;
      if (arr(cur.locked).indexOf('status') < 0) cur.locked = arr(cur.locked).concat(['status']);
      cur.updated_at = now;
    }
  };
}

function checkTimes(date, start, end) {
  var s = C.parseISO(date + 'T' + start + ':00');
  if (!s) fail('That date and time do not exist.');
  if (end) {
    var e = C.parseISO(date + 'T' + end + ':00');
    if (!e || e.getTime() <= s.getTime()) fail('The meeting has to end after it starts.');
  }
}

function planAddMeeting(store, op) {
  onlyKeys(op, ['op'].concat(MEETING_ADD_FIELDS), 'field');
  var m = {
    title: cleanText(op.title, 'title', 1, 140, false),
    date: cleanDate(op.date, 'date', true),
    start: cleanTime(op.start, 'start time', true),
    end: cleanTime(op.end, 'end time', false),
    location: cleanText(op.location, 'location', 0, 120, false) || null,
    notes: cleanText(op.notes, 'notes', 0, 400, true) || null
  };
  checkTimes(m.date, m.start, m.end);
  return {
    text: 'Add meeting ' + q(m.title) + ' on ' + dmy(m.date, true) + ', ' + m.start + (m.end ? ' to ' + m.end : '') + ', to your page?',
    apply: function (st) {
      var id = newId('um_', function (x) { return !!findById(st.user_meetings, x); });
      var start = localIso(m.date, m.start);
      st.user_meetings.push({
        id: id, source: 'manual', ref: null, title: m.title, start: start, end: m.end ? localIso(m.date, m.end) : start,
        all_day: false, online: false, location: m.location, organizer: null, attendee_count: null,
        my_response: null, link: null, notes: m.notes
      });
    }
  };
}

function planEditMeeting(store, op) {
  onlyKeys(op, ['op', 'id', 'fields'], 'field');
  var id = cleanId(op.id, ['um_']);
  var cur = findById(store.user_meetings, id);
  if (!cur) fail('That meeting is not on your page any more.');
  if (!isObj(op.fields)) fail('There is nothing to change.');
  onlyKeys(op.fields, MEETING_ADD_FIELDS, 'field');
  var f = op.fields, s0 = C.parseISO(cur.start), e0 = C.parseISO(cur.end);
  var old = {
    title: cur.title, date: s0 ? C.localDate(s0) : null, start: s0 ? hhmm(s0) : null,
    end: s0 && e0 && e0.getTime() > s0.getTime() ? hhmm(e0) : null, location: cur.location, notes: cur.notes
  };
  var chg = {}, parts = [];
  Object.keys(f).forEach(function (k) {
    var v = f[k];
    if (k === 'title') chg.title = cleanText(v, 'title', 1, 140, false);
    else if (k === 'date') chg.date = cleanDate(v, 'date', true);
    else if (k === 'start') chg.start = cleanTime(v, 'start time', true);
    else if (k === 'end') chg.end = cleanTime(v, 'end time', false);
    else if (k === 'location') chg.location = cleanText(v, 'location', 0, 120, false) || null;
    else if (k === 'notes') chg.notes = cleanText(v, 'notes', 0, 400, true) || null;
    if (k === 'title') parts.push('title ' + q(chg.title) + ' (was ' + q(old.title) + ')');
    else if (k === 'date') parts.push('date ' + dmy(chg.date, true) + ' (was ' + shown(old.date && dmy(old.date, true), 'not set') + ')');
    else if (k === 'start') parts.push('start ' + chg.start + ' (was ' + shown(old.start, 'not set') + ')');
    else if (k === 'end') parts.push('end ' + (chg.end || 'cleared') + ' (was ' + shown(old.end, 'not set') + ')');
    else if (k === 'location') parts.push('location ' + (chg.location || 'cleared') + ' (was ' + shown(old.location, 'not set') + ')');
    else if (k === 'notes') parts.push('notes changed');
  });
  if (!parts.length) fail('There is nothing to change.');
  var fin = {};
  Object.keys(old).forEach(function (k) { fin[k] = k in chg ? chg[k] : old[k]; });
  checkTimes(fin.date, fin.start, fin.end);
  return {
    text: 'Change the meeting ' + q(old.title) + ': ' + parts.join('; ') + '?',
    apply: function (st) {
      var m = findById(st.user_meetings, id);
      var start = localIso(fin.date, fin.start);
      m.title = fin.title;
      m.start = start;
      m.end = fin.end ? localIso(fin.date, fin.end) : start;
      m.location = fin.location || null;
      m.notes = fin.notes || null;
    }
  };
}

function planRemoveMeeting(store, op) {
  onlyKeys(op, ['op', 'id'], 'field');
  var id = cleanId(op.id, ['um_', 'm_']);
  if (id.indexOf('um_') === 0) {
    var mine = findById(store.user_meetings, id);
    if (!mine) fail('That meeting is not on your page any more.');
    return {
      text: 'Remove your meeting ' + q(mine.title) + ' from your page?',
      apply: function (st) { st.user_meetings = st.user_meetings.filter(function (m) { return m.id !== id; }); }
    };
  }
  var cal = findById(store.meetings, id);
  if (!cal) fail('That meeting is not on your page any more.');
  if (store.hidden_meetings.indexOf(id) >= 0) fail('That meeting is already hidden.');
  return {
    text: 'Hide the meeting ' + q(cal.title) + ' from your page? It stays in your calendar.',
    apply: function (st) { st.hidden_meetings.push(id); }
  };
}

function planUnhide(store, op) {
  onlyKeys(op, ['op'], 'field');
  var n = store.hidden_meetings.length;
  if (!n) fail('No meetings are hidden.');
  return {
    text: 'Show the ' + (n === 1 ? 'hidden meeting' : n + ' hidden meetings') + ' on your page again?',
    apply: function (st) { st.hidden_meetings = []; }
  };
}

function planRemoveFinding(store, op, now) {
  onlyKeys(op, ['op', 'id'], 'field');
  var id = cleanId(op.id, ['f_']);
  var f = findById(store.findings, id);
  if (!f) fail('That finding is not on your page any more.');
  return {
    text: 'Remove the finding ' + q(f.title) + ' from your page?',
    apply: function (st) {
      st.findings = st.findings.filter(function (x) { return x.id !== id; });
      st.removed_findings.push({ id: id, removed_at: now });
    }
  };
}

// ---------- reply drafts (section 28) ----------

// Side effects of an operation that live outside store.json (draft-memory.json, the draft request file) register
// how to put them back; cmdChange runs them when the store can't be saved. MARK is printed after a saved change.
var UNDO = [];
var MARK = null;
function undoLater(fn) { UNDO.push(fn); }
function restoreFile(path) {
  var before = C.readText(path);
  undoLater(function () { if (before === null) C.remove(path); else C.writeTextAtomic(path, before); });
}

// The mail or Slack item a reply is for.
function replyTarget(store, op) {
  var it = findById(store.items, cleanId(op.id, ['i_', 'u_']));
  if (!it || it.status === 'removed') fail('That item is not on your page any more.');
  if (it.kind === 'access_request') fail('An access request has its own message. A reply is not written for it.');
  if (REPLY_SOURCES.indexOf(it.source) < 0) fail('A reply can only be written for a mail or Slack item.');
  return it;
}

// Saves what he answered as remembered details: one per key (a key that exists gets the new label and value),
// the 200 most recently used kept. `about` is the item's title the first time.
function rememberFacts(H, given, about, now) {
  restoreFile(C.paths(H).draftMemory);
  var facts = C.loadFacts(H);
  given.forEach(function (n) {
    var hit = null;
    facts.forEach(function (f) { if (f.key === n.key) hit = f; });
    if (hit) {
      hit.label = n.label;
      hit.value = n.value;
      hit.saved_at = now;
      hit.used_at = now;
      hit.uses += 1;
    } else {
      facts.push({ id: newId('df_', function (x) { return facts.some(function (f) { return f.id === x; }); }),
        key: n.key, label: n.label, value: n.value, about: Array.from(about).slice(0, 120).join(''),
        saved_at: now, used_at: now, uses: 1 });
    }
  });
  C.saveFacts(H, facts);
}

function planDraftRequest(store, op, now, H) {
  onlyKeys(op, ['op', 'id', 'answers', 'instruction', 'remember'], 'field');
  var it = replyTarget(store, op);
  var cur = isObj(it.reply_draft) ? it.reply_draft : null;
  if (cur && cur.state === 'drafting') fail('Claude is already writing a reply for this item.');
  var questions = cur ? cur.questions : [];
  var answers = {}, given = [];
  if (op.answers === undefined || op.answers === null) {
    if (cur) Object.keys(cur.answers).forEach(function (k) { answers[k] = cur.answers[k]; });
  } else {
    if (!isObj(op.answers)) fail('The answers could not be read.');
    Object.keys(op.answers).forEach(function (k) {
      var qn = null;
      questions.forEach(function (x) { if (x.key === k) qn = x; });
      if (!qn) fail('That question is not part of this reply: ' + String(k).slice(0, 40) + '.');
      var v = cleanText(op.answers[k], 'answer to ' + q(qn.label), 0, ANSWER_MAX, false);
      if (!v) return;
      answers[k] = v;
      given.push({ key: k, label: qn.label, value: v });
    });
  }
  var instruction = cleanText(op.instruction, 'instruction', 0, INSTRUCTION_MAX, true);
  var remember = true;
  if (op.remember !== undefined && op.remember !== null) {
    if (typeof op.remember !== 'boolean') fail('Remember must be yes or no.');
    remember = op.remember;
  }
  return {
    text: 'Ask Claude to write a reply for ' + q(it.title) + '?',
    apply: function (st) {
      var c = findById(st.items, it.id);
      var old = isObj(c.reply_draft) ? c.reply_draft : null;
      // made_at is when the request was saved: a draft that is still drafting 10 minutes later is stuck.
      c.reply_draft = { state: 'drafting', body: old ? old.body : null, questions: old ? old.questions : [],
        answers: answers, source: 'asked', made_at: now, detail: null };
      var path = draftRequestPath(H, it.id);
      restoreFile(path);
      if (instruction) C.writeJSONAtomic(path, { instruction: instruction });
      else C.remove(path);
      if (remember && given.length) rememberFacts(H, given, it.title, now);
      MARK = 'draft:' + it.id;
    }
  };
}

function planForgetFact(store, op, now, H) {
  onlyKeys(op, ['op', 'id'], 'field');
  var id = typeof op.id === 'string' && /^df_[a-z0-9]{1,40}$/.test(op.id) ? op.id : null;
  var facts = C.loadFacts(H);
  var fact = null;
  facts.forEach(function (f) { if (f.id === id) fact = f; });
  if (!fact) fail('That detail is not remembered any more.');
  return {
    text: 'Forget ' + q(fact.label + ': ' + fact.value) + '?',
    apply: function () {
      restoreFile(C.paths(H).draftMemory);
      C.saveFacts(H, facts.filter(function (f) { return f.id !== id; }));
    }
  };
}

// ---------- settings from the page (section 17) ----------

var PREF_LABEL = {
  important_people: 'Important people', flag_topics: 'Topics to always flag', ignore_senders: 'Ignored senders'
};
var OWN_PREFIX = 'Your own instructions: "';

function hourList(hs) { return hs.map(function (h) { return (h < 10 ? '0' : '') + h + ':00'; }).join(', '); }

function lower(list) { return list.map(function (x) { return x.toLowerCase(); }); }

// One plain line for a changed setting.
function prefLine(key, was, now) {
  switch (key) {
    case 'refresh_hours': return 'Update times: ' + hourList(was) + ' -> ' + hourList(now);
    case 'meetings_days_ahead': return 'Meetings shown for the next ' + now + ' days (was ' + was + ')';
    case 'due_soon_days': return 'A deadline is due soon within ' + now + ' days (was ' + was + ')';
    case 'max_full_reads': return 'Emails Claude reads in full per update: ' + now + ' (was ' + was + ')';
    case 'outlook_web_full': return now ? 'Read full messages from Outlook Web in Chrome' : 'Turn off full messages from Outlook Web';
    case 'own_instructions': return now ? OWN_PREFIX + now + '"' : 'Your own instructions: cleared';
  }
  var added = now.filter(function (s) { return lower(was).indexOf(s.toLowerCase()) < 0; });
  var gone = was.filter(function (s) { return lower(now).indexOf(s.toLowerCase()) < 0; });
  var parts = [];
  if (added.length) parts.push('added ' + added.join(', '));
  if (gone.length) parts.push('removed ' + gone.join(', '));
  return PREF_LABEL[key] + ': ' + (parts.length ? parts.join('; ') : 'order changed');
}

// Keeps the preview inside the Helper dialog (1600 characters): his own text is cut first, with its length.
function fitPreview(lines) {
  var text = lines.join('\n');
  if (text.length <= 1600) return text;
  var out = lines.map(function (l) {
    if (l.indexOf(OWN_PREFIX) !== 0) return l;
    var body = l.slice(OWN_PREFIX.length, -1);
    var n = Array.from(body).length;
    var room = Math.max(40, 1560 - (text.length - body.length) - String(n).length - 20);
    return OWN_PREFIX + Array.from(body).slice(0, room).join('') + '..." (' + n + ' characters)';
  }).join('\n');
  return out.length > 1600 ? out.slice(0, 1597) + '...' : out;
}

function writeSettings(H, mutate) {
  var file = C.readJSON(settingsPath(H));
  var s = isObj(file) ? file : {};
  mutate(s);
  C.writeJSONAtomic(settingsPath(H), s);
}

// Keep the page's "Next update" right at once: the stored schedule follows his update times.
function followSchedule(st, H) {
  st.status.schedule = { hours: C.loadPrefs(H).prefs.refresh_hours, stale_after_hours: st.status.schedule.stale_after_hours };
}

function planSettings(store, op, now, H) {
  onlyKeys(op, ['op', 'prefs'], 'field');
  if (!isObj(op.prefs)) fail('The settings could not be read.');
  onlyKeys(op.prefs, C.PREF_KEYS, 'setting');
  var current = C.loadPrefs(H).prefs;
  var next = {}, lines = [];
  Object.keys(op.prefs).forEach(function (k) {
    var r = C.checkPref(k, op.prefs[k]);
    if (r.error) fail(r.error);
    if (JSON.stringify(r.value) === JSON.stringify(current[k])) return;
    next[k] = r.value;
    lines.push(prefLine(k, current[k], r.value));
  });
  if (!lines.length) fail('Nothing to change.');
  return {
    text: fitPreview(lines),
    apply: function (st) {
      writeSettings(H, function (s) {
        var p = isObj(s.prefs) ? s.prefs : {};
        Object.keys(next).forEach(function (k) { p[k] = next[k]; });
        s.prefs = p;
      });
      followSchedule(st, H);
    }
  };
}

function planResetSettings(store, op, now, H) {
  onlyKeys(op, ['op'], 'field');
  return {
    text: 'Put all settings back to their defaults?',
    apply: function (st) {
      writeSettings(H, function (s) { delete s.prefs; });
      followSchedule(st, H);
    }
  };
}

// FILE holds the percent-encoded JSON exactly as the page URL carried it.
function readChange(file) {
  var raw = C.readText(file);
  if (raw === null) fail('The change could not be read.');
  raw = raw.trim();
  // Exactly what encodeURIComponent can produce.
  if (!raw || raw.length > 16000 || !/^(?:[A-Za-z0-9_.!~*'()-]|%[0-9A-Fa-f]{2})+$/.test(raw)) fail('The change could not be read.');
  var json;
  try { json = decodeURIComponent(raw); } catch (e) { fail('The change could not be read.'); }
  try { return JSON.parse(json); } catch (e2) { fail('The change could not be read.'); }
}

function cmdChange(args, write) {
  var home = args[0], file = args[1], now = args[2];
  if (args.length !== 3 || !file) return usage();
  var nowD = C.parseISO(now);
  if (!nowD) { C.stderr('store.js: NOW is not an ISO date-time: ' + now + '\n'); return 1; }
  var H = C.home(home);
  try {
    var op = readChange(file);
    if (!write) {
      var preview = C.loadStore(H, nowD);
      recoverDrafts(preview, nowD);   // a stuck draft can be asked for again
      var plan = planOp(preview, op, now, H);
      C.stdout(plan.text.length > 1600 ? plan.text.slice(0, 1597) + '...' : plan.text);
      C.stdout('\n');
      return 0;
    }
    return C.withStoreLock(H, function () {
      var store = C.loadStore(H, nowD);
      var stuck = recoverDrafts(store, nowD);
      // Settings ops also write settings.json, and drafts write draft-memory.json and a request file;
      // put them back when the store can't be saved.
      var before = C.readText(settingsPath(H));
      UNDO = [];
      MARK = null;
      try {
        planOp(store, op, now, H).apply(store);
        store.edit_seq = (store.edit_seq || 0) + 1;
        store.edited_at = now;
        C.saveStore(H, store, now);
      } catch (e2) {
        bestEffort(function () { if (before === null) C.remove(settingsPath(H)); else C.writeTextAtomic(settingsPath(H), before); });
        UNDO.reverse().forEach(function (fn) { bestEffort(fn); });
        throw e2;
      }
      forgetRequests(H, stuck);
      // The helper starts bin/draft-reply.sh when it sees this line (section 28).
      if (MARK) C.stdout(MARK + '\n');
      return 0;
    });
  } catch (e) {
    if (!e || !e.plain) throw e;
    C.stdout(e.message + '\n');
    return 1;
  }
}

// ---------- apply-draft and recover-drafts (section 28) ----------

// store.js apply-draft HOME ITEM_ID LOG NOW [timeout]: the log of the no-tools draft run (bin/draft-reply.sh).
// A usable answer ({"body": text}) becomes the item's draft: ready, source asked, links removed, cut at a sentence
// end over 1500 characters. Anything else sets failed with a plain detail. Only an item that is still "drafting"
// changes: a removed or missing item, or one that already left that state, exits 3 and nothing is saved.
// The store lock is held only for the write.
function cmdApplyDraft(args) {
  var home = args[0], id = args[1], log = args[2], now = args[3], extra = args[4];
  if (args.length < 4 || args.length > 5 || !log || (extra !== undefined && extra !== 'timeout')) return usage();
  if (typeof id !== 'string' || !/^[iu]_[a-z0-9]{1,40}$/.test(id)) { C.stderr('store.js: ITEM_ID must look like i_abc123\n'); return 1; }
  var nowD = C.parseISO(now);
  if (!nowD) { C.stderr('store.js: NOW is not an ISO date-time: ' + now + '\n'); return 1; }
  var H = C.home(home);
  var parsed = C.parseRunLog(log);
  var r = parsed.result, so = r && r.is_error === false && isObj(r.structured_output) ? r.structured_output : null;
  var body = null, why = null;
  if (so && typeof so.body === 'string') {
    body = cleanBody(so.body);
    if (!body) why = DRAFT_EMPTY;
  } else {
    why = extra === 'timeout' ? DRAFT_TIMEOUT : DRAFT_FAILED;
  }

  return C.withStoreLock(H, function () {
    var store = C.loadStore(H, nowD);
    removeDraftRequest(H, id);
    var it = findById(store.items, id);
    var d = it && it.status !== 'removed' && isObj(it.reply_draft) ? it.reply_draft : null;
    if (!d || d.state !== 'drafting') {
      C.stderr('store.js: ' + id + ' is gone or is not waiting for a draft; nothing saved\n');
      return 3;
    }
    it.reply_draft = why
      ? { state: 'failed', body: d.body, questions: d.questions, answers: d.answers, source: d.source, made_at: d.made_at, detail: why }
      : { state: 'ready', body: body, questions: d.questions, answers: d.answers, source: 'asked', made_at: now, detail: null };
    C.saveStore(H, store, now);
    if (why) C.stderr('store.js: the draft was not used: ' + why + '\n');
    return why ? 2 : 0;
  });
}

// store.js recover-drafts HOME NOW: prints "recovered N". Writes only when something changed.
function cmdRecoverDrafts(args) {
  var home = args[0], now = args[1];
  if (args.length !== 2) return usage();
  var nowD = C.parseISO(now);
  if (!nowD) { C.stderr('store.js: NOW is not an ISO date-time: ' + now + '\n'); return 1; }
  var H = C.home(home);
  return C.withStoreLock(H, function () {
    var store = C.loadStore(H, nowD);
    var stuck = recoverDrafts(store, nowD);
    if (stuck.length) { C.saveStore(H, store, now); forgetRequests(H, stuck); }
    C.stdout('recovered ' + stuck.length + '\n');
    return 0;
  });
}
