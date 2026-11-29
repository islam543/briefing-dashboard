// olk.js: the Outlook app reader (docs/contract.md section 25), the first route of the Outlook reader. Read-only.
// Usage:
//   osascript -l JavaScript olk.js read HOME NOW     reads his Outlook for Mac inbox into work/outlook.json (route app)
// bin/outlook-read.sh is the only caller (it adds the 30-second limit and reads the browser when this route is not ok).
//
// Rules this file keeps:
// - Never starts Outlook. Microsoft Outlook is only looked at when its process is already running (checked through
//   NSRunningApplication before any Application() object exists, and again before every Apple event).
// - Read-only: it only reads properties and element lists of Outlook's dictionary (Outlook.sdef). It sends none of
//   its commands and never assigns an Outlook property; tests/test-reader.sh greps this file for both.
// - Scope: the inbox of the default account (the application's `inbox`), mail with `time received` after SINCE (the
//   prompt's SINCE, C.runSince), newest first, at most 100. Per mail: ref olk:<id>, from (name and address), subject,
//   received, unread, body = plain text content, whitespace collapsed, at most 4,000 characters, all bodies together
//   at most 200,000 (later mails get a shorter body or none, and are never dropped).
// - Mail text is never printed or logged: it only goes to work/outlook.json (mode 600, atomic write).
// Test hook: BRIEFING_OLK_FAKE=<fixture.json> replaces Outlook with a fixture (tests only, see tests/test-reader.sh);
// BRIEFING_OLK_FAKE_TRACE=<file> then records every call. With BRIEFING_OWA_FAKE set and no BRIEFING_OLK_FAKE,
// Outlook counts as not running, so a test that fakes only the browsers can never reach the real app.
// Exit 0: ok, the file is written. Otherwise no file is written and the exit code is the state:
//   10 app_closed         Outlook is not running
//   11 no_account         no longer returned: zero accounts is reported as app_scripting_off (New Outlook shows zero)
//   12 app_scripting_off  Outlook runs but gives no inbox to scripts (New Outlook does this)
//   13 error              anything else: an Apple event timeout, a refused Automation permission, Outlook quitting
// 2 bad arguments, 3 internal error.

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

var BUNDLE = 'com.microsoft.Outlook';
var BUDGET_MS = 24000;   // bodies stop being read after this; outlook-read.sh stops the whole route at 30 seconds
var LIST_TRIES = 2;      // the inbox is listed once more when it changed while it was being read
var EXIT = { ok: 0, app_closed: 10, no_account: 11, app_scripting_off: 12, error: 13 };
// Apple event errors that say nothing about Outlook's scripting: the Automation permission is refused or still
// waits for his answer, the event timed out, Outlook quit, or the event was cancelled. They read as error.
var FATAL = [-1743, -1744, -1712, -600, -609, -128];

// ---------- entry ----------

function usage() {
  C.stderr('usage: olk.js read HOME NOW\n');
  return 2;
}

function run(argv) {
  var code;
  try {
    code = main(argv || []);
  } catch (e) {
    // The message is ours or the system's, never mail text.
    C.stderr('olk.js: internal error: ' + (e && e.message ? String(e.message).slice(0, 200) : 'unknown') + '\n');
    code = 3;
  }
  C.exit(code);
}

function main(a) {
  if (a[0] === 'read' && a.length === 3) return cmdRead(a[1], a[2]);
  return usage();
}

function isObj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
function arr(v) { return Array.isArray(v) ? v : []; }
function sleep(ms) { if (ms > 0) delay(ms / 1000); }
function gone() { return new Error('app_gone'); }
function isFatal(e) {
  return !!e && (String(e.message) === 'app_gone' || FATAL.indexOf(e.errorNumber) >= 0);
}
function isDate(d) { return d instanceof Date && !isNaN(d.getTime()); }

// ---------- Outlook layers ----------
// A layer answers: running() (no Apple event), accounts() -> number of mail accounts, inbox() -> whether the
// default account's inbox is there, ids(since) -> {ids, part}, fields(part) -> {times, subjects, senders, reads,
// after} (bulk reads of the same messages, `after` = their ids read again last), body(id) -> plain text or null.

