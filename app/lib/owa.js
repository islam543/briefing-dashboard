// owa.js: the Outlook Web reader (docs/contract.md section 22), the browser route of section 25, with the
// background-tab rules of section 26. It reads previews and, when enabled, the Outlook reading pane.
// Usage:
//   osascript -l JavaScript owa.js read HOME NOW [APP_STATE [preview|full]]
//       reads the inbox list of his open Outlook tab into work/outlook.json (route web). APP_STATE is what the
//       app route (olk.js) found; it is kept as app_state, and app_scripting_off is reported instead of
//       browser_closed or no_tab (section 25).
//   osascript -l JavaScript owa.js page-script       prints the fixed page script (the tests check exactly this text)
// bin/outlook-read.sh is the only caller of `read` (it adds a time limit and a fallback file).
//
// Rules this file keeps:
// - Never starts a browser. Safari and Google Chrome are only looked at when their process is already running
//   (checked through NSRunningApplication before any Application() object exists, and again before every call).
// - One fixed page script runs in the tab. It reads the inbox DOM and scrolls the list. When full reading is
//   enabled, it may select an exact conversation row and read matching rendered messages from the reading pane.
// - Mail text is never printed or logged: it only goes to work/outlook.json (mode 600, atomic write).
// - At most 100 rows, 12 scroll steps and 20 seconds of reading; the list is put back at the top at the end.
// - Section 26, done here and never by the page script: a tab that is not shown is selected in its window for
//   the read (only when the browser is not the frontmost app), and the earlier selection is always put back; a
//   shown tab is reloaded once before the read when the browser is not frontmost and no mail is being written.
//   The reader never brings a browser to the front and never opens or closes a tab or a window.
// Test hook: BRIEFING_OWA_FAKE=<fixture.json> replaces both browsers with a fixture (tests only, see
// tests/test-reader.sh); BRIEFING_OWA_FAKE_TRACE=<file> then records every page script call, select, restore
// and reload.
// Exit 0 when the file was written, 2 bad arguments, 3 internal error (the caller then writes an error file).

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

var MAX_STEPS = 12;
var BUDGET_MS = 20000;
var WAIT_MS = 500;           // time for the list to draw the rows after a scroll
var STALE_READS = 2;         // stop after this many reads in a row that bring no new row
// Section 26 (background tabs).
var RELOAD_WAIT_MS = 25000;  // after a reload, wait at most this long for the inbox list
var POLL_MS = 1000;          // between looks at a tab that reloads
var MAX_LOOKS = 40;          // looks after a reload, whatever the clock says
var GONE_LOOKS = 10;         // an inbox list still there after this many looks counts as the reloaded one
var EMPTY_LOOKS = 3;         // an empty list must stay empty this many looks in a row (rows can come late)
var SIGNIN_LOOKS = 4;        // looks in a row on a sign-in page before the tab counts as signed out
var VISIBLE_LOOKS = 4;       // looks for a tab the reader selected to be shown
var BODY_BUDGET_MS = 32000;
var BODY_LOOKS = 6;
var PAGE_STATES = ['ok', 'signed_out', 'not_inbox', 'layout_changed', 'error'];
var INBOX_PATH = /^\/mail\/(\d+\/)?(inbox(\/.*)?)?$/i;   // the inbox addresses the page script accepts
var BROWSERS = [
  { key: 'safari', bundle: 'com.apple.Safari' },
  { key: 'chrome', bundle: 'com.google.Chrome' }
];
var SIGNIN_HOSTS = ['login.live.com', 'login.microsoftonline.com', 'login.microsoft.com', 'account.live.com'];
// Safari: "You must enable 'Allow JavaScript from Apple Events' ..."; Chrome: "Executing JavaScript through
// AppleScript is turned off ...".
var JS_OFF = /JavaScript from Apple Events|JavaScript through AppleScript/i;