function realLayer() {
  ObjC.import('AppKit');
  var olk = null;
  function processUp() {
    var list = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(BUNDLE);
    for (var i = 0; i < list.count; i++) {
      if (!list.objectAtIndex(i).terminated) return true;
    }
    return false;
  }
  // The Application object is only made after the process check, and every Apple event checks again
  // (running() asks Launch Services, it sends no Apple event), so an Outlook that quit is never started.
  function app() {
    if (!olk) {
      if (!processUp()) throw gone();
      olk = Application(BUNDLE);
    }
    if (!olk.running()) throw gone();
    return olk;
  }
  function inboxMessages() { return app().inbox.messages; }
  return {
    running: processUp,
    // Element counts only: exchange, IMAP and POP accounts (the account kinds of the application's dictionary).
    accounts: function () {
      var n = app().exchangeAccounts.length;
      n += app().imapAccounts.length;
      return n + app().popAccounts.length;
    },
    inbox: function () {
      var f = app().inbox();
      return f !== null && f !== undefined;
    },
    ids: function (since) {
      var part;
      try {
        part = inboxMessages().whose({ timeReceived: { _greaterThan: since } });
        return { ids: arr(part.id()), part: part };
      } catch (e) {
        if (isFatal(e)) throw e;
        // An Outlook that can't filter by date: every message of the inbox, filtered here.
        part = inboxMessages();
        return { ids: arr(part.id()), part: part };
      }
    },
    fields: function (part) {
      app(); var times = arr(part.timeReceived());
      app(); var subjects = arr(part.subject());
      app(); var senders = arr(part.sender());
      app(); var reads = arr(part.isRead());
      app(); var after = arr(part.id());
      return { times: times, subjects: subjects, senders: senders, reads: reads, after: after };
    },
    body: function (id) { return inboxMessages().byId(id).plainTextContent(); },
    budget: BUDGET_MS
  };
}

// Tests only. The fixture says whether Outlook runs, its account count, whether the inbox is there, its messages
// ({id, subject, sender: {name, address}, received (ISO), is_read, plain or plain_repeat: [text, times], plain_error})
// and what goes wrong: fail.{accounts,inbox,ids,fields,body} = an Apple event error number, sleep_ms (every call),
// body_sleep_ms, moving (how many listings see a new mail arrive while they are read), whose: false (every
// message comes back, as from an Outlook that can't filter), budget_ms.
function fakeLayer(path) {
  var fx = C.readJSON(path);
  if (!isObj(fx)) throw new Error('fake Outlook fixture not readable');
  var trace = C.env('BRIEFING_OLK_FAKE_TRACE');
  var msgs = arr(fx.messages).filter(isObj), listings = 0;
  function note(line) {
    if (!trace) return;
    var old = C.readText(trace) || '';
    C.writeTextAtomic(trace, old + line + '\n');
  }
  function step(name, extraMs, detail) {
    note(detail === undefined ? name : name + ' ' + detail);
    sleep((typeof fx.sleep_ms === 'number' ? fx.sleep_ms : 0) + (extraMs || 0));
    var f = isObj(fx.fail) ? fx.fail[name] : undefined;
    if (typeof f === 'number') throw { message: 'Apple event error ' + f, errorNumber: f };
  }
  function when(m) { return C.parseISO(m.received); }
  function byId(id) { return msgs.filter(function (m) { return m.id === id; })[0] || null; }
  return {
    running: function () { note('running'); return fx.running === true; },
    accounts: function () { step('accounts'); return fx.accounts; },
    inbox: function () { step('inbox'); return fx.inbox !== false; },
    ids: function (since) {
      step('ids');
      var part = fx.whose === false ? msgs : msgs.filter(function (m) { var d = when(m); return !!d && d > since; });
      return { ids: part.map(function (m) { return m.id; }), part: part };
    },
    fields: function (part) {
      step('fields');
      listings++;
      var after = part.map(function (m) { return m.id; });
      if (listings <= (fx.moving || 0)) after = after.concat([987654321]);
      return {
        times: part.map(function (m) { return when(m); }),
        subjects: part.map(function (m) { return m.subject === undefined ? null : m.subject; }),
        senders: part.map(function (m) { return m.sender === undefined ? null : m.sender; }),
        reads: part.map(function (m) { return m.is_read === undefined ? null : m.is_read; }),
        after: after
      };
    },
    body: function (id) {
      step('body', fx.body_sleep_ms, id);
      var m = byId(id);
      if (!m) return null;
      if (typeof m.plain_error === 'number') throw { message: 'Apple event error ' + m.plain_error, errorNumber: m.plain_error };
      if (Array.isArray(m.plain_repeat)) return new Array((m.plain_repeat[1] | 0) + 1).join(String(m.plain_repeat[0]));
      return m.plain === undefined ? null : m.plain;
    },
    budget: typeof fx.budget_ms === 'number' ? fx.budget_ms : BUDGET_MS
  };
}

// A test that fakes the browsers (BRIEFING_OWA_FAKE) but not the app: Outlook counts as not running.
function closedLayer() { return { running: function () { return false; } }; }

// ---------- read ----------