// ---------- the page script (runs inside his Outlook tab) ----------
// Page actions are fixed. A number or null reads the inbox list; a fixed command can inspect the inbox,
// select a particular conversation row, or read the messages Outlook has rendered for that conversation.
var PAGE_SCRIPT = String.raw`(function (arg) {
  "use strict";
  var MAX_ROWS = 100, MAX_LABEL = 600, MAX_MESSAGES = 20, MAX_BODY = 12000;
  var REF = /^[A-Za-z0-9+\/=_.:-]{8,300}$/;
  var MESSAGE = '[aria-label="Email message"]';
  var command = arg && typeof arg === "object" ? arg : null;
  var scrollTo = command && command.action === "inspect" ? command.scrollTo : arg;
  var out = { v: 1, page: "error", rows: [], top: 0, height: 0, view: 0, after: null, hidden: false, compose: true };
  function has(sel) { return !!document.querySelector(sel); }
  function scroller(list) {
    var e = list, i, inner;
    for (i = 0; e && i < 12; i++, e = e.parentElement) {
      if (e.scrollHeight > e.clientHeight + 1) {
        var oy = String(window.getComputedStyle(e).overflowY || "");
        if (oy === "auto" || oy === "scroll" || oy === "overlay") return e;
      }
    }
    inner = list.querySelector('[data-is-scrollable="true"]');
    return inner || list;
  }

  function validRef(value) {
    return typeof value === "string" && REF.test(value) && !/\s/.test(value);
  }
  function decodedRef(value) {
    try { var ref = decodeURIComponent(value); return validRef(ref) ? ref : null; }
    catch (e) { return null; }
  }
  function drawn(node) {
    if (!node || !node.isConnected || !node.getClientRects().length || node.closest('[aria-hidden="true"],[hidden],[inert]')) return false;
    var visibility = window.getComputedStyle(node).visibility;
    return visibility !== "hidden" && visibility !== "collapse";
  }
  function visibleRow(row, sc) {
    if (!drawn(row)) return false;
    var rect = row.getBoundingClientRect(), view = sc.getBoundingClientRect();
    return rect.bottom > Math.max(0, view.top) && rect.top < Math.min(window.innerHeight, view.bottom) &&
           rect.right > Math.max(0, view.left) && rect.left < Math.min(window.innerWidth, view.right);
  }
  function isMessageList(list) {
    var label = list.getAttribute("aria-label") || "";
    return /^Message list(?:$|\b)/i.test(label) && !list.closest('[role="document"],#ReadingPaneContainerId');
  }
  function text(node, limit) {
    return node && typeof node.innerText === "string"
      ? Array.from(node.innerText.replace(/\s+/g, " ").trim()).slice(0, limit).join("") : "";
  }
  function focusedInbox() {
    var names = new Set();
    Array.from(document.querySelectorAll('[role="tab"],[role="button"],button')).forEach(function (node) {
      if (node.closest('[role="document"],[role="listbox"],#ReadingPaneContainerId') || !drawn(node)) return;
      var namesOnNode = [node.getAttribute("aria-label"), text(node, 40)];
      namesOnNode.forEach(function (name) {
        var label = String(name || "").trim().toLowerCase();
        if (label === "focused" || label === "other") names.add(label);
      });
    });
    return names.size === 2;
  }
  function unreadMatches(item, expected) {
    if (item.unread !== expected) return false;
    var read = hasRowAction(item.node, "Mark as read"), unread = hasRowAction(item.node, "Mark as unread");
    return !(read && unread) && (!read || expected) && (!unread || !expected);
  }
  function hasRowAction(row, label) {
    return !!row.querySelector('button[aria-label="' + label + '"],[role="button"][aria-label="' + label + '"]');
  }
  function paneSnapshot() {
    var panes = Array.from(document.querySelectorAll('#ReadingPaneContainerId')).filter(drawn);
    if (panes.length !== 1) return null;
    var pane = panes[0];
    var groups = pane.querySelectorAll('[data-app-section="ConversationContainer"]');
    if (groups.length !== 1 || !drawn(groups[0])) return null;
    var group = groups[0];
    var cards = Array.from(group.querySelectorAll(MESSAGE)).filter(function (node) {
      return drawn(node) && !node.closest('[role="document"]');
    });
    var headings = Array.from(pane.querySelectorAll('[id^="CONV_"]')).filter(function (node) {
      return drawn(node) && !node.closest('[role="document"]') && /^CONV_.+_SUBJECT$/.test(node.id);
    });
    var countMatch = /^([0-9]+) messages?$/i.exec(group.getAttribute("aria-label") || "");
    var records = cards.slice(0, MAX_MESSAGES).map(function (card) {
      var fields = new Map(), id = null;
      var headers = card.querySelectorAll('[id^="MSG_"]');
      for (var j = 0; j < headers.length; j++) {
        var h = headers[j], m = /^MSG_(.+)_(FROM|DATETIME|SUBJECT)$/.exec(h.id);
        if (!m || !validRef(m[1]) || h.closest('[role="document"]') || h.closest(MESSAGE) !== card) continue;
        if ((id && id !== m[1]) || fields.has(m[2])) return null;
        id = m[1];
        fields.set(m[2], h);
      }
      return id ? { id: id, card: card, fields: fields } : null;
    });
    var heading = headings.length === 1 ? headings[0] : null;
    return { records: records, count: countMatch ? Number(countMatch[1]) : null, clipped: cards.length > MAX_MESSAGES,
             heading: heading, conflict: headings.length > 1, ref: heading ? heading.id.slice(5, -8) : null };
  }
  function sender(node) {
    var name = text(node, 120), address = null;
    if (node) {
      var link = node.querySelector('a[href^="mailto:"]');
      var detail = link ? link.getAttribute("href").slice(7).split("?")[0] : node.getAttribute("title") || name;
      var match = /(?:^|<)([A-Za-z0-9.!#$%&'*+\/=?^_{}|~-]+@[A-Za-z0-9.-]+)(?:>|$)/.exec(detail);
      if (match) address = match[1];
      if (address && name.slice(-address.length - 2) === "<" + address + ">") name = name.slice(0, -address.length - 2).trim();
    }
    return { name: name || null, address: address };
  }
  function message(record, snapshot, row) {
    var bodies = Array.from(record.card.querySelectorAll('[role="document"][aria-label="Message body"],#UniqueMessageBody[role="document"]'))
      .filter(function (node) { return drawn(node) && node.closest(MESSAGE) === record.card; });
    if (bodies.length !== 1 || bodies[0].isContentEditable || typeof bodies[0].innerText !== "string") return null;
    var body = bodies[0].innerText.trim();
    if (!body) return null;
    var chars = Array.from(body.slice(0, MAX_BODY * 2 + 2));
    var date = record.fields.get("DATETIME");
    var time = date && date.querySelector('time[datetime]');
    var iso = date && (date.getAttribute("datetime") || date.getAttribute("data-datetime") || (time && time.getAttribute("datetime")));
    var when = typeof iso === "string" && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d{1,9})?)?(?:Z|[+-]\d{2}:\d{2})$/.test(iso) ? Date.parse(iso) : NaN;
    // Some Outlook versions use a short message key scoped to the conversation.
    var ref = "owab:" + (record.id.length <= 18 ? out.path_ref + ":" : "") + record.id;
    return { ref: ref, conversation_ref: out.path_ref, from: sender(record.fields.get("FROM")),
             subject: text(record.fields.get("SUBJECT") || snapshot.heading, 300),
             received: isFinite(when) ? new Date(when).toISOString() : null, received_label: text(date, 120) || null,
             unread: snapshot.count === 1 && row ? row.unread : null,
             body: chars.slice(0, MAX_BODY).join(""), truncated: chars.length > MAX_BODY };
  }
  function mailAction(path, list, found, sc, messageList) {
    var bareInbox = /^\/mail\/(?:\d+\/)?(?:inbox\/?)?$/i.test(path);
    var detail = /^\/mail\/(?:\d+\/)?inbox\/id\/([^/]+)\/?$/i.exec(path);
    out.path_ref = detail ? decodedRef(detail[1]) : null;
    found = found.filter(function (item) {
      return validRef(item.ref) && item.node.closest('[role="listbox"]') === list &&
        !item.node.parentElement.closest('[role="document"],[role="option"]');
    });
    var selected = found.filter(function (item) { return item.node.getAttribute("aria-selected") === "true"; });
    out.selected_ref = selected.length === 1 ? selected[0].ref : null;
    var host = document.location.hostname;
    var ownOrigin = document.location.protocol === "https:" && document.location.port === "" &&
      ["outlook.live.com", "outlook.office.com", "outlook.office365.com", "outlook.cloud.microsoft"].indexOf(host) >= 0;
    out.focused_inbox = ownOrigin && messageList && focusedInbox();
    var dialog = Array.from(document.querySelectorAll('[role="dialog"],[aria-modal="true"]')).some(drawn);
    out.inbox_ready = ownOrigin && messageList && (bareInbox || !!out.path_ref) && !out.hidden && !out.compose && !dialog &&
      document.hasFocus() === false && drawn(list) && selected.length <= 1 &&
      (selected.length === 0 || out.selected_ref === out.path_ref);
    if (command.action === "inspect") {
      if (out.inbox_ready) {
        out.visible_refs = found.filter(function (entry) { return visibleRow(entry.node, sc); })
          .slice(0, MAX_ROWS).map(function (entry) { return entry.ref; });
        var sizes = new Set();
        found.forEach(function (entry) {
          var value = entry.node.getAttribute("aria-setsize");
          if (/^[1-9]\d{0,8}$/.test(value || "")) sizes.add(Number(value));
        });
        out.total_rows = sizes.size === 1 ? sizes.values().next().value : null;
      }
      return;
    }
    out.message_state = "unsafe";
    if (!out.inbox_ready || !validRef(command.ref)) return;
    var matches = found.filter(function (r) { return r.ref === command.ref; });
    var item = matches.length === 1 ? matches[0] : null;
    out.unread_changed = !!item && typeof command.unread === "boolean" && !unreadMatches(item, command.unread);

    if (command.action === "open") {
      if (command.allowUnread !== true || out.path_ref !== command.selectedRef ||
          typeof command.unread !== "boolean") return;
      // Scrolling may remove the previous row from the virtual list. Recheck it when still drawn.
      if (out.path_ref && typeof command.selectedUnread === "boolean") {
        var prior = found.filter(function (r) { return r.ref === out.path_ref; });
        if (prior.length === 1 && !unreadMatches(prior[0], command.selectedUnread)) out.unread_changed = true;
      }
      if (out.unread_changed) return;
      var row = item && item.node;
      if (!row || row.tagName !== "DIV" || row.getAttribute("aria-disabled") === "true" || !visibleRow(row, sc)) {
        out.message_state = "missing";
        return;
      }
      var previous = paneSnapshot();
      out.before = previous && out.path_ref !== command.ref
        ? previous.records.filter(Boolean).map(function (record) { return "owab:" + record.id; }) : [];
      if (out.path_ref !== command.ref) row.click();
      out.message_state = "opened";
      return;
    }

    if (command.action !== "message" || !Array.isArray(command.before) ||
        typeof command.unread !== "boolean" || out.unread_changed) return;
    out.message_state = "pending";
    if (!item || out.path_ref !== command.ref) return;
    var snapshot = paneSnapshot();
    if (!snapshot || snapshot.conflict) return;
    var known = snapshot.records.filter(Boolean);
    if (snapshot.ref !== command.ref) {
      // Some Outlook builds give the heading a local ID. In that layout the active row
      // and current route must agree, with a count and stable headers for the rendered cards.
      var local = /^[A-Za-z0-9_+\/-]{1,16}={0,2}$/.test(snapshot.ref || "");
      if (out.selected_ref !== command.ref || (snapshot.ref && !local)) return;
      if (local && (!known.length || known.length !== snapshot.records.length ||
          snapshot.count === null || snapshot.count < known.length)) return;
    }
    if (known.some(function (record) { return command.before.indexOf("owab:" + record.id) !== -1; })) return;
    var seen = new Set();
    out.messages = [];
    for (var j = 0; j < known.length; j++) {
      var m = message(known[j], snapshot, item);
      if (m && !seen.has(m.ref)) { seen.add(m.ref); out.messages.push(m); }
    }
    if (out.messages.length) out.message_state = "ok";
    out.messages_complete = out.messages.length > 0 && !snapshot.clipped &&
      snapshot.count === out.messages.length && snapshot.records.length === out.messages.length &&
      !out.messages.some(function (m) { return m.truncated; });
  }
  // Section 26: hidden is true when the tab is not shown (not the selected tab of its window, or a minimised
  // window); compose is true when the page has an editable message body, and stays true when that can't be told.
  try {
    out.hidden = document.hidden === true;
    out.compose = has('[contenteditable="true"],[contenteditable=""],[contenteditable="plaintext-only"]');
  } catch (e0) {
    out.compose = true;
  }
  try {
    var path = String(document.location.pathname || "/");
    if (path === "/mail") path = "/mail/";
    if (has('input[type="password"]') || /\/(owa\/auth|logon|login|signin)/i.test(path)) {
      out.page = "signed_out";
      return JSON.stringify(out);
    }
    var lists = document.querySelectorAll('[role="listbox"]');
    if (!lists.length) {
      out.page = has('a[href*="login.live.com"],a[href*="login.microsoftonline.com"],a[href*="nlp=1"]') ? "signed_out" : "not_inbox";
      return JSON.stringify(out);
    }
    var search = document.querySelector("#topSearchInput");
    if (!/^\/mail\/(\d+\/)?(inbox(\/.*)?)?$/i.test(path) || (search && String(search.value || "").trim())) {
      out.page = "not_inbox";
      return JSON.stringify(out);
    }
    // The open command may use only an unambiguous Outlook message list outside email markup.
    var messageLists = command ? Array.from(lists).filter(isMessageList) : [];
    if (messageLists.length === 1) lists = messageLists;
    var list = null, best = -1, i;
    for (i = 0; i < lists.length; i++) {
      if (lists[i].querySelector('[role="option"][data-convid]')) { list = lists[i]; break; }
      var n = lists[i].querySelectorAll('[role="option"]').length;
      if (n > best) { best = n; list = lists[i]; }
    }
    var opts = list.querySelectorAll('[role="option"]'), found = [], noLabel = 0;
    for (i = 0; i < opts.length; i++) {
      var ref = opts[i].getAttribute("data-convid");
      if (!ref) continue;
      var label = String(opts[i].getAttribute("aria-label") || "").replace(/\s+/g, " ").trim();
      if (!label) { noLabel++; continue; }
      var cps = Array.from(label);
      if (cps.length > MAX_LABEL) label = cps.slice(0, MAX_LABEL).join("").trim();
      var r = opts[i].getBoundingClientRect ? opts[i].getBoundingClientRect() : null;
      found.push({ ref: String(ref), label: label, unread: label.indexOf("Unread") === 0, y: r ? r.top : i, n: i, node: opts[i] });
    }
    if ((opts.length && !found.length) || noLabel) {
      out.page = "layout_changed";
      return JSON.stringify(out);
    }
    found.sort(function (a, b) { return a.y - b.y || a.n - b.n; });
    for (i = 0; i < found.length && out.rows.length < MAX_ROWS; i++) {
      out.rows.push({ ref: found[i].ref, label: found[i].label, unread: found[i].unread });
    }
    var sc = scroller(list);
    out.top = Math.round(sc.scrollTop || 0);
    out.height = Math.round(sc.scrollHeight || 0);
    out.view = Math.round(sc.clientHeight || 0);
    out.page = "ok";
    if (command) mailAction(path, list, found, sc, messageLists.length === 1);
    if ((!command || out.inbox_ready) && typeof scrollTo === "number" && isFinite(scrollTo) && scrollTo >= 0) {
      sc.scrollTop = scrollTo;
      out.after = Math.round(sc.scrollTop || 0);
    }
  } catch (e) {
    out.page = "error";
    out.rows = [];
    if (command) { out.messages = []; out.messages_complete = false; out.message_state = "unsafe"; }
  }
  return JSON.stringify(out);
})`;