function cmdRead(home, now) {
  var nowD = C.parseISO(now);
  if (!nowD) { C.stderr('olk.js: NOW is not an ISO date-time\n'); return 2; }
  var t0 = Date.now();
  var H = C.home(home);
  var P = C.paths(H);
  var since = C.runSince(lastSuccess(H), C.loadConfig(H).FIRST_RUN_LOOKBACK_DAYS, nowD);
  var fake = C.env('BRIEFING_OLK_FAKE');
  var out;
  try {
    out = readApp(fake ? fakeLayer(fake) : C.env('BRIEFING_OWA_FAKE') ? closedLayer() : realLayer(), since, t0);
  } catch (e) {
    out = { state: 'error' };
  }
  if (out.state !== 'ok') return EXIT[out.state] || EXIT.error;
  C.mkdirp(P.work);
  C.writeJSONAtomic(P.outlook, {
    state: 'ok', route: 'app', app_state: 'ok', browser: null, host: null,
    read_at: now, since: C.isoLocal(since), mails: out.mails
  });
  return 0;
}

// last_success_at as prep.js reads it (store.json without the lock: it is replaced atomically by rename).
function lastSuccess(H) {
  var o = C.readJSON(C.paths(H).store);
  return (isObj(o) && o.schema_version === 1 ? C.shapeStore(o) : C.emptyStore()).status.last_success_at;
}

function readApp(layer, since, t0) {
  if (!layer.running()) return { state: 'app_closed' };

  // Outlook runs. Errors here (other than the fatal ones) or no answer at all mean it gives nothing to scripts.
  var n;
  try { n = layer.accounts(); } catch (e) { return { state: isFatal(e) ? 'error' : 'app_scripting_off' }; }
  if (typeof n !== 'number' || !isFinite(n)) return { state: 'app_scripting_off' };
  // New Outlook answers scripts with zero accounts and an empty inbox (seen live 2026-11-12), so zero accounts
  // cannot be told apart from "no account": both mean the app gives us no mail.
  if (n < 1) return { state: 'app_scripting_off' };
  try {
    if (!layer.inbox()) return { state: 'app_scripting_off' };
  } catch (e2) { return { state: isFatal(e2) ? 'error' : 'app_scripting_off' }; }

  // One listing: ids first, then the fields in bulk, then the ids again. A mail that arrives in between changes
  // the list, so the fields would not line up with the ids: list again, once.
  var snap = null;
  for (var i = 0; i < LIST_TRIES && !snap; i++) {
    var l, f;
    try { l = layer.ids(since); } catch (e3) { return { state: isFatal(e3) ? 'error' : 'app_scripting_off' }; }
    try { f = layer.fields(l.part); } catch (e4) { return { state: 'error' }; }
    if (steady(l.ids, f)) snap = { ids: l.ids, f: f };
  }
  if (!snap) return { state: 'error' };

  var picked = newest(snap, since);
  var mails = [], left = C.OLK_MAX_BODIES;
  for (var k = 0; k < picked.length; k++) {
    var p = picked[k], body = '';
    // Bodies newest first, while the time and the 200,000 characters last. A mail past either keeps its place
    // with an empty body. A body that can't be read (an HTML-only mail, say) is empty too.
    if (left > 0 && Date.now() - t0 < layer.budget) {
      var raw = null;
      try { raw = layer.body(p.id); } catch (e5) { if (isFatal(e5)) return { state: 'error' }; }
      body = C.olkText(raw, Math.min(C.OLK_MAX_BODY, left));
      left -= C.olkLength(body);
    }
    mails.push({
      ref: 'olk:' + p.id,
      from: { name: isObj(p.sender) ? p.sender.name : null, address: isObj(p.sender) ? p.sender.address : null },
      subject: p.subject,
      received: C.isoLocal(p.time),
      unread: p.read === false,
      body: body
    });
  }
  return { state: 'ok', mails: C.olkMails(mails) };
}

// The fields line up with the ids: same count everywhere and the same ids before and after.
function steady(ids, f) {
  var n = ids.length;
  if (f.times.length !== n || f.subjects.length !== n || f.senders.length !== n || f.reads.length !== n) return false;
  if (f.after.length !== n) return false;
  for (var i = 0; i < n; i++) if (f.after[i] !== ids[i]) return false;
  return true;
}

// The mail received after SINCE (checked here too: an Outlook that can't filter gives the whole inbox), with a
// usable id and date, newest first, at most 100.
function newest(snap, since) {
  var out = [];
  for (var i = 0; i < snap.ids.length; i++) {
    var id = snap.ids[i], t = snap.f.times[i];
    if (typeof id !== 'number' || !(id >= 1) || Math.floor(id) !== id || id > 999999999999999) continue;
    if (!isDate(t) || t.getTime() <= since.getTime()) continue;
    out.push({ id: id, time: t, subject: snap.f.subjects[i], sender: snap.f.senders[i], read: snap.f.reads[i] });
  }
  out.sort(function (a, b) { return b.time.getTime() - a.time.getTime() || b.id - a.id; });
  return out.slice(0, C.OLK_MAX_MAILS);
}