// ---------- entry ----------

function usage() {
  C.stderr('usage: owa.js read HOME NOW [APP_STATE [preview|full]]\n       owa.js page-script\n');
  return 2;
}

function run(argv) {
  var code;
  try {
    code = main(argv || []);
  } catch (e) {
    // The message is ours or the system's, never page text.
    C.stderr('owa.js: internal error: ' + (e && e.message ? String(e.message).slice(0, 200) : 'unknown') + '\n');
    code = 3;
  }
  C.exit(code);
}

function main(a) {
  if (a[0] === 'page-script' && a.length === 1) { C.stdout(PAGE_SCRIPT + '\n'); return 0; }
  if (a[0] === 'read' && a.length >= 3 && a.length <= 5) {
    if (a.length === 5 && a[4] !== 'preview' && a[4] !== 'full') return usage();
    return cmdRead(a[1], a[2], a[3], a[4] === 'full');
  }
  return usage();
}

function isObj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
function arr(v) { return Array.isArray(v) ? v : []; }
function str(v) { return typeof v === 'string' ? v : ''; }

function hostOf(url) {
  var m = /^https:\/\/([^\/?#:]+)(?::\d+)?(?:[\/?#]|$)/i.exec(String(url || ''));
  return m ? m[1].toLowerCase() : null;
}

function isOutlook(url) {
  var h = hostOf(url);
  return !!h && C.OUTLOOK_HOSTS.indexOf(h) >= 0;
}

// The address is one of the inbox addresses (the page script says not_inbox for any other).
function isInboxPath(url) {
  var m = /^https:\/\/[^\/?#]+(\/[^?#]*)?/i.exec(String(url || ''));
  var path = m && m[1] ? m[1] : '/';
  return INBOX_PATH.test(path === '/mail' ? '/mail/' : path);
}

function bareInbox(url) {
  return /^https:\/\/[^/:?#]+\/mail(?:\/(?:\d+\/)?(?:inbox\/?)?)?(?:[?#].*)?$/i.test(url);
}

function conversationAt(url) {
  var m = /^https:\/\/[^/:?#]+\/mail\/(?:\d+\/)?inbox\/id\/([^/?#]+)\/?(?:[?#].*)?$/i.exec(url);
  if (!m) return null;
  try {
    var ref = decodeURIComponent(m[1]);
    return C.outlookRefOk(ref) ? ref : null;
  } catch (e) { return null; }
}

// A sign-in page on the way to Outlook: a Microsoft sign-in host whose address mentions Outlook.
function isOutlookSignIn(url) {
  var h = hostOf(url);
  if (!h || SIGNIN_HOSTS.indexOf(h) < 0) return false;
  var u = String(url);
  try { u = decodeURIComponent(u); } catch (e) { /* keep it as it is */ }
  return /outlook/i.test(u);
}

function sleep(ms) { if (ms > 0) delay(ms / 1000); }

// ---------- browser layers ----------
// A layer answers: running(b), tabs(b) -> [{w, t, url}], url(b, tab), call(b, tab, arg) -> the page script's text,
// and for section 26: frontmost(b), selected(b, tab) -> {t, url, id} (the selected tab of tab's window),
// select(b, tab), restore(b, tab, was), reload(b, tab, url), restoreView(b, tab, url).
// wait() and poll() pause; budget and reloadWait are ms.

function realLayer() {
  ObjC.import('AppKit');
  var apps = {};
  function processUp(b) {
    var list = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(b.bundle);
    for (var i = 0; i < list.count; i++) {
      if (!list.objectAtIndex(i).terminated) return true;
    }
    return false;
  }
  // The Application object is only made after the process check, and every use checks again
  // (running() asks Launch Services, it sends no Apple event), so a browser that quit is never started.
  function app(b) {
    if (!apps[b.key]) {
      if (!processUp(b)) throw new Error('browser_gone');
      apps[b.key] = Application(b.bundle);
    }
    if (!apps[b.key].running()) throw new Error('browser_gone');
    return apps[b.key];
  }
  function win(b, tab) { return app(b).windows.byId(tab.w); }
  function tabRef(b, tab) {
    var tabs = win(b, tab).tabs;
    return tab.id == null ? tabs[tab.t] : tabs.byId(tab.id);
  }
  // Makes tab number t (from 0) the selected tab of window w. Safari: the window's current tab. Chrome: its
  // active tab index (from 1). Neither brings the browser or the window to the front.
  function choose(b, w, t) {
    if (b.key === 'safari') w.currentTab = w.tabs[t];
    else w.activeTabIndex = t + 1;
  }
  return {
    running: processUp,
    tabs: function (b) {
      var a = app(b), out = [];
      var n = a.windows.length;
      for (var w = 0; w < n; w++) {
        var id, urls, ids = [];
        try {
          id = a.windows[w].id();
          urls = a.windows[w].tabs.url();
          if (b.key === 'chrome') ids = arr(a.windows[w].tabs.id());
        } catch (e) {
          if (String(e && e.message) === 'browser_gone') throw e;
          continue; // a window without tabs (settings, a dialog)
        }
        arr(urls).forEach(function (u, t) { out.push({ w: id, t: t, id: ids[t], url: str(u) }); });
      }
      return out;
    },
    url: function (b, tab) { return str(tabRef(b, tab).url()); },
    call: function (b, tab, arg) {
      var code = PAGE_SCRIPT + '(' + arg + ')';
      if (b.key === 'safari') return app(b).doJavaScript(code, { in: tabRef(b, tab) });
      return tabRef(b, tab).execute({ javascript: code });
    },
    frontmost: function (b) {
      var active = $.NSWorkspace.sharedWorkspace.frontmostApplication;
      return active.isNil() || active.bundleIdentifier.js === b.bundle;
    },
    selected: function (b, tab) {
      var w = win(b, tab);
      if (b.key === 'safari') {
        var cur = w.currentTab;
        return { t: cur.index() - 1, url: str(cur.url()), id: null };
      }
      return { t: w.activeTabIndex() - 1, url: str(w.activeTab.url()), id: w.activeTab.id() };
    },
    select: function (b, tab) {
      var w = win(b, tab);
      var index = tab.id == null ? tab.t : arr(w.tabs.id()).indexOf(tab.id);
      if (index < 0) throw new Error('no such tab');
      choose(b, w, index);
    },
    // The earlier selected tab, found again by its id (Chrome) or its address (Safari tabs have no id) when a
    // tab before it closed. Returns its number, or -1 when it is gone.
    restore: function (b, tab, was) {
      var w = win(b, tab), t = was.t;
      if (b.key === 'chrome' && was.id !== null && was.id !== undefined) t = arr(w.tabs.id()).indexOf(was.id);
      else {
        var urls = arr(w.tabs.url()).map(str);
        if (urls[t] !== was.url) t = urls.indexOf(was.url);
      }
      if (t >= 0) choose(b, w, t);
      return t;
    },
    // Safari has no reload command: the tab is sent to the address it already shows (without the part after #,
    // so it is a new load). Chrome: the tab's own reload command. No page script is involved.
    reload: function (b, tab, url) {
      if (b.key === 'safari') tabRef(b, tab).url = url;
      else tabRef(b, tab).reload();
    },
    restoreView: function (b, tab, url) { tabRef(b, tab).url = url; },
    wait: function () { sleep(WAIT_MS); },
    poll: function () { sleep(POLL_MS); },
    budget: BUDGET_MS,
    reloadWait: RELOAD_WAIT_MS,
    bodyBudget: BODY_BUDGET_MS
  };
}

// Tests only. The fixture says which browsers run, their tabs, and per tab either a fixed answer
// ("page", "throw", "raw") or a list of rows that scrolls like the real one (row_px, view_rows, start_top).
// Section 26 parts: "frontmost" (the browser key that is the frontmost app, or null; a fixture without it means
// he is using the browser that is asked), "minimised" ({browser: [window ids]}), and per tab "w" (window id,
// default 1), "selected" (the selected tab of its window; without one, the window's first tab), "compose",
// "reload" ("ok", "never": the list never comes back, "signin": the tab lands on a sign-in page), "load_polls"
// (looks that show Outlook's loading screen after a reload, default 2), "rows_after_reload" and "close_after"
// (the tab closes after this many page script calls). A tab is hidden when it is not the selected tab of its
// window or its window is minimised; a hidden tab that is reloaded never draws its list (seen live 2026-11-12).
function fakeLayer(path) {
  var fx = C.readJSON(path);
  if (!isObj(fx)) throw new Error('fake browser fixture not readable');
  var trace = C.env('BRIEFING_OWA_FAKE_TRACE');
  var live = {}, sel = {}, states = new Map();
  var SIGNIN_URL = 'https://login.live.com/login.srf?wa=wsignin1.0&wreply=https%3A%2F%2Foutlook.live.com%2Fmail%2F';
  // The tabs of a browser, as a list that can change (a tab that closes leaves it).
  function tabsOf(b) {
    if (!live[b.key]) live[b.key] = (isObj(fx.tabs) ? arr(fx.tabs[b.key]) : []).map(function (t) { return isObj(t) ? t : {}; });
    return live[b.key];
  }
  function winOf(t) { return typeof t.w === 'number' ? t.w : 1; }
  function tabAt(b, tab) {
    var t = tabsOf(b)[tab.t];
    if (!t) throw new Error('no such tab');
    return t;
  }
  function st(t) {
    if (!states.has(t)) states.set(t, { top: t.start_top || 0, calls: 0, reloaded: false, loading: 0, opened: null });
    return states.get(t);
  }
  function selOf(b, w) {
    var k = b.key + ' ' + w, list = tabsOf(b);
    if (!(k in sel) || list.indexOf(sel[k]) < 0) {
      var mine = list.filter(function (t) { return winOf(t) === w; });
      sel[k] = mine.filter(function (t) { return t.selected === true; })[0] || mine[0] || null;
    }
    return sel[k];
  }
  function isHidden(b, t) {
    var mini = isObj(fx.minimised) && arr(fx.minimised[b.key]).indexOf(winOf(t)) >= 0;
    return mini || selOf(b, winOf(t)) !== t;
  }
  function urlOf(t) {
    var s = st(t);
    if (s.reloaded && t.reload === 'signin' && s.loading <= 0) return SIGNIN_URL;
    var start = String(t.url || '');
    if (!s.opened) return start;
    var base = start.replace(/[?#].*$/, '').replace(/\/id\/[^/]+\/?$/, '').replace(/\/$/, '');
    if (base.slice(-6) !== '/inbox') base += '/inbox';
    return base + '/id/' + encodeURIComponent(s.opened.ref);
  }
  function note(line) {
    if (!trace) return;
    var old = C.readText(trace) || '';
    C.writeTextAtomic(trace, old + line + '\n');
  }
  return {
    running: function (b) { return arr(fx.running).indexOf(b.key) >= 0; },
    tabs: function (b) {
      if (isObj(fx.list_error) && fx.list_error[b.key]) throw new Error(String(fx.list_error[b.key]));
      return tabsOf(b).map(function (t, i) { return { w: winOf(t), t: i, url: urlOf(t) }; });
    },
    url: function (b, tab) { return urlOf(tabAt(b, tab)); },
    call: function (b, tab, arg) {
      var t = tabAt(b, tab), s = st(t), key = b.key + ' ' + tab.t;
      note(key + ' ' + arg);
      s.calls++;
      var hid = isHidden(b, t), reply = callTab(t, s, hid, arg);
      if (t.close_after && s.calls >= t.close_after) tabsOf(b).splice(tab.t, 1);
      return reply;
    },
    frontmost: function (b) { return 'frontmost' in fx ? fx.frontmost === b.key : true; },
    selected: function (b, tab) {
      var cur = selOf(b, tab.w);
      return { t: tabsOf(b).indexOf(cur), url: cur ? urlOf(cur) : '', id: null };
    },
    select: function (b, tab) {
      var t = tabAt(b, tab);
      note(b.key + ' ' + tab.t + ' select');
      sel[b.key + ' ' + winOf(t)] = t;
    },
    restore: function (b, tab, was) {
      var list = tabsOf(b), t = was.t;
      var mine = function (x) { return x && winOf(x) === tab.w; };
      if (!mine(list[t]) || urlOf(list[t]) !== was.url) {
        t = -1;
        for (var i = 0; i < list.length && t < 0; i++) if (mine(list[i]) && urlOf(list[i]) === was.url) t = i;
      }
      note(b.key + ' ' + tab.t + ' restore ' + t);
      if (t >= 0) sel[b.key + ' ' + tab.w] = list[t];
      return t;
    },
    reload: function (b, tab, url) {
      var t = tabAt(b, tab), s = st(t);
      if (url !== String(t.url || '').replace(/#.*$/, '')) throw new Error('reload to another address');
      note(b.key + ' ' + tab.t + ' reload');
      s.reloaded = true;
      s.loading = typeof t.load_polls === 'number' ? t.load_polls : 2;
      s.top = 0;
    },
    restoreView: function (b, tab, url) {
      var t = tabAt(b, tab);
      if (url !== t.url) throw new Error('restore to another address');
      var s = st(t);
      note(b.key + ' ' + tab.t + ' restore-view');
      s.opened = null;
      s.top = 0;
    },
    wait: function () { sleep(fx.wait_ms || 0); },
    poll: function () { sleep(fx.wait_ms || 0); },
    budget: typeof fx.budget_ms === 'number' ? fx.budget_ms : BUDGET_MS,
    reloadWait: typeof fx.reload_wait_ms === 'number' ? fx.reload_wait_ms : RELOAD_WAIT_MS,
    bodyBudget: typeof fx.body_budget_ms === 'number' ? fx.body_budget_ms : BODY_BUDGET_MS
  };
  // The fake page's answer to one call of the page script.
  function callTab(t, s, hid, arg) {
    var comp = t.compose === true;
    function fixed(page) {
      return JSON.stringify({ v: 1, page: page, rows: [], top: 0, height: 0, view: 0, after: null, hidden: hid, compose: comp });
    }
    if (t.sleep_ms) sleep(t.sleep_ms);
    if (t.throw) throw new Error(String(t.throw));
    if (t.raw !== undefined) return t.raw;
    if (s.reloaded) {
      // Outlook's loading screen has no list; a reloaded tab that is hidden, or one that "never" comes back,
      // stays like that.
      if (s.loading > 0) { s.loading--; return fixed('not_inbox'); }
      if (hid || t.reload === 'never') return fixed('not_inbox');
    } else if (t.page && t.page !== 'ok') return fixed(t.page);
    var rows = arr(s.reloaded && t.rows_after_reload ? t.rows_after_reload : t.rows), px = t.row_px || 40, vis = t.view_rows || 10;
    var height = rows.length * px, view = vis * px;
    var top = s.top;
    var first = Math.floor(top / px), last = Math.ceil((top + view) / px);
    var reply = { v: 1, page: 'ok', rows: rows.slice(first, last), top: top, height: height, view: view, after: null, hidden: hid, compose: comp };
    var command = JSON.parse(arg), scrollTo = command;
    if (isObj(command)) {
      reply.inbox_ready = !hid && !comp && !t.modal;
      reply.path_ref = conversationAt(urlOf(t));
      reply.selected_ref = reply.path_ref;
      reply.focused_inbox = t.focused_inbox === true;
      reply.visible_refs = reply.rows.map(function (row) { return row.ref; });
      reply.total_rows = t.total_rows || rows.length;
      scrollTo = null;
      var row = reply.rows.filter(function (row) { return row.ref === command.ref; })[0];
      if (command.action === 'inspect') scrollTo = command.scrollTo;
      if (command.action === 'open') {
        reply.before = arr(s.opened && s.opened.messages).map(function (m) { return m.ref; });
        reply.message_state = reply.inbox_ready && row ? 'opened' : 'missing';
        if (reply.message_state === 'opened' && !row.ignores_open) s.opened = row;
      }
      if (command.action === 'message') {
        reply.unread_changed = !!row && row.read_on_open === true;
        reply.messages = s.opened === row && row ? arr(row.messages).map(function (m) {
          return Object.assign({}, m, { conversation_ref: row.ref });
        }) : [];
        reply.message_state = reply.messages.length ? 'ok' : 'pending';
        reply.messages_complete = reply.messages.length > 0 && row.messages_complete !== false;
      }
    }
    if (typeof scrollTo === 'number') {
      var to = Math.max(0, Math.min(scrollTo, Math.max(0, height - view)));
      s.top = to;
      reply.after = to;
    }
    return JSON.stringify(reply);
  }
}

// ---------- read ----------

function cmdRead(home, now, appState, full) {
  if (!C.parseISO(now)) { C.stderr('owa.js: NOW is not an ISO date-time\n'); return 2; }
  var H = C.home(home);
  var P = C.paths(H);
  var app = appState && appState !== 'ok' && C.OLK_STATES.indexOf(appState) >= 0 ? appState : null;
  var res = { state: 'error', route: 'web', app_state: app, browser: null, host: null, read_at: now,
              selected: false, refreshed: false, mails: [] };
  var opts = null;
  if (full) {
    var reads = C.loadPrefs(H).prefs.max_full_reads;
    opts = { limit: Math.min(C.OUTLOOK_MAX_ROWS, reads), seen: C.readOutlookSeen(H) };
    Object.assign(res, { body_mode: 'full', body_complete: false, body_reason: null, focused_inbox: false,
      messages: [], body_covered: [], body_attempted: [] });
  }
  var fake = C.env('BRIEFING_OWA_FAKE');
  try {
    var out = readInbox(fake ? fakeLayer(fake) : realLayer(), opts);
    res.state = out.state;
    res.browser = out.browser || null;
    res.host = out.host || null;
    res.selected = out.selected === true;
    res.refreshed = out.refreshed === true;
    res.mails = out.state === 'ok' ? out.mails : [];
    if (full && out.state === 'ok') {
      res.body_complete = out.body_complete === true;
      res.body_reason = out.body_reason || null;
      res.focused_inbox = out.focused_inbox === true;
      res.messages = arr(out.messages);
      res.body_covered = arr(out.body_covered);
      res.body_attempted = arr(out.body_attempted);
    }
  } catch (e) {
    res.state = 'error';
    res.mails = [];
  }
  // Section 25: neither route is ok. The browser's state is reported, except that an Outlook app that runs but
  // gives no inbox to scripts (New Outlook) says more than "no browser" or "no Outlook tab".
  if (app === 'app_scripting_off' && (res.state === 'browser_closed' || res.state === 'no_tab')) {
    res.state = 'app_scripting_off';
    res.route = 'app';
  }
  C.mkdirp(P.work);
  C.writeJSONAtomic(P.outlook, res);
  return 0;
}

function readInbox(layer, opts) {
  var browsers = opts ? [BROWSERS[1], BROWSERS[0]] : BROWSERS;
  var running = browsers.filter(function (b) { return layer.running(b); });
  if (!running.length) return { state: 'browser_closed' };
  var signIn = null, failed = false;
  for (var i = 0; i < running.length; i++) {
    var b = running[i], tabs;
    try { tabs = layer.tabs(b); } catch (e) {
      if (JS_OFF.test(String(e && e.message))) return { state: 'js_off', browser: b.key };
      failed = true;
      continue;
    }
    if (opts && b.key === 'chrome') {
      var outlook = tabs.filter(function (tab) { return isOutlook(tab.url); });
      var inbox = outlook.filter(function (tab) { return bareInbox(tab.url); })[0] ||
                  outlook.filter(function (tab) { return conversationAt(tab.url); })[0];
      if (inbox) return readTab(layer, b, inbox, opts);
    }
    for (var j = 0; j < tabs.length; j++) {
      if (isOutlook(tabs[j].url)) return readTab(layer, b, tabs[j], opts);
      if (!signIn && isOutlookSignIn(tabs[j].url)) signIn = b.key;
    }
  }
  if (signIn) return { state: 'signed_out', browser: signIn };
  return { state: failed ? 'error' : 'no_tab' };
}

function readTab(layer, b, tab, opts) {
  var host = hostOf(tab.url);
  var did = { selected: false, refreshed: false };
  var full = opts && b.key === 'chrome';
  function done(state, mails) {
    return { state: state, browser: b.key, host: host, mails: mails || [], selected: did.selected, refreshed: did.refreshed };
  }
  // A page answer that is not ok, as a reader state.
  function notOk(r) { return r.page !== 'ok' && PAGE_STATES.indexOf(r.page) >= 0 ? r.page : 'error'; }

  // One call of the fixed page script. ask() takes the tab as it is; call() first checks that the tab is still
  // on the same Outlook host.
  function ask(arg) {
    var text = layer.call(b, tab, arg);
    if (typeof text !== 'string') throw new Error('no answer');
    var r = JSON.parse(text);
    if (!isObj(r) || typeof r.page !== 'string') throw new Error('bad answer');
    r.top = num(r.top); r.height = num(r.height); r.view = num(r.view);
    r.after = typeof r.after === 'number' && isFinite(r.after) ? r.after : null;
    r.rows = arr(r.rows);
    r.hidden = r.hidden === true;
    r.compose = r.compose !== false;   // when the page can't tell, a mail may be being written
    return r;
  }
  function call(arg) {
    if (hostOf(layer.url(b, tab)) !== host) throw new Error('tab_moved');
    return ask(typeof arg === 'string' ? arg : JSON.stringify(arg));
  }
  // Section 26: the browser is the app he is using. When that can't be told, it counts as yes (hands off).
  function frontmost() {
    try { return layer.frontmost(b) !== false; } catch (e) { return true; }
  }
  // After the reader selected the tab: is it shown now? (A minimised window stays hidden.)
  function untilShown() {
    var s = null;
    for (var i = 0; i < VISIBLE_LOOKS && (!s || s.hidden); i++) { layer.wait(); s = call('null'); }
    return s;
  }
  // Reloads the tab once and waits (at most reloadWait) until the inbox list is back: first the page from before
  // the reload must go, then the list must be there with rows (or stay empty for a few looks). The answer is the
  // first page answer with the list, signed_out, or error when the list did not come back in time.
  function reloadAndWait() {
    var u = layer.url(b, tab);
    if (hostOf(u) !== host) throw new Error('tab_moved');
    layer.reload(b, tab, u.replace(/#.*$/, ''));
    did.refreshed = true;
    var end = Date.now() + layer.reloadWait, gone = false, looks = 0, signin = 0, empty = 0;
    while (Date.now() < end && looks < MAX_LOOKS) {
      layer.poll();
      looks++;
      var now = layer.url(b, tab);                // throws when the tab is gone
      var h = hostOf(now);
      if (h && SIGNIN_HOSTS.indexOf(h) >= 0) {
        gone = true;
        if (++signin >= SIGNIN_LOOKS) return { page: 'signed_out' };
        continue;
      }
      signin = 0;
      if (!now) { gone = true; continue; }        // no address yet while it loads
      if (h !== host) throw new Error('tab_moved');
      var s;
      try { s = ask('null'); } catch (e) { gone = true; continue; }   // the page is between documents
      if (s.page === 'signed_out') return s;
      if (s.page !== 'ok') { gone = true; empty = 0; continue; }
      if (!gone && looks < GONE_LOOKS) continue;  // still the page from before the reload
      if (!s.rows.length && ++empty < EMPTY_LOOKS) continue;
      return s;
    }
    return { page: 'error' };
  }

  var r;
  try {
    r = call('null');
  } catch (e) {
    if (JS_OFF.test(String(e && e.message))) return done('js_off');
    return done('error');
  }
  // A reload can't help a sign-in page, a page Outlook changed, or another folder.
  if (r.page === 'signed_out' || r.page === 'layout_changed') return done(r.page);
  if (r.page === 'not_inbox' && !isInboxPath(tab.url)) return done('not_inbox');

  var was = null;   // the selected tab of the window before the reader selected Outlook's
  var covered = false;   // the Outlook tab is selected but its window is out of view
  try {
    var front = frontmost();
    if (r.hidden) {
      if (front) return done('tab_hidden');                 // he is using the browser: his tabs are not touched
      var cur = layer.selected(b, tab);
      if (cur.t === tab.t && cur.url === tab.url) {
        // Selected already, so the window itself is out of view: minimised, on another desktop, or fully
        // covered (Chrome reports all three as hidden). Seen live 2026-11-15 in Chrome: the inbox list is
        // still drawn and readable then. Read it as it is, with no reload; without a list it is tab_hidden.
        if (r.page !== 'ok') return done('tab_hidden');
        covered = true;
      } else {
      was = cur;
      layer.select(b, tab);
      did.selected = true;
      r = untilShown();
      if (r.hidden) return done('tab_hidden');              // still not shown: a minimised window
      if (r.page === 'signed_out' || r.page === 'layout_changed') return done(r.page);
      front = frontmost();                                  // he may have come back to the browser meanwhile
      }
    }
    if (!covered && !front && !r.compose && (!full || bareInbox(layer.url(b, tab)))) r = reloadAndWait();
    if (r.page !== 'ok') return done(notOk(r));
    var spots = full ? new Map() : null;
    var list = readList(r, spots);
    if (!opts || list.state !== 'ok') return list;
    if (!full) list.body_reason = 'chrome_needed';
    else if (frontmost()) list.body_reason = 'browser_in_use';
    else if (r.compose) list.body_reason = 'compose';
    else readBodies(list, spots);
    return list;
  } catch (e2) {
    return done('error');
  } finally {
    if (was) {
      try {
        if (!full || (!frontmost() && stillSelected())) layer.restore(b, tab, was);
      } catch (e3) { /* the window is gone: nothing to put back */ }
    }
  }

  function stillSelected() {
    var cur = layer.selected(b, tab);
    return tab.id == null ? cur.t === tab.t : cur.id === tab.id;
  }

  // Reads the list from the top: newest mail first, at most 100 rows, 12 scroll steps and the reading budget.
  function readList(r, spots) {
    var t0 = Date.now(), rows = [], refs = {}, refused = 0;
    function add(page) {
      var checked = C.outlookRows(page.rows);
      refused += checked.bad;
      var added = 0;
      checked.rows.forEach(function (m) {
        if (spots) {
          var positions = spots.get(m.ref) || [];
          if (positions.indexOf(page.top) < 0) positions.push(page.top);
          spots.set(m.ref, positions);
        }
        if (rows.length >= C.OUTLOOK_MAX_ROWS || refs[m.ref]) return;
        refs[m.ref] = true;
        rows.push(m);
        added++;
      });
      return added;
    }
    // Start from the top, where the newest mail is.
    if (r.top > 2) {
      call('0');
      layer.wait();
      r = call('null');
      if (r.page !== 'ok') return done(notOk(r));
    }
    add(r);
    var pos = r.top, steps = 0, stale = 0, moved = false;
    while (rows.length < C.OUTLOOK_MAX_ROWS && steps < MAX_STEPS && Date.now() - t0 < layer.budget &&
           pos + r.view < r.height - 2) {
      // Reads the rows drawn at `pos`, then scrolls one screen on (with some overlap).
      var s = call(String(Math.round(pos + Math.max(40, r.view * 0.8))));
      if (s.page !== 'ok') return done(notOk(s));
      stale = add(s) || !steps ? 0 : stale + 1;
      if (s.after === null || s.after <= pos) break;
      pos = s.after; r = s; steps++; moved = true;
      if (stale >= STALE_READS) break;
      layer.wait();
    }
    // Reads the last screen and puts the list back at the top.
    var last = call('0');
    if (moved && last.page === 'ok') add(last);
    // Rows were there, but none of them could be used: the page is not what the reader knows.
    if (!rows.length && refused) return done('layout_changed');
    return done('ok', rows);
  }

  // Revisit the rows just discovered, reading new conversations before retrying partial ones. The fixed
  // page script verifies the selection, conversation and messages. It never follows email content.
  function readBodies(list, spots) {
    var start = layer.url(b, tab);
    var initialRef = conversationAt(start);
    var end = Date.now() + layer.bodyBudget;
    var raw = [], covered = [], attempted = [], checked = new Map();
    var selection = null, pending = null;
    var state = call({ action: 'inspect', scrollTo: null });
    var unreadChanged = false, missing = false, limited = false;
    list.focused_inbox = state.focused_inbox === true;
    if (state.page !== 'ok' || !state.inbox_ready || (!initialRef && !bareInbox(start)) ||
        (state.path_ref || null) !== initialRef || (state.selected_ref || null) !== initialRef) {
      list.body_reason = 'inbox_view';
      return;
    }
    if (initialRef) {
      selection = list.mails.filter(function (row) { return row.ref === initialRef; })[0];
      if (!selection) {
        list.body_reason = 'inbox_view';
        return;
      }
      checked.set(selection.ref, selection.unread);
    }
    var candidates = list.mails.filter(function (row) { return C.outlookNeedsBody(row, opts.seen); });
    var fresh = candidates.filter(function (row) { return !C.outlookBodyAttempted(row, opts.seen); });
    var retries = candidates.filter(function (row) { return C.outlookBodyAttempted(row, opts.seen); });
    var queue = fresh.concat(retries);
    var stop = null;

    function checkUnread(reply) {
      if (reply.unread_changed === true) unreadChanged = true;
      C.outlookRows(reply.rows).rows.forEach(function (m) {
        if (checked.has(m.ref) && checked.get(m.ref) !== m.unread) unreadChanged = true;
      });
      if (unreadChanged) stop = 'unread_changed';
      return !unreadChanged;
    }

    function safeToAct(reply) {
      if (frontmost()) stop = 'browser_in_use';
      else if (reply.compose) stop = 'compose';
      else if (reply.hidden || !stillSelected()) stop = 'inbox_view';
      else if (reply.page !== 'ok' || !reply.inbox_ready) stop = 'pane_unavailable';
      return stop === null;
    }

    function safeToWait(reply, expected) {
      if (frontmost()) stop = 'browser_in_use';
      else if (reply.compose) stop = 'compose';
      else if (reply.hidden || !stillSelected() ||
               (reply.path_ref && reply.path_ref !== expected && (!selection || reply.path_ref !== selection.ref))) stop = 'inbox_view';
      return stop === null;
    }

    function findRow(row) {
      if (arr(state.visible_refs).indexOf(row.ref) >= 0) return true;
      var positions = spots.get(row.ref) || [];
      for (var j = 0; j < positions.length && Date.now() < end; j++) {
        if (!safeToAct(state)) return false;
        call({ action: 'inspect', scrollTo: positions[j] });
        layer.wait();
        state = call({ action: 'inspect', scrollTo: null });
        if (!checkUnread(state)) return false;
        if (arr(state.visible_refs).indexOf(row.ref) >= 0) return true;
      }
      return false;
    }

    try {
      for (var i = 0; i < queue.length; i++) {
        if (attempted.length >= opts.limit || raw.length >= opts.limit || Date.now() >= end) { limited = true; break; }
        if (!safeToAct(state) || !checkUnread(state)) break;
        var row = queue[i];
        if (!findRow(row)) {
          if (stop) break;
          missing = true;
          continue;
        }
        if (!safeToAct(state)) break;
        var open = call({ action: 'open', ref: row.ref, unread: row.unread,
          selectedRef: selection ? selection.ref : null, selectedUnread: selection ? selection.unread : null, allowUnread: true });
        if (!checkUnread(open)) break;
        if (open.message_state !== 'opened') { missing = true; continue; }
        attempted.push(row.ref);
        checked.set(row.ref, row.unread);
        pending = row;
        var match = null;
        for (var k = 0; k < BODY_LOOKS && Date.now() < end && !stop; k++) {
          layer.wait();
          if (frontmost()) { stop = 'browser_in_use'; break; }
          var reply = call({ action: 'message', ref: row.ref, unread: row.unread, before: arr(open.before) });
          if (!checkUnread(reply) || !safeToWait(reply, row.ref)) break;
          if (reply.path_ref === row.ref) selection = row;
          if (reply.message_state === 'ok' && reply.path_ref === row.ref) {
            match = reply;
            if (reply.messages_complete) break;
          }
        }
        if (stop) break;
        if (!match) {
          missing = true;
        } else {
          var url = layer.url(b, tab).replace(/[?#].*$/, '');
          var bodies = arr(match.messages).filter(function (m) { return isObj(m) && m.conversation_ref === row.ref; });
          bodies.forEach(function (m) { m.link = conversationAt(url) === row.ref ? url : null; });
          var left = opts.limit - raw.length;
          raw = raw.concat(bodies.slice(0, left));
          if (bodies.length > left) limited = true;
          else if (match.messages_complete && bodies.length > 0) covered.push(row.ref);
          else missing = true;
        }
        state = call({ action: 'inspect', scrollTo: null });
      }
      if (state.total_rows > list.mails.length) limited = true;
    } catch (e) {
      missing = true; // a changing or closed tab keeps the verified rows already read
    } finally {
      if (pending && !frontmost()) {
        try {
          var active = layer.url(b, tab), current = conversationAt(active);
          if (hostOf(active) === host && current && current !== initialRef && stillSelected() &&
              (current === pending.ref || (selection && current === selection.ref))) {
            var last = call({ action: 'inspect', scrollTo: null });
            checkUnread(last);
            if (!last.hidden && !last.compose && !frontmost() && stillSelected() &&
                layer.url(b, tab) === active) {
              layer.restoreView(b, tab, start);
              layer.wait();
              if (!frontmost() && stillSelected()) checkUnread(call('null'));
            }
          }
        } catch (e2) { /* a closed or changed tab has no selection to restore */ }
      }
    }

    // Recheck all body refs, ownership of their links and text limits before handing them to prep.
    var messages = unreadChanged ? [] : C.outlookWebBodies(raw, list.mails, host);
    var contained = new Set(messages.filter(function (m) { return !m.truncated; }).map(function (m) { return m.conversation_ref; }));
    messages.forEach(function (m) { if (m.truncated) contained.delete(m.conversation_ref); });
    if (messages.length < raw.length || messages.some(function (m) { return m.truncated; })) limited = true;
    list.messages = messages;
    list.body_covered = covered.filter(function (ref) { return contained.has(ref); });
    list.body_attempted = attempted;
    list.body_reason = stop || (limited ? 'limit' : (missing ? 'pane_unavailable' : null));
    list.body_complete = !list.body_reason && !list.focused_inbox && list.body_covered.length === candidates.length;
  }
}

function num(v) { return typeof v === 'number' && isFinite(v) && v >= 0 ? v : 0; }
