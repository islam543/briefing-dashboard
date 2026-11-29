/* Briefing dashboard.
   Reads window.BRIEFING (docs/contract.md section 7) and renders the page.
   Security rules (contract sections 10 and 14):
   - every string from the data goes in with textContent, never innerHTML;
   - links only when they start with https://, opened with noopener noreferrer;
   - briefingdash:// links only for valid skill or source actions, the refresh command, and form edits.
     Each carries the page token. The edit and refresh buttons need that token.
   - compose links for access requests (contract section 19) are built here from an address that passed the
     email check: https://mail.google.com/mail/?view=cm, https://outlook.office.com/mail/deeplink/compose and
     mailto:, every value through encodeURIComponent.
   - reply drafts (contract section 28) are plain text: shown with textContent, copied to the clipboard, never
     sent or opened in a mail app. "Copy draft" (section 32) copies it and needs no token. His answers and edits go out only through the change channel
     (draft_request, edit_item reply_draft_body, forget_fact), which needs the page token.
   No fetch, no server, no framework: works from file:// in Safari and Chrome. */
(function () {
  'use strict';

  var MINUTE = 60000;
  var HOUR = 60 * MINUTE;
  var DAY = 24 * HOUR;
  var RELOAD_MS = 5 * MINUTE;
  var REVISING_RELOAD_MS = 15000;
  var DRAFTING_RELOAD_MS = 15000;
  var SETUP_RELOAD_MS = MINUTE;
  var CONFIRM_RELOAD_MS = 8000;
  var EDIT_POLL_MS = 3000;
  var EDIT_WAIT_MS = 2 * MINUTE;
  var REFRESH_WAIT_MS = 20 * MINUTE;
  var CHANGE_URL_MAX = 16000;

  // Next to the page: Safari blocks file:// loads from a parent folder (../data/).
  var DEFAULT_DATA = 'data.js';
  var DATA_PATH_RE = /^[A-Za-z0-9_./-]+\.js$/;
  var NOW_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,3})?)?(Z|[+-]\d{2}:\d{2})$/;
  var PROPOSAL_ID_RE = /^s_[a-z0-9]+$/;
  var TOKEN_RE = /^[0-9a-f]{64}$/;
  var EDIT_ID_RE = /^[a-z0-9_]{2,64}$/;
  var PAGE_DEPTH = 2; // app/dashboard/ is two folders below the repo root

  var CAP_NEEDS = 7;
  var CAP_DATED = 15;
  var CAP_UNDATED = 5;
  var CAP_EMAILS = 10;
  var CAP_DECISIONS = 8;
  var CAP_ACCESS = 10;
  var CAP_OUTCOMES = 4;
  var MAX_FINDINGS = 5;

  var DAYS_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  var DAYS_LONG = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
  var MONTHS_SHORT = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  var MONTHS_LONG = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August',
    'September', 'October', 'November', 'December'];

  var SOURCE_ORDER = ['gmail', 'google_calendar', 'outlook_mail', 'outlook_calendar', 'slack'];
  var SOURCE_NAMES = {
    gmail: 'Gmail',
    google_calendar: 'Google Calendar',
    outlook_mail: 'Outlook mail',
    outlook_calendar: 'Outlook calendar',
    teams: 'Teams',
    slack: 'Slack'
  };
  var CALENDAR_SOURCES = { google_calendar: true, outlook_calendar: true };
  var SOURCE_STATES = {
    ok: { text: 'OK', icon: 'ok', tone: 'ok' },
    not_connected: { text: 'Not connected', icon: 'off', tone: 'neutral' },
    error: { text: 'Error', icon: 'error', tone: 'critical' },
    unknown: { text: 'Unknown', icon: 'unknown', tone: 'neutral' },
    off: { text: 'Off', icon: 'paused', tone: 'off' }
  };
  var NOTICE_LEVELS = {
    info: { icon: 'info', label: 'Note', tone: 'info' },
    warning: { icon: 'warning', label: 'Warning', tone: 'warning' },
    error: { icon: 'error', label: 'Problem', tone: 'critical' }
  };
  var IMPORTANCE_RANK = { high: 0, medium: 1, low: 2 };

  var SCROLL_KEY = 'briefing.scroll';
  var OPEN_KEY = 'briefing.openSkills';
  var CLOSED_KEY = 'briefing.closedBlocks'; // drafts and messages he closed (contract section 32)
  var SHOWN_KEY = 'briefing.shownAll';      // lists where he chose "Show N more"
  var CLOSED_MAX = 100;
  var PENDING_KEY = 'briefing.pendingEdit';
  var REFRESH_KEY = 'briefing.pendingRefresh';

  var reloadTimer = null;
  var WIDE = window.matchMedia('(min-width: 1100px)'); // same width as the .columns rule in style.css
  var TABLE = window.matchMedia('(min-width: 1000px)'); // "Needs you" as a table (contract section 32)
  var lastData = null;
  var token = '';          // page token from the data; empty means no edit buttons
  var editSeq = 0;         // data.edit_seq of the data on screen
  var editWaiting = false; // a change was sent and the Helper has not confirmed it yet
  var editTimedOut = false;
  var refreshWaiting = false;
  var settings = { prefs: {}, defaults: {} }; // data.settings (section 17)
  var facts = [];          // details he gave for drafts before (section 28), most recently used first
  var fieldCounter = 0;
  var widthWatched = false;
  var params = readParams();
  var NOW = params.now !== null ? new Date(params.now) : new Date();

  start();

  /* ---------- start-up ---------- */

  function start() {
    byId('today').textContent = longDate(NOW);
    watchScroll();
    loadData(params.dataPath, function (found) {
      var data = window.BRIEFING;
      if (!found) {
        renderSetup();
        scheduleReload(SETUP_RELOAD_MS);
        return;
      }
      if (!isPlainObject(data)) {
        renderUnreadable();
        scheduleReload(RELOAD_MS);
        return;
      }
      try {
        render(data);
      } catch (err) {
        console.error('Briefing: could not render the data.', err);
        renderUnreadable();
      }
      restoreScroll();
      scheduleReload(editWaiting ? EDIT_POLL_MS :
        (refreshWaiting ? CONFIRM_RELOAD_MS :
          (hasRevising(data) ? REVISING_RELOAD_MS : (hasDrafting(data) ? DRAFTING_RELOAD_MS : RELOAD_MS))));
    });
  }

  function readParams() {
    var out = { dataPath: DEFAULT_DATA, now: null };
    var search;
    try {
      search = new URLSearchParams(window.location.search);
    } catch (e) {
      return out;
    }
    var data = search.get('data');
    if (data !== null) {
      if (isSafeDataPath(data)) out.dataPath = data;
      else console.warn('Briefing: ignored ?data= because it is not an allowed path.');
    }
    var now = search.get('now');
    if (now !== null) {
      now = now.replace(/ /g, '+'); // an unencoded "+" in the query string arrives as a space
      var t = NOW_RE.test(now) ? Date.parse(now) : NaN;
      if (!isNaN(t)) out.now = t;
      else console.warn('Briefing: ignored ?now= because it is not an ISO date-time with an offset.');
    }
    return out;
  }

  // Contract section 10: ^[A-Za-z0-9_./-]+\.js$, no ":", and ".." may not climb above the repo root.
  function isSafeDataPath(p) {
    if (!DATA_PATH_RE.test(p) || p.charAt(0) === '/') return false;
    var depth = PAGE_DEPTH;
    var parts = p.split('/');
    for (var i = 0; i < parts.length; i++) {
      var seg = parts[i];
      if (seg === '') return false;
      if (seg === '.') continue;
      if (seg === '..') {
        depth -= 1;
        if (depth < 0) return false;
        continue;
      }
      if (/^\.+$/.test(seg)) return false;
      depth += 1;
    }
    return true;
  }

  // A plain <script> tag: the only way to read a local file from file:// without a server.
  function loadData(path, done) {
    var s = document.createElement('script');
    s.src = path;
    s.onload = function () { done(true); };
    s.onerror = function () { done(false); };
    document.body.appendChild(s);
  }

  function scheduleReload(ms) {
    if (reloadTimer) clearTimeout(reloadTimer);
    reloadTimer = setTimeout(function () {
      // Never reload under an open edit form: the text he typed would be lost.
      if (document.querySelector('dialog[open]')) {
        scheduleReload(ms);
        return;
      }
      saveScroll();
      window.location.reload();
    }, ms);
  }

  /* Page memory (contract section 32): a reload changes only the data, never what he opened, closed,
     expanded or scrolled to. The page reloads itself (timers above) and the Dock app reloads it too
     (Cmd+R, reloadFromOrigin when data.js changed, a fresh load after WebKit restarts the page process).
     Checked in the Dock app's WebKit from file://: sessionStorage survives all of those, window.name does
     not. The scroll position is saved while he scrolls, so every kind of reload can put it back. When
     storage is off, a copy in memory keeps the choices for this page view only. */
  var memory = {};

  function storeGet(key) {
    try {
      var v = sessionStorage.getItem(key);
      if (v !== null) return v;
    } catch (e) { /* storage off */ }
    return Object.prototype.hasOwnProperty.call(memory, key) ? memory[key] : null;
  }

  function storeSet(key, value) {
    memory[key] = value;
    try { sessionStorage.setItem(key, value); } catch (e) { /* storage off: memory only */ }
  }

  function scrollPage() {
    return window.location.pathname + window.location.search;
  }

  function saveScroll() {
    storeSet(SCROLL_KEY, JSON.stringify({ page: scrollPage(), y: Math.round(window.scrollY || 0) }));
  }

  function restoreScroll() {
    var v = null;
    try { v = JSON.parse(storeGet(SCROLL_KEY) || 'null'); } catch (e) { v = null; }
    if (isPlainObject(v) && v.page === scrollPage() && typeof v.y === 'number' && isFinite(v.y) && v.y > 0) {
      window.scrollTo(0, v.y);
    }
  }

  function watchScroll() {
    var waiting = false;
    window.addEventListener('scroll', function () {
      if (waiting) return;
      waiting = true;
      window.setTimeout(function () { waiting = false; saveScroll(); }, 150);
    }, { passive: true });
    window.addEventListener('pagehide', saveScroll);
  }

  function hasRevising(data) {
    var skills = obj(data.skills);
    // Fast reload only while an update is fresh; a stuck one is reset by the next refresh.
    return arr(skills.proposals).some(function (p) {
      p = obj(p);
      if (p.state !== 'revising') return false;
      var t = Date.parse(p.updated_at);
      return !isNaN(t) && NOW.getTime() - t < 30 * 60000;
    });
  }

  // A reply draft being written (section 28): look again every 15 seconds. The data makes a draft that
  // is stuck for 10 minutes "failed"; this guard only stops the fast reload for one that is far older.
  function hasDrafting(data) {
    return arr(data.items).some(function (it) {
      it = obj(it);
      if (!isOpenItem(it) || obj(it.reply_draft).state !== 'drafting') return false;
      var t = Date.parse(obj(it.reply_draft).made_at || it.updated_at);
      return isNaN(t) || NOW.getTime() - t < 30 * 60000;
    });
  }

  /* ---------- page states ---------- */

  function renderSetup() {
    clear(byId('masthead-status'));
    clear(byId('notices'));
    var content = clear(byId('content'));
    var card = el('section', 'card card--setup');
    card.setAttribute('aria-label', 'Setting up');
    card.appendChild(el('p', 'setup-text', 'Setting up. The first update is running. This page refreshes by itself.'));
    content.appendChild(card);
    byId('data-time').textContent = '';
  }

  function renderUnreadable() {
    clear(byId('masthead-status'));
    clear(byId('content'));
    var notices = clear(byId('notices'));
    notices.appendChild(notice('error',
      'The page data could not be read. It is written again at the next update, and this page refreshes by itself.'));
    byId('data-time').textContent = '';
  }

  function render(data) {
    var status = obj(data.status);
    token = typeof data.page_token === 'string' && TOKEN_RE.test(data.page_token) ? data.page_token : '';
    editSeq = typeof data.edit_seq === 'number' && isFinite(data.edit_seq) ? data.edit_seq : 0;
    settings = readSettings(data);
    facts = readFacts(data);
    checkPending();
    var model = buildModel(data, NOW);

    renderMasthead(status);
    renderNotices(status);
    renderEditStatus();

    var content = clear(byId('content'));
    content.appendChild(renderNeeds(model));

    // Everything else, in page order; a card with nothing to show is left out (contract section 21).
    var cards = [
      renderTasks(model),
      renderAccess(model),
      renderEmails(model),
      renderOutcomes(model),
      renderDecisions(model),
      renderFindings(model)
    ].filter(Boolean);
    var columns = el('div', 'columns');
    var leftCol = el('div', 'col');
    var rightCol = el('div', 'col');
    columns.appendChild(leftCol);
    columns.appendChild(rightCol);
    content.appendChild(columns);
    fillColumns(leftCol, rightCol, cards);
    var skills = renderSkills(model);
    if (skills) content.appendChild(skills);
    watchWidth(data);

    var generated = parseIso(data.generated_at);
    byId('data-time').textContent = generated
      ? 'Data saved ' + longDate(generated) + ' at ' + hhmm(generated) + '.'
      : '';
  }

  // Two columns: each card, in page order, goes under whichever column is shorter so neither ends
  // in a tall empty gap. One column (narrow window): the page order, top to bottom.
  function fillColumns(leftCol, rightCol, cards) {
    cards.forEach(function (card) {
      if (!WIDE.matches) leftCol.appendChild(card);
      else (leftCol.offsetHeight <= rightCol.offsetHeight ? leftCol : rightCol).appendChild(card);
    });
  }

  // Re-balance when the window crosses the two-column width.
  function watchWidth(data) {
    lastData = data;
    if (widthWatched) return;
    widthWatched = true;
    var onChange = function () {
      try { render(lastData); } catch (err) { console.error('Briefing: could not render the data.', err); }
    };
    [WIDE, TABLE].forEach(function (mq) {
      if (mq.addEventListener) mq.addEventListener('change', onChange);
      else if (mq.addListener) mq.addListener(onChange);
    });
  }

  /* ---------- model ---------- */

  // Needs you, most urgent first (contract section 21). Lower tier first.
  var TIER_OVERDUE = 0;   // overdue
  var TIER_SOON = 1;      // due today or tomorrow
  var TIER_WAITING = 2;   // access requests not sent and messages waiting for his reply, oldest first
  var TIER_DATED = 3;     // other dated deadlines and tasks, by due date
  var TIER_UNDATED = 4;   // deadlines and tasks with no date
  var TIER_UNCLEAR = 5;   // access requests with an unclear reply

  function buildModel(data, now) {
    var all = arr(data.items).map(obj);
    var items = all.filter(isOpenItem);
    var needs = [];
    var tasks = [];

    // A deadline or to do is his when the owner is "You" (any case) or nobody, or when it waits for
    // his reply. Dated ones keep their date order; the rest go by the tiers above. The label names
    // the action: "Reply" whenever it waits for his reply, "Deadline" for a dated deadline, else "To do".
    items.forEach(function (it) {
      if (it.kind !== 'deadline' && it.kind !== 'action_item') return;
      var due = deadlineInfo(it, now);
      var reply = it.needs_reply === true;
      var d = { item: it, due: due, row: 'task' };
      if (!isMine(it) && !reply) {
        tasks.push(d);
        return;
      }
      d.type = reply ? 'Reply' : (it.kind === 'deadline' && due ? 'Deadline' : 'To do');
      if (due) d.tier = due.overdue ? TIER_OVERDUE : (due.diff <= 1 ? TIER_SOON : TIER_DATED);
      else d.tier = reply ? TIER_WAITING : TIER_UNDATED;
      needs.push(d);
    });

    // An email, Slack message or decision that waits for his reply is his to act on.
    var emails = [];
    items.forEach(function (it) {
      if (it.kind !== 'important_email' && it.kind !== 'decision') return;
      if (it.needs_reply === true) {
        needs.push({ item: it, row: it.kind === 'decision' ? 'decision' : 'email', type: 'Reply', tier: TIER_WAITING });
      } else if (it.kind === 'important_email') {
        emails.push(it);
      }
    });
    emails.sort(function (a, b) {
      return (importanceRank(a) - importanceRank(b)) || (receivedMs(b) - receivedMs(a));
    });

    // Not sent yet, or answered with an unclear reply: his to act on. Sent and waiting, accepted,
    // declined or marked done: the "Access requests sent" card. An accepted or declined request is
    // done, and stays until it expires (2 days), so he sees the answer.
    var accessSent = [];
    all.forEach(function (it) {
      if (it.kind !== 'access_request' || it.status === 'cancelled' || it.status === 'removed') return;
      var answer = str(it.answer);
      if (it.status !== 'done' && answer === 'answered') {
        needs.push({ item: it, row: 'access', type: 'Access request', tier: TIER_UNCLEAR });
      } else if (it.status !== 'done' && !answer && !parseIso(it.sent_at)) {
        needs.push({ item: it, row: 'access', type: 'Access request', tier: TIER_WAITING });
      } else {
        accessSent.push(it);
      }
    });

    needs.sort(function (a, b) {
      if (a.tier !== b.tier) return a.tier - b.tier;
      if (a.due && b.due) {
        return (a.due.sortKey - b.due.sortKey) || (importanceRank(a.item) - importanceRank(b.item));
      }
      if (a.tier === TIER_UNDATED) {
        return (importanceRank(a.item) - importanceRank(b.item)) || (receivedMs(b.item) - receivedMs(a.item));
      }
      return oldestFirst(a.item) - oldestFirst(b.item);
    });

    var dated = tasks.filter(function (d) { return d.due; }).sort(function (a, b) {
      return (a.due.sortKey - b.due.sortKey) || (importanceRank(a.item) - importanceRank(b.item));
    });
    var undated = tasks.filter(function (d) { return !d.due; }).sort(function (a, b) {
      return (importanceRank(a.item) - importanceRank(b.item)) || (receivedMs(b.item) - receivedMs(a.item));
    });

    // A decision waiting for his reply is in Needs you, not here.
    var decisions = items.filter(function (it) {
      if (it.kind !== 'decision' || it.needs_reply === true) return false;
      var r = parseIso(it.received_at);
      return !r || now - r <= 30 * DAY;
    }).sort(function (a, b) { return receivedMs(b) - receivedMs(a); });

    var outcomes = arr(data.meeting_outcomes).map(obj).sort(function (a, b) {
      return dateMs(b.meeting_start) - dateMs(a.meeting_start);
    });

    var findings = arr(data.findings).map(obj).sort(function (a, b) {
      return (importanceRank(a) - importanceRank(b)) || (dateMs(b.updated_at) - dateMs(a.updated_at));
    }).slice(0, MAX_FINDINGS);

    var skills = obj(data.skills);
    var proposals = arr(skills.proposals).map(obj);

    return {
      now: now,
      needs: needs,
      dated: dated,
      undated: undated,
      emails: emails,
      accessSent: sortAccess(accessSent),
      decisions: decisions,
      outcomes: outcomes,
      findings: findings,
      suggestions: proposals.filter(function (p) {
        return p.state === 'pending' || p.state === 'revising';
      }).sort(function (a, b) { return dateMs(b.proposed_at) - dateMs(a.proposed_at); }),
      accepted: proposals.filter(function (p) { return p.state === 'accepted'; }).sort(function (a, b) {
        return dateMs(b.accepted_at) - dateMs(a.accepted_at);
      })
    };
  }

  function isOpenItem(it) {
    return it.status !== 'done' && it.status !== 'cancelled' && it.status !== 'removed';
  }

  function isYou(owner) {
    return owner.toLowerCase() === 'you';
  }

  function isMine(it) {
    var owner = str(it.owner);
    return !owner || isYou(owner);
  }

  // Oldest first; an item with no received time goes last.
  function oldestFirst(it) {
    var t = receivedMs(it);
    return t === -Infinity ? Infinity : t;
  }

  // Days left are counted from the viewer's local date, every render (contract section 10).
  function deadlineInfo(it, now) {
    var ymd = parseYmd(it.due_date);
    if (!ymd) return null;
    var today = localDayNumber(now);
    var due = ymdDayNumber(ymd);
    var diff = due - today;
    var time = validTime(it.due_time);
    var nowMinutes = now.getHours() * 60 + now.getMinutes();
    var label;
    var short = null; // under the "Due" column header (contract section 32): "Today", "Tomorrow"
    var overdue = false;
    if (diff < 0) {
      label = 'Overdue by ' + plural(-diff, 'day', 'days');
      overdue = true;
    } else if (diff === 0) {
      if (time && nowMinutes >= toMinutes(time)) {
        label = 'Overdue since ' + time;
        overdue = true;
      } else {
        label = time ? 'Due today ' + time : 'Due today';
        short = time ? 'Today ' + time : 'Today';
      }
    } else if (diff === 1) {
      label = time ? 'Due tomorrow ' + time : 'Due tomorrow';
      short = time ? 'Tomorrow ' + time : 'Tomorrow';
    } else {
      label = diff + ' days left';
    }
    var level = (overdue || diff <= 2) ? 'critical' : (diff <= 7 ? 'warning' : 'neutral');
    var dateText = ymdShort(ymd) + (diff >= 2 && time ? ', ' + time : '');
    return {
      label: label,
      short: short || label,
      level: level,
      overdue: overdue,
      diff: diff,
      dateText: dateText,
      sortKey: due * 1440 + (time ? toMinutes(time) : 1440)
    };
  }

  /* ---------- masthead and notices ---------- */

  function renderMasthead(status) {
    var box = clear(byId('masthead-status'));
    var last = parseIso(status.last_success_at);
    var parts = [last ? 'Updated ' + whenShort(last, NOW) : 'Not updated yet'];
    var next = nextUpdate(obj(status.schedule).hours, NOW);
    if (next) parts.push('Next update ' + next);
    box.appendChild(el('p', 'status-line num', parts.join(' · ')));
    if (canEdit()) {
      var tools = el('p', 'masthead-tools');
      var progress = el('p', 'status-line refresh-status');
      progress.setAttribute('role', 'status');
      var refresh = smallButton('Refresh now', null, null, function () {
        if (refreshWaiting) return;
        try {
          sessionStorage.setItem(REFRESH_KEY, JSON.stringify({ run: status.last_run_at || null, at: Date.now() }));
        } catch (e) { /* storage off */ }
        refreshWaiting = true;
        showRefreshing(refresh, progress);
        scheduleReload(CONFIRM_RELOAD_MS);
        window.location.href = 'briefingdash://refresh?t=' + token;
      });
      var pending = pendingRefresh(status.last_run_at || null);
      refreshWaiting = pending === 'waiting';
      if (refreshWaiting) showRefreshing(refresh, progress);
      if (pending === 'timeout') progress.textContent = 'The refresh hasn’t reported back. You can try again.';
      tools.appendChild(refresh);
      tools.appendChild(smallButton('Settings', null, 'settings', openSettingsDialog));
      box.appendChild(tools);
      box.appendChild(progress);
    }

    var sources = sourceList(obj(status.sources));
    if (!sources.length) return;
    var chips = el('ul', 'chips');
    chips.setAttribute('aria-label', 'Sources');
    // The hint repeats the focused chip's action for sighted keyboard users (mouse users get the
    // title); screen readers get it from the link text, so it is hidden from them.
    var hint = el('p', 'chip-hint');
    hint.setAttribute('aria-hidden', 'true');
    var waiting = el('p', 'chip-waiting');
    waiting.setAttribute('role', 'status');
    var notes = {};
    var noteOrder = [];
    sources.forEach(function (src) {
      var st = SOURCE_STATES[src.state] || SOURCE_STATES.unknown;
      var li = el('li');
      li.appendChild(sourceChip(src, st, hint, waiting));
      chips.appendChild(li);
      // Error details go in a notice; other details are listed once under the chips.
      if (src.detail && src.state !== 'error') {
        if (!notes[src.detail]) {
          notes[src.detail] = [];
          noteOrder.push(src.detail);
        }
        notes[src.detail].push(src.name);
      }
    });
    box.appendChild(chips);
    box.appendChild(hint);
    box.appendChild(waiting);
    noteOrder.forEach(function (detail) {
      var p = el('p', 'source-note');
      p.appendChild(document.createTextNode(joinNames(notes[detail]) + ': '));
      p.appendChild(dirAuto(el('span', null, detail)));
      box.appendChild(p);
    });
  }

  function pendingRefresh(lastRun) {
    try {
      var request = JSON.parse(sessionStorage.getItem(REFRESH_KEY) || 'null');
      if (!request || typeof request.at !== 'number') return null;
      if (request.run === lastRun && Date.now() - request.at < REFRESH_WAIT_MS) return 'waiting';
      sessionStorage.removeItem(REFRESH_KEY);
      return request.run === lastRun ? 'timeout' : null;
    } catch (e) { return null; }
  }

  function showRefreshing(button, progress) {
    button.disabled = true;
    progress.textContent = 'Refreshing your dashboard…';
  }

  // A switch (contract section 15) for the four known sources; a plain label for anything else.
  function sourceChip(src, st, hint, waiting) {
    var switchable = SOURCE_ORDER.indexOf(src.key) !== -1;
    var chip = el(switchable ? 'a' : 'span', 'chip chip--' + st.tone);
    chip.appendChild(icon(st.icon));
    chip.appendChild(el('span', 'chip-name', src.name));
    chip.appendChild(el('span', 'chip-state', st.text));
    if (!switchable) {
      if (src.detail) chip.title = src.detail;
      return chip;
    }
    var off = src.state === 'off';
    var action = off ? 'Click to read ' + src.name + ' again' : 'Click to stop reading ' + src.name;
    // key is one of SOURCE_ORDER; the token goes first (contract section 16)
    chip.href = 'briefingdash://source?' + tokenParam() + 'name=' + src.key + '&on=' + (off ? '1' : '0');
    chip.title = action;
    // Starts with the visible words, so voice control can say "click Gmail Off".
    chip.setAttribute('aria-label', src.name + ' ' + st.text + '. ' + action);
    chip.addEventListener('focus', function () { if (!waiting.textContent) hint.textContent = action; });
    chip.addEventListener('blur', function () { hint.textContent = ''; });
    chip.addEventListener('click', function () {
      hint.textContent = '';
      waiting.textContent = 'Waiting for your confirmation';
      scheduleReload(CONFIRM_RELOAD_MS);
    });
    return chip;
  }

  function renderNotices(status) {
    var box = clear(byId('notices'));
    var message = str(status.message);
    if (message) box.appendChild(notice(status.message_level, message));

    // Checks on Claude itself: its version changed, or its answer stopped matching the format.
    arr(status.health).forEach(function (h) {
      h = obj(h);
      var text = str(h.text);
      if (text) box.appendChild(notice(h.level, text));
    });

    var stale = staleText(status, NOW);
    if (stale) box.appendChild(notice('warning', stale));

    sourceList(obj(status.sources)).forEach(function (src) {
      if (src.state !== 'error') return;
      var affected = CALENDAR_SOURCES[src.key] ? 'Meeting outcomes may be out of date.'
        : (src.key === 'slack' ? 'Slack mentions may be missing.' : 'Deadlines, emails and decisions may be out of date.');
      var text = src.name + ' could not be read in the last update' +
        (src.detail ? ' (' + src.detail + ')' : '') + '. ' + affected;
      box.appendChild(notice('warning', text));
    });
  }

  function staleText(status, now) {
    var last = parseIso(status.last_success_at);
    if (!last) return null;
    var limit = Number(obj(status.schedule).stale_after_hours);
    if (!(limit > 0)) limit = 3;
    var age = now.getTime() - last.getTime();
    if (age <= limit * HOUR) return null;
    var hours = Math.floor(age / HOUR);
    var agoText = hours < 48 ? plural(hours, 'hour', 'hours') : plural(Math.floor(age / DAY), 'day', 'days');
    return 'Last updated ' + agoText + ' ago. Is the Mac asleep, or is Claude signed out?';
  }

  function sourceList(sources) {
    var keys = SOURCE_ORDER.filter(function (k) { return Object.prototype.hasOwnProperty.call(sources, k); });
    Object.keys(sources).sort().forEach(function (k) {
      if (keys.indexOf(k) === -1) keys.push(k);
    });
    return keys.map(function (k) {
      var s = obj(sources[k]);
      return {
        key: k,
        name: SOURCE_NAMES[k] || humanize(k),
        state: typeof s.state === 'string' && SOURCE_STATES[s.state] ? s.state : 'unknown',
        detail: str(s.detail)
      };
    });
  }

  function nextUpdate(hours, now) {
    var list = arr(hours).filter(function (h) {
      return typeof h === 'number' && h >= 0 && h <= 23 && Math.floor(h) === h;
    }).sort(function (a, b) { return a - b; });
    if (!list.length) return null;
    var nowMinutes = now.getHours() * 60 + now.getMinutes();
    for (var i = 0; i < list.length; i++) {
      if (list[i] * 60 >= nowMinutes) return pad2(list[i]) + ':00';
    }
    return 'tomorrow ' + pad2(list[0]) + ':00';
  }

  function notice(level, text) {
    var lv = NOTICE_LEVELS[level] || NOTICE_LEVELS.info;
    var box = el('div', 'notice notice--' + lv.tone);
    box.appendChild(icon(lv.icon));
    var p = el('p', 'notice-text');
    p.appendChild(el('span', 'visually-hidden', lv.label + ': '));
    p.appendChild(document.createTextNode(text));
    box.appendChild(p);
    return box;
  }

  /* ---------- D1 needs you: the main card (contract section 21) ---------- */

  function renderNeeds(model) {
    var list = model.needs;
    var unsent = list.some(function (e) { return e.row === 'access' && e.tier === TIER_WAITING; });
    var card = section('needs', 'Needs you', list.length, unsent ? ACCESS_HINT : null,
      { label: 'Add', aria: 'Add a deadline, to do or access request', key: 'add:needs', run: openAddChooser });
    card.classList.add('card--primary');
    if (!list.length) {
      card.appendChild(empty('Nothing needs you right now.'));
      return card;
    }
    // A wide window: a table, one column per fact (contract section 32). Narrower: the stacked rows of
    // section 21 with the same facts. watchWidth renders again when the window crosses 1000 px.
    if (TABLE.matches) {
      var table = el('table', 'needs-table');
      table.setAttribute('aria-labelledby', 'needs-title');
      var cols = el('colgroup');
      var head = el('tr');
      NEEDS_COLUMNS.forEach(function (c) {
        cols.appendChild(el('col', 'needs-col--' + c[0]));
        var th = el('th', null, c[1]);
        th.scope = 'col';
        head.appendChild(th);
      });
      var thead = el('thead');
      thead.appendChild(head);
      table.appendChild(cols);
      table.appendChild(thead);
      card.appendChild(table);
      appendMore(card, cappedList(table, list, needsItem, CAP_NEEDS, 'needs'));
      return card;
    }
    var ul = el('ul', 'rows');
    card.appendChild(ul);
    appendMore(card, cappedList(ul, list, needsRow, CAP_NEEDS, 'needs'));
    return card;
  }

  var NEEDS_COLUMNS = [['what', 'What to do'], ['from', 'From'], ['where', 'Source'], ['arrived', 'Arrived'], ['due', 'Due']];
  var WHERE_NAMES = {
    gmail: 'Gmail',
    outlook_mail: 'Outlook',
    teams: 'Teams',
    slack: 'Slack',
    google_calendar: 'Google Calendar',
    outlook_calendar: 'Outlook calendar'
  };

  // The "Source" column (contract section 32): the mailbox or app it came from, or "Added by you".
  function whereName(it) {
    if (it.origin === 'user' || it.source === 'manual') return 'Added by you';
    var src = str(it.source);
    return WHERE_NAMES[src] || (src ? humanize(src) : '');
  }

  // Everything one "Needs you" entry shows, for the table and the stacked row alike. `blocks` (the draft or
  // the access request's message), `buttons` and `note` go in the full-width line under the row.
  function needsParts(e) {
    var it = e.item;
    var p = { owner: '', tags: [], to: null, blocks: [], buttons: [], live: null, note: null };
    var owner = str(it.owner);
    if (e.row === 'task' && owner && !isYou(owner)) p.owner = owner;
    if (e.row === 'access') {
      var status = accessTag(it); // in Needs you only "Answered: check the reply" can show
      if (status) p.tags.push(status);
      p.to = accessTo(it);
      var a = accessParts(it);
      if (a.block) p.blocks.push(a.block);
      p.buttons = a.buttons;
      p.live = a.live;
      p.note = a.note;
    } else {
      var d = draftParts(it);
      if (d.block) p.blocks.push(d.block);
      p.buttons = d.buttons;
      p.live = d.live;
    }
    // "Added by you" is the Source fact here, so only "Edited" stays a tag.
    if (it.origin !== 'user' && arr(it.locked).length) p.tags.push(tag('Edited', 'neutral'));
    var edit = editButton(it);
    if (edit) p.buttons.push(edit);
    return p;
  }

  function ownerMeta(meta, owner) {
    var o = metaItem(meta);
    o.appendChild(document.createTextNode('Owner: '));
    o.appendChild(ownerNode(owner));
  }

  // The draft, the message, the buttons and the "too long" note, in that order.
  function lineNodes(p) {
    var nodes = p.blocks.slice();
    var tools = toolsLine(p.buttons, p.live);
    if (tools) nodes.push(tools);
    if (p.note) nodes.push(p.note);
    return nodes;
  }

  // One table entry: a row of cells, then a full-width row for the draft, message and buttons. Each entry
  // is its own <tbody>, so the line between entries never falls between a row and its draft.
  function needsItem(e) {
    var it = e.item;
    var p = needsParts(e);
    var group = el('tbody', 'needs-item');
    var tr = el('tr', 'needs-main');

    var what = el('td', 'needs-what');
    what.appendChild(el('p', 'row-type', e.type));
    what.appendChild(dirAuto(el('p', 'row-title', str(it.title) || 'Untitled')));
    var meta = el('p', 'meta');
    if (p.owner) ownerMeta(meta, p.owner);
    p.tags.forEach(function (t) { metaItem(meta, null, true).appendChild(t); });
    if (meta.childNodes.length) what.appendChild(meta);
    if (p.to) what.appendChild(p.to);
    var summary = str(it.summary);
    if (summary) what.appendChild(dirAuto(el('p', 'row-summary', summary)));
    tr.appendChild(what);

    var from = el('td', 'needs-from');
    if (str(it.from)) from.appendChild(dirAuto(el('span', null, str(it.from))));
    tr.appendChild(from);

    var where = el('td', 'needs-where');
    var name = whereName(it);
    if (name) where.appendChild(el('span', 'needs-source', name));
    var link = extLink(it.link, linkText(it), 'link');
    if (link) where.appendChild(link);
    tr.appendChild(where);

    var arrived = el('td', 'needs-arrived num');
    var r = parseIso(it.received_at);
    if (r) {
      var t = el('time', null, receivedLabel(r, NOW));
      t.setAttribute('datetime', r.toISOString());
      arrived.appendChild(t);
    }
    tr.appendChild(arrived);

    var due = el('td', 'needs-due');
    if (e.due) {
      due.appendChild(dueBadge(e.due, true));
      due.appendChild(el('span', 'needs-date num', e.due.dateText));
    } else {
      due.appendChild(el('span', 'needs-nodate', 'No date'));
    }
    tr.appendChild(due);
    group.appendChild(tr);

    var nodes = lineNodes(p);
    if (nodes.length) {
      var line = el('tr', 'needs-line');
      var cell = el('td');
      cell.colSpan = NEEDS_COLUMNS.length;
      nodes.forEach(function (n) { cell.appendChild(n); });
      line.appendChild(cell);
      group.appendChild(line);
    }
    return group;
  }

  // The stacked row (narrow window): the line above the title says what to do and what places it here
  // (due badge, when it arrived, when he was asked, or "No date"); the meta line holds the other facts.
  function needsRow(e) {
    var it = e.item;
    var p = needsParts(e);
    var received = parseIso(it.received_at);
    var when = null;
    var arrivedAbove = false;
    if (!e.due) {
      if (e.row === 'access') when = askedNode(it);
      else if (e.type === 'Reply') when = arrivedNode(it);
      else when = el('span', 'row-when', 'No date');
      arrivedAbove = e.type === 'Reply' || e.row === 'access';
    }
    var r = rowStart(e.type, e.due, when);
    var body = r.body;
    body.appendChild(dirAuto(el('p', 'row-title', str(it.title) || 'Untitled')));
    var meta = el('p', 'meta');
    if (p.owner) ownerMeta(meta, p.owner);
    var from = str(it.from);
    if (from) fromItem(meta, from);
    if (received && !arrivedAbove) {
      // "Arrived yesterday 16:00", "Arrived just now": lower case inside the line.
      var t = el('time', 'num', 'Arrived ' + receivedLabel(received, NOW).replace(/^(Yesterday|Just now)/, function (m) {
        return m.toLowerCase();
      }));
      t.setAttribute('datetime', received.toISOString());
      metaItem(meta, null, true).appendChild(t);
    }
    var name = whereName(it);
    if (name) metaItem(meta, name, true);
    addLink(meta, it.link, linkText(it));
    p.tags.forEach(function (tg) { metaItem(meta, null, true).appendChild(tg); });
    if (meta.childNodes.length) body.appendChild(meta);
    if (p.to) body.appendChild(p.to);
    var summary = str(it.summary);
    if (summary) body.appendChild(dirAuto(el('p', 'row-summary', summary)));
    lineNodes(p).forEach(function (n) { body.appendChild(n); });
    return r.li;
  }

  // `when` is a node shown after the label when there is no due badge.
  function kicker(type, due, when) {
    var p = el('p', 'row-kicker');
    p.appendChild(el('span', 'row-type', type));
    if (due) {
      p.appendChild(dueBadge(due));
      p.appendChild(el('span', 'row-lead-sub num', due.dateText));
    } else if (when) {
      p.appendChild(when);
    }
    return p;
  }

  // "Yesterday 16:00", "2 h ago": when it arrived. Null when the time is unknown.
  function arrivedNode(it) {
    var d = parseIso(it.received_at);
    if (!d) return null;
    var t = el('time', 'row-when num', receivedLabel(d, NOW));
    t.setAttribute('datetime', d.toISOString());
    return t;
  }

  // "Asked 7 Nov": when the request came in.
  function askedNode(it) {
    var d = parseIso(it.received_at);
    if (!d) return null;
    var t = el('time', 'row-when num', 'Asked ' + d.getDate() + ' ' + MONTHS_SHORT[d.getMonth()]);
    t.setAttribute('datetime', d.toISOString());
    return t;
  }

  // `short`: the words under the "Due" column header ("Today" rather than "Due today").
  function dueBadge(due, short) {
    var badge = el('span', 'badge badge--' + due.level);
    if (due.level === 'critical') badge.appendChild(icon('warning'));
    else if (due.level === 'warning') badge.appendChild(icon('clock'));
    badge.appendChild(el('span', null, short ? due.short : due.label));
    return badge;
  }

  // The received time in the meta line, except in Needs you where the line above the title has it.
  function metaTime(meta, it, type, format) {
    var d = parseIso(it.received_at);
    if (!d || type) return;
    var t = el('time', 'num', format(d));
    t.setAttribute('datetime', d.toISOString());
    metaItem(meta, null, true).appendChild(t);
  }

  function waitingTag(meta, it, type) {
    if (it.needs_reply === true && type !== 'Reply') metaItem(meta, null, true).appendChild(tag('Waiting for your reply', 'accent'));
  }

  /* ---------- D5 other deadlines and tasks ---------- */

  function renderTasks(model) {
    var total = model.dated.length + model.undated.length;
    if (!total) return null;
    var card = section('tasks', 'Waiting on others', total);
    if (model.dated.length) {
      var list = el('ul', 'rows');
      card.appendChild(list);
      appendMore(card, cappedList(list, model.dated, deadlineRow, CAP_DATED, 'tasks'));
    }
    if (model.undated.length) {
      card.appendChild(el('h3', 'group-title', 'No date'));
      var list2 = el('ul', 'rows');
      card.appendChild(list2);
      appendMore(card, cappedList(list2, model.undated, deadlineRow, CAP_UNDATED, 'tasks-nodate'));
    }
    return card;
  }

  // The start of a row. In Needs you (`type` set) the label line sits above the title, so titles
  // start at the left edge; elsewhere a dated row keeps the badge in a left column.
  function rowStart(type, due, when) {
    var li = el('li', 'row' + (!type && due ? ' row--lead' : ''));
    if (!type && due) {
      var lead = el('div', 'row-lead');
      lead.appendChild(dueBadge(due));
      lead.appendChild(el('span', 'row-lead-sub num', due.dateText));
      li.appendChild(lead);
    }
    var body = el('div', 'row-body');
    if (type) body.appendChild(kicker(type, due, when));
    li.appendChild(body);
    return { li: li, body: body };
  }

  // `type` is set only in Needs you, where every item is his, so "Owner: You" is left out there.
  function deadlineRow(d, type) {
    var it = d.item;
    var when = null;
    if (type && !d.due) when = type === 'Reply' ? arrivedNode(it) : el('span', 'row-when', 'No date');
    var r = rowStart(type, d.due, when);
    var body = r.body;
    body.appendChild(dirAuto(el('p', 'row-title', str(it.title) || 'Untitled')));
    var meta = el('p', 'meta');
    var owner = str(it.owner);
    if (owner && !(type && isYou(owner))) {
      var o = metaItem(meta);
      o.appendChild(document.createTextNode('Owner: '));
      o.appendChild(ownerNode(owner));
    }
    waitingTag(meta, it, type);
    var from = str(it.from);
    if (from) fromItem(meta, from);
    addLink(meta, it.link, linkText(it));
    editTags(meta, it);
    if (meta.childNodes.length) body.appendChild(meta);
    var summary = str(it.summary);
    if (summary) body.appendChild(dirAuto(el('p', 'row-summary', summary)));
    var drafts = draftParts(it);
    if (drafts.block) body.appendChild(drafts.block);
    itemTools(body, it, drafts.buttons, drafts.live);
    return r.li;
  }

  /* ---------- D5 other emails and messages ---------- */

  function renderEmails(model) {
    if (!model.emails.length) return null;
    var card = section('emails', 'Other emails and messages', model.emails.length);
    var list = el('ul', 'rows');
    card.appendChild(list);
    appendMore(card, cappedList(list, model.emails, emailRow, CAP_EMAILS, 'emails'));
    return card;
  }

  function emailRow(it, type) {
    var r = rowStart(type, null, type ? arrivedNode(it) : null);
    var body = r.body;
    body.appendChild(dirAuto(el('p', 'row-title', str(it.title) || 'Untitled')));
    var meta = el('p', 'meta');
    waitingTag(meta, it, type);
    var from = str(it.from);
    if (from) fromItem(meta, from);
    metaTime(meta, it, type, function (d) { return receivedLabel(d, NOW); });
    addLink(meta, it.link, linkText(it));
    editTags(meta, it);
    if (meta.childNodes.length) body.appendChild(meta);
    var summary = str(it.summary);
    if (summary) body.appendChild(dirAuto(el('p', 'row-summary', summary)));
    var drafts = draftParts(it);
    if (drafts.block) body.appendChild(drafts.block);
    itemTools(body, it, drafts.buttons, drafts.live);
    return r.li;
  }

  /* ---------- access requests (contract section 19) ---------- */

  var ACCESS_URL_MAX = 1900;
  var ACCESS_HINT = 'You send access requests yourself. Tick "I sent it" in Edit once sent.';
  var COMPOSE_BASE = {
    gmail: 'https://mail.google.com/mail/?view=cm&fs=1&to=',
    outlook: 'https://outlook.office.com/mail/deeplink/compose?to='
  };

  function validAddress(v) {
    var s = str(v).trim();
    return s.length <= 120 && PREF_EMAIL_RE.test(s) ? s : '';
  }

  // Waiting groups: 0 not sent, 1 sent and waiting, 2 answered or finished.
  function accessGroup(it) {
    if (str(it.answer) || it.status === 'done') return 2;
    return parseIso(it.sent_at) ? 1 : 0;
  }

  function sortAccess(list) {
    return list.slice().sort(function (a, b) {
      var ga = accessGroup(a), gb = accessGroup(b);
      if (ga !== gb) return ga - gb;
      if (ga === 0) return receivedMs(a) - receivedMs(b);
      if (ga === 1) return dateMs(a.sent_at) - dateMs(b.sent_at);
      return (dateMs(b.answer_at) - dateMs(a.answer_at)) || (receivedMs(b) - receivedMs(a));
    });
  }

  // The compose link for the "Open draft" button: Gmail and Outlook web for items from those mailboxes,
  // mailto for manual ones. A link over ACCESS_URL_MAX characters is built without the body.
  function composeLinks(it) {
    var to = validAddress(it.send_to_email);
    var subject = str(it.draft_subject);
    var body = str(it.draft_body);
    var enc = encodeURIComponent;
    function mailto(withBody) {
      return 'mailto:' + to + '?subject=' + enc(subject) + (withBody ? '&body=' + enc(body.replace(/\r?\n/g, '\r\n')) : '');
    }
    function web(withBody) {
      if (it.source === 'gmail') {
        return COMPOSE_BASE.gmail + enc(to) + '&su=' + enc(subject) + (withBody ? '&body=' + enc(body) : '');
      }
      return COMPOSE_BASE.outlook + enc(to) + '&subject=' + enc(subject) + (withBody ? '&body=' + enc(body) : '');
    }
    var useWeb = it.source === 'gmail' || it.source === 'outlook_mail' || it.source === 'teams';
    var tooLong = false;
    function fit(build) {
      var u = build(true);
      if (u.length <= ACCESS_URL_MAX) return u;
      tooLong = true;
      return build(false);
    }
    var draft = fit(useWeb ? web : mailto);
    var app = fit(mailto);
    return { draft: draft, mail: app, tooLong: tooLong, web: useWeb };
  }

  function copyText(text, done) {
    function fallback() {
      var ta = document.createElement('textarea');
      ta.value = text;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.top = '0';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      var ok = false;
      try { ok = document.execCommand('copy'); } catch (e) { ok = false; }
      document.body.removeChild(ta);
      done(ok);
    }
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(function () { done(true); }, fallback);
    } else {
      fallback();
    }
  }

  // Null for a request not sent yet: those are only in Needs you, where that is the normal state.
  function accessTag(it) {
    var answer = str(it.answer);
    var answered = parseIso(it.answer_at);
    var day = function (d) { return d.getDate() + ' ' + MONTHS_SHORT[d.getMonth()]; };
    if (answer === 'accepted') return tag('Accepted' + (answered ? ' ' + day(answered) : ''), 'ok', 'ok');
    if (answer === 'declined') return tag('Declined' + (answered ? ' ' + day(answered) : ''), 'critical', 'error');
    if (answer && it.status === 'done') return tag('Marked done', 'neutral', 'ok');
    if (answer) return tag('Answered: check the reply', 'accent', 'info');
    var sent = parseIso(it.sent_at);
    if (sent) {
      var days = Math.max(0, localDayNumber(NOW) - localDayNumber(sent));
      var wait = days === 0 ? 'waiting today' : 'waiting ' + plural(days, 'day', 'days');
      return tag('Sent ' + day(sent) + ', ' + wait, 'warning', 'clock');
    }
    if (it.status === 'done') return tag('Marked done', 'neutral', 'ok');
    return null;
  }

  // Sent and waiting, accepted, declined or marked done. Not sent and unclear replies are in Needs you.
  function renderAccess(model) {
    if (!model.accessSent.length) return null;
    var card = section('access', 'Access requests sent', model.accessSent.length);
    var list = el('ul', 'rows');
    card.appendChild(list);
    appendMore(card, cappedList(list, model.accessSent, accessRow, CAP_ACCESS, 'access'));
    return card;
  }

  // A row in "Access requests sent" (requests that are his to send are in Needs you: needsParts).
  function accessRow(it) {
    var r = rowStart(null, null, null);
    var body = r.body;
    body.appendChild(dirAuto(el('p', 'row-title', str(it.title) || 'Untitled')));
    var meta = el('p', 'meta');
    var from = str(it.from);
    if (from) fromItem(meta, from);
    metaTime(meta, it, null, function (d) { return receivedLabel(d, NOW); });
    addLink(meta, it.link, linkText(it));
    var status = accessTag(it);
    if (status) metaItem(meta, null, true).appendChild(status);
    editTags(meta, it);
    if (meta.childNodes.length) body.appendChild(meta);
    body.appendChild(accessTo(it));
    var summary = str(it.summary);
    if (summary) body.appendChild(dirAuto(el('p', 'row-summary', summary)));
    var parts = accessParts(it);
    if (parts.block) body.appendChild(parts.block);
    itemTools(body, it, parts.buttons, parts.live);
    if (parts.note) body.appendChild(parts.note);
    return r.li;
  }

  // "Send to: {name} <address>", or "No address found."
  function accessTo(it) {
    var name = str(it.send_to_name);
    var address = validAddress(it.send_to_email);
    var to = el('p', 'access-to');
    if (name || address) {
      to.appendChild(document.createTextNode('Send to: '));
      if (name) to.appendChild(dirAuto(el('strong', null, name)));
      if (name && address) to.appendChild(document.createTextNode(' '));
      if (address) {
        var addr = el('strong', 'access-address', '<' + address + '>');
        addr.dir = 'ltr';
        to.appendChild(addr);
      }
    }
    if (!address) {
      to.appendChild(el('span', 'access-missing', (name ? ' ' : '') + (canEdit() ? 'No address found. Add it with Edit.' : 'No address found.')));
    }
    return to;
  }

  // The message of an access request and its buttons: `block` is the "Message" disclosure (open unless he
  // closed it, contract section 32), `buttons` are "Open draft" and "Copy draft" (Edit is added by the
  // caller), `note` says when the message is too long for the draft link. Inside Message, under the text:
  // "In Mail app" and "Copy draft". One "Copy draft" is on screen at a time: the row's while Message is
  // closed, the one inside while it is open.
  function accessParts(it) {
    var out = { block: null, buttons: [], live: null, note: null };
    var address = validAddress(it.send_to_email);
    var subject = str(it.draft_subject);
    var text = str(it.draft_body);
    if (!subject && !text) return out;
    var title = str(it.title) || 'access request';
    var links = address ? composeLinks(it) : null;
    var det = el('details', 'access-message');
    det.appendChild(el('summary', null, 'Message'));
    if (subject) {
      var sp = el('p', 'access-subject');
      sp.appendChild(el('span', 'access-label', 'Subject: '));
      sp.appendChild(dirAuto(el('span', null, subject)));
      det.appendChild(sp);
    }
    if (text) det.appendChild(dirAuto(el('p', 'access-body', text)));
    det.appendChild(accessMore(it, links));
    if (validEditId(it.id)) openUnlessClosed(det, 'msg:' + it.id);
    else det.open = true;
    out.block = det;

    if (links) {
      // The main action only while it still has to be sent.
      var draft = el('a', 'btn-small' + (accessGroup(it) === 0 ? ' btn-small--primary' : ''), 'Open draft');
      draft.href = links.draft;
      draft.target = '_blank';
      draft.rel = 'noopener noreferrer';
      draft.appendChild(el('span', 'visually-hidden', ' (opens in a new tab)'));
      out.buttons.push(draft);
    }
    var copy = copyControl('Copy draft', function () { return accessMessageText(it); },
      'Could not copy. Select the message and copy it.', { hidden: 'message for ' + title });
    copyWhileClosed(det, copy.button);
    out.buttons.push(copy.button);
    out.live = copy.live;
    if (links && links.tooLong) {
      out.note = el('p', 'access-note', 'The message is too long for the draft. Use Copy draft.');
    }
    return out;
  }

  function accessMessageText(it) {
    var subject = str(it.draft_subject);
    return subject && str(it.draft_body) ? subject + '\n\n' + str(it.draft_body) : (subject || str(it.draft_body));
  }

  // Under the message: "In Mail app" (only with an address) and "Copy draft".
  function accessMore(it, links) {
    var row = el('p', 'row-tools access-actions');
    if (links) {
      var mail = el('a', 'btn-small', 'In Mail app');
      mail.href = links.mail;
      row.appendChild(mail);
    }
    var copy = copyControl('Copy draft', function () { return accessMessageText(it); },
      'Could not copy. Select the message and copy it.', { hidden: 'message for ' + (str(it.title) || 'access request') });
    row.appendChild(copy.button);
    row.appendChild(copy.live);
    return row;
  }

  // A copy button and its "Copied" message (a polite live region). Every "Copy draft" uses it: inside an
  // open reply draft or access-request message, and in the row's own line while that block is closed
  // (contract section 32). The caller puts `live` last in the line of buttons.
  function copyControl(label, getText, failText, opts) {
    opts = opts || {};
    var button = el('button', 'btn-small' + (opts.primary ? ' btn-small--primary' : ''), label);
    button.type = 'button';
    if (opts.hidden) button.appendChild(el('span', 'visually-hidden', ': ' + opts.hidden));
    var live = el('span', 'access-copied');
    live.setAttribute('role', 'status');
    live.setAttribute('aria-live', 'polite');
    button.addEventListener('click', function () {
      copyText(getText(), function (ok) {
        live.textContent = ok ? 'Copied' : failText;
        window.setTimeout(function () { live.textContent = ''; }, 4000);
      });
    });
    return { button: button, live: live };
  }

  // One "Copy draft" on screen per draft: the row's own button shows only while the draft or message block
  // `det` is closed (the one inside the block shows while it is open). A line left with no visible button
  // is hidden too, so it leaves no gap.
  function copyWhileClosed(det, button) {
    function sync() {
      button.hidden = det.open;
      var line = button.parentNode;
      if (line) line.hidden = !hasVisibleButton(line);
    }
    sync();
    det.addEventListener('toggle', sync);
  }

  function hasVisibleButton(line) {
    return Array.prototype.some.call(line.querySelectorAll('button, a'), function (b) { return !b.hidden; });
  }

  /* ---------- reply drafts (contract section 28) ---------- */

  var DRAFT_STATES = { ready: true, needs_input: true, drafting: true, failed: true };
  var DRAFT_SOURCES = { gmail: true, outlook_mail: true, teams: true, slack: true };
  var DRAFT_KEY_RE = /^[a-z0-9_]{1,40}$/;
  var FACT_ID_RE = /^[A-Za-z0-9_.-]{1,64}$/;
  var DRAFT_MAX_QUESTIONS = 6;
  var DRAFT_BODY_MAX = 1500;
  var DRAFT_ANSWER_MAX = 300;
  var DRAFT_INSTRUCTION_MAX = 300;
  var MAX_FACTS = 200;

  // The draft of an item, checked field by field, or null for no draft (also for a draft that cannot be
  // shown: ready without text, needs_input without questions).
  function readDraft(it) {
    var d = it.reply_draft;
    if (!isPlainObject(d) || DRAFT_STATES[d.state] !== true) return null;
    var seen = {};
    var questions = arr(d.questions).map(obj).filter(function (q) {
      var key = str(q.key);
      if (!DRAFT_KEY_RE.test(key) || seen[key] || !str(q.label)) return false;
      seen[key] = true;
      return true;
    }).slice(0, DRAFT_MAX_QUESTIONS).map(function (q) {
      return { key: str(q.key), label: str(q.label), hint: str(q.hint) };
    });
    var out = {
      state: d.state,
      body: str(d.body),
      questions: questions,
      answers: obj(d.answers),
      detail: str(d.detail)
    };
    if (out.state === 'ready' && !out.body) return null;
    if (out.state === 'needs_input' && !questions.length) return null;
    return out;
  }

  // The remembered details (section 28): data.draft_memory.facts.
  function readFacts(data) {
    return arr(obj(data.draft_memory).facts).map(obj).filter(function (f) {
      return FACT_ID_RE.test(str(f.id)) && DRAFT_KEY_RE.test(str(f.key)) && str(f.label) && str(f.value);
    }).sort(function (a, b) {
      return (dateMs(b.used_at) - dateMs(a.used_at)) || (dateMs(b.saved_at) - dateMs(a.saved_at));
    }).slice(0, MAX_FACTS);
  }

  function factForKey(key) {
    for (var i = 0; i < facts.length; i++) {
      if (str(facts[i].key) === key) return facts[i];
    }
    return null;
  }

  // What a mail or Slack row shows for its reply draft: `block` goes under the summary, `buttons` go at
  // the start of the line with Edit, `live` (the "Copied" message) at its end. Access requests keep their
  // own draft (section 19) and get nothing. Without a page token there are no edit buttons, but a ready
  // draft can still be read and copied: "Copy draft" (contract section 32) is inside the open draft, and in
  // the row's own line while the draft is closed.
  function draftParts(it) {
    var out = { block: null, buttons: [], live: null };
    if (it.kind === 'access_request') return out;
    var d = readDraft(it);
    if (!d && DRAFT_SOURCES[it.source] !== true) return out;
    var title = str(it.title) || 'item';
    var key = 'draft:' + it.id;
    var editable = canEdit() && validEditId(it.id);

    if (d && d.state === 'ready') {
      out.block = draftBlock(it, d, editable);
      var copy = copyControl('Copy draft', function () { return d.body; },
        'Could not copy. Select the text and copy it.', { hidden: 'draft reply for ' + title });
      copyWhileClosed(out.block, copy.button);
      out.buttons.push(copy.button);
      out.live = copy.live;
      return out;
    }
    if (d && d.state === 'drafting') {
      var working = notice('info', 'Claude is writing the draft. About a minute.');
      working.classList.add('notice--inline');
      working.setAttribute('role', 'status');
      out.block = working;
      return out;
    }
    if (d && d.state === 'failed') {
      var failed = notice('warning', d.detail || 'Claude could not write the draft.');
      failed.classList.add('notice--inline');
      out.block = failed;
      if (editable) {
        out.buttons.push(smallButton('Try again', title, key, function () {
          openDraftDialog({ item: it, draft: d, openerKey: key });
        }));
      }
      return out;
    }
    if (d) {
      out.block = el('p', 'draft-note', 'Claude needs ' + plural(d.questions.length, 'detail', 'details') + ' from you to write the reply.');
    }
    if (editable) {
      out.buttons.push(smallButton('Make draft', title, key, function () {
        openDraftDialog({ item: it, draft: d, openerKey: key });
      }));
    }
    return out;
  }

  // The ready draft: a "Draft reply" block like the access request's "Message" (section 19), open unless he
  // closed it (contract section 32). A new draft for the same item (another made_at) opens again.
  function draftBlock(it, d, editable) {
    var id = str(it.id);
    var title = str(it.title) || 'item';
    var det = el('details', 'access-message draft');
    var summaryEl = el('summary', null, 'Draft reply');
    summaryEl.appendChild(el('span', 'visually-hidden', ': ' + title));
    det.appendChild(summaryEl);
    if (EDIT_ID_RE.test(id)) openUnlessClosed(det, 'draft:' + id + '@' + str(obj(it.reply_draft).made_at));
    else det.open = true;
    // The text and its buttons share one box, and "Edit draft" names what it edits, so it is not mistaken for
    // the row's Edit.
    var panel = el('div', 'draft-panel');
    det.appendChild(panel);
    var edited = arr(it.locked).indexOf('reply_draft_body') !== -1;
    var tagLine = el('p', 'draft-tag');
    tagLine.appendChild(edited ? tag('Edited by you', 'neutral') : tag('Written by Claude, check before sending', 'accent'));
    panel.appendChild(tagLine);
    panel.appendChild(dirAuto(el('p', 'draft-body', d.body)));

    var row = el('p', 'row-tools access-actions');
    var copy = copyControl('Copy draft', function () { return d.body; },
      'Could not copy. Select the text and copy it.', { primary: true, hidden: 'draft reply for ' + title });
    row.appendChild(copy.button);
    if (editable) {
      row.appendChild(smallButton('Edit draft', 'reply for ' + title, 'draftedit:' + id, function () {
        openDraftEditDialog({ item: it, draft: d, openerKey: 'draftedit:' + id });
      }));
      row.appendChild(smallButton('Draft again', 'reply for ' + title, 'draftagain:' + id, function () {
        openDraftDialog({ item: it, draft: d, again: true, openerKey: 'draftagain:' + id });
      }));
    }
    row.appendChild(copy.live);
    panel.appendChild(row);
    return det;
  }

  // "Make draft", "Draft again" and "Try again": the questions as text fields (prefilled from what he
  // answered for this item, else from what Claude remembers under the same key), the box to remember
  // them, and the optional extra words. One draft_request goes out (section 28).
  function openDraftDialog(o) {
    var it = o.item;
    var d = o.draft;
    var questions = d ? d.questions : [];
    var ctl = buildDialog(o.again ? 'Draft the reply again' : 'Make a draft reply', o.openerKey,
      'Claude writes the draft in about a minute. You copy it into your own reply. Nothing is sent.');
    ctl.dlg.classList.add('draft-dialog');
    ctl.form.noValidate = true;   // the checks below say what is wrong in plain words
    var forLine = el('p', 'draft-for');
    forLine.appendChild(document.createTextNode('For: '));
    forLine.appendChild(dirAuto(el('span', null, str(it.title) || 'this item')));
    ctl.form.insertBefore(forLine, ctl.fields);

    var inputs = [];
    questions.forEach(function (q) {
      var given = d && typeof d.answers[q.key] === 'string' ? str(d.answers[q.key]) : '';
      var fact = given ? null : factForKey(q.key);
      var value = given || (fact ? str(fact.value) : '');
      var input = addField(ctl, 'q_' + q.key, q.label, 'text', { value: value });
      input.autocomplete = 'off';
      var hints = [];
      if (q.hint) hints.push(q.hint);
      if (fact) hints.push('Filled in from what you gave before.');
      if (hints.length) {
        var hint = el('p', 'field-hint', hints.join(' '));
        hint.id = input.id + '-hint';
        dirAuto(hint);
        input.parentNode.insertBefore(hint, input);
        input.setAttribute('aria-describedby', hint.id);
      }
      inputs.push({ q: q, node: input });
    });

    var remember = null;
    if (questions.length) {
      remember = addField(ctl, 'remember', 'Remember these for next time', 'checkbox', { value: true });
      var rememberHint = el('p', 'field-hint', 'Kept on this Mac. You can remove them in Settings.');
      rememberHint.id = remember.id + '-hint';
      remember.setAttribute('aria-describedby', rememberHint.id);
      remember.parentNode.parentNode.insertBefore(rememberHint, remember.parentNode.nextSibling);
    }

    var extra = addField(ctl, 'instruction', 'Anything else Claude should say?', 'textarea', {});
    var extraHint = el('p', 'field-hint', 'Optional, up to ' + DRAFT_INSTRUCTION_MAX + ' characters.');
    extraHint.id = extra.id + '-hint';
    extra.parentNode.insertBefore(extraHint, extra);
    extra.setAttribute('aria-describedby', extraHint.id);

    function bad(node, msg) {
      node.setAttribute('aria-invalid', 'true');
      node.focus();
      return msg;
    }

    function build() {
      var all = inputs.map(function (x) { return x.node; }).concat([extra]);
      all.forEach(function (n) { n.removeAttribute('aria-invalid'); });
      var answers = {};
      var count = 0;
      for (var i = 0; i < inputs.length; i++) {
        var value = inputs[i].node.value.trim();
        if (!value) continue;
        var label = '"' + inputs[i].q.label + '"';
        if (PREF_CONTROL_RE.test(value)) return bad(inputs[i].node, label + ' has characters that are not allowed.');
        if (Array.from(value).length > DRAFT_ANSWER_MAX) {
          return bad(inputs[i].node, label + ' can have at most ' + DRAFT_ANSWER_MAX + ' characters.');
        }
        answers[inputs[i].q.key] = value;
        count++;
      }
      var instruction = extra.value.replace(/\s*[\r\n]+\s*/g, ' ').trim();
      if (PREF_CONTROL_RE.test(instruction)) return bad(extra, 'Your words have characters that are not allowed.');
      if (Array.from(instruction).length > DRAFT_INSTRUCTION_MAX) {
        return bad(extra, 'Your words can have at most ' + DRAFT_INSTRUCTION_MAX + ' characters.');
      }
      if (inputs.length && !count && !instruction) {
        return bad(inputs[0].node, 'Answer at least one question, or write what Claude should say.');
      }
      var payload = { op: 'draft_request', id: it.id };
      if (count) {
        payload.answers = answers;
        if (remember && !remember.checked) payload.remember = false;
      }
      if (instruction) payload.instruction = instruction;
      return payload;
    }

    finishDialog(ctl, inputs.length ? inputs[0].node : extra, build, [], 'Make draft');
  }

  // "Edit draft" in the draft block: the text itself. Saving locks it (a later run never rewrites it).
  function openDraftEditDialog(o) {
    var it = o.item;
    var d = o.draft;
    var ctl = buildDialog('Edit the draft reply', o.openerKey,
      'Changes stay on this page. Nothing is sent. Links are removed from the draft.');
    ctl.form.noValidate = true;
    var forLine = el('p', 'draft-for');
    forLine.appendChild(document.createTextNode('For: '));
    forLine.appendChild(dirAuto(el('span', null, str(it.title) || 'this item')));
    ctl.form.insertBefore(forLine, ctl.fields);
    var body = addField(ctl, 'reply_draft_body', 'Draft reply', 'textarea', { value: d.body, required: true });
    body.rows = 10;
    var count = el('p', 'field-hint num');
    count.setAttribute('aria-live', 'polite');
    function showCount() {
      var n = Array.from(body.value).length;
      count.textContent = n + ' of ' + DRAFT_BODY_MAX + ' characters';
      count.classList.toggle('field-hint--bad', n > DRAFT_BODY_MAX);
    }
    body.addEventListener('input', showCount);
    showCount();
    body.parentNode.appendChild(count);

    function build() {
      body.removeAttribute('aria-invalid');
      var text = body.value.trim().replace(/\r\n?/g, '\n');
      if (!text) {
        body.setAttribute('aria-invalid', 'true');
        body.focus();
        return 'Write the reply, or choose Remove draft.';
      }
      if (PREF_CONTROL_NL_RE.test(text)) {
        body.setAttribute('aria-invalid', 'true');
        body.focus();
        return 'The draft has characters that are not allowed.';
      }
      if (Array.from(text).length > DRAFT_BODY_MAX) {
        body.setAttribute('aria-invalid', 'true');
        body.focus();
        return 'The draft is too long (at most ' + DRAFT_BODY_MAX + ' characters).';
      }
      if (text === d.body) return 'Nothing is changed yet.';
      return { op: 'edit_item', id: it.id, fields: { reply_draft_body: text } };
    }

    finishDialog(ctl, body, build, [
      { label: 'Remove draft', cls: 'btn--quiet', payload: { op: 'edit_item', id: it.id, fields: { reply_draft_body: '' } } }
    ]);
    // A long draft opens at its first line, not at the end where focus would leave the cursor.
    body.setSelectionRange(0, 0);
    body.scrollTop = 0;
  }

  /* ---------- D4 decisions ---------- */

  function renderDecisions(model) {
    var card = section('decisions', 'Decisions', model.decisions.length, 'Last 30 days, newest first',
      { label: 'Add', aria: 'Add a decision', key: 'add:decision', run: function () {
        openItemDialog({ kind: 'decision', openerKey: 'add:decision' });
      } });
    if (!model.decisions.length) {
      card.appendChild(empty('No decisions in the last 30 days.'));
      return card;
    }
    var list = el('ul', 'rows');
    card.appendChild(list);
    appendMore(card, cappedList(list, model.decisions, decisionRow, CAP_DECISIONS, 'decisions'));
    return card;
  }

  // `type` is "Reply" in Needs you (a decision waiting for his reply).
  function decisionRow(it, type) {
    var r = rowStart(type, null, type ? arrivedNode(it) : null);
    var body = r.body;
    body.appendChild(dirAuto(el('p', 'row-title', str(it.title) || 'Untitled')));
    var meta = el('p', 'meta');
    var from = str(it.from);
    if (from) fromItem(meta, from);
    metaTime(meta, it, type, shortDate);
    addLink(meta, it.link, linkText(it));
    editTags(meta, it);
    if (meta.childNodes.length) body.appendChild(meta);
    var summary = str(it.summary);
    if (summary) body.appendChild(dirAuto(el('p', 'row-summary', summary)));
    var drafts = draftParts(it);
    if (drafts.block) body.appendChild(drafts.block);
    itemTools(body, it, drafts.buttons, drafts.live);
    return r.li;
  }

  /* ---------- D3 meeting outcomes ---------- */

  function renderOutcomes(model) {
    if (!model.outcomes.length) return null;
    var card = section('outcomes', 'Meeting outcomes', model.outcomes.length);
    var list = el('ul', 'blocks');
    card.appendChild(list);
    appendMore(card, cappedList(list, model.outcomes, outcomeBlock, CAP_OUTCOMES, 'outcomes'));
    return card;
  }

  function outcomeBlock(o) {
    var li = el('li', 'block');
    var head = el('div', 'block-head');
    head.appendChild(dirAuto(el('h3', 'block-title', str(o.meeting_title) || 'Meeting')));
    var start = parseIso(o.meeting_start);
    if (start) {
      var t = el('time', 'block-date num', shortDate(start));
      t.setAttribute('datetime', start.toISOString());
      head.appendChild(t);
    }
    li.appendChild(head);
    var summary = str(o.summary);
    if (summary) li.appendChild(dirAuto(el('p', 'block-text', summary)));

    var decisions = arr(o.decisions).map(str).filter(Boolean);
    if (decisions.length) {
      li.appendChild(el('h4', 'sub-title', 'Decisions'));
      var dl = el('ul', 'bullets');
      decisions.forEach(function (d) { dl.appendChild(dirAuto(el('li', null, d))); });
      li.appendChild(dl);
    }

    var actions = arr(o.action_items).map(obj).filter(function (a) { return str(a.task); });
    if (actions.length) {
      li.appendChild(el('h4', 'sub-title', 'To do'));
      var al = el('ul', 'bullets');
      actions.forEach(function (a) {
        var item = el('li');
        item.appendChild(dirAuto(el('span', null, str(a.task))));
        var meta = el('span', 'meta meta--inline');
        var owner = str(a.owner);
        if (owner) metaItem(meta).appendChild(ownerNode(owner));
        var due = parseYmd(a.due_date);
        metaItem(meta, due ? 'Due ' + ymdShort(due) : 'No date', true);
        item.appendChild(meta);
        al.appendChild(item);
      });
      li.appendChild(al);
    }
    appendEvidence(li, o.evidence, 'Source');
    return li;
  }

  /* ---------- D6 findings ---------- */

  function renderFindings(model) {
    if (!model.findings.length) return null;
    var card = section('findings', 'Findings', model.findings.length);
    var list = el('ul', 'blocks');
    model.findings.forEach(function (f) {
      var li = el('li', 'block');
      li.appendChild(dirAuto(el('h3', 'block-title', str(f.title) || 'Finding')));
      var detail = str(f.detail);
      if (detail) li.appendChild(dirAuto(el('p', 'block-text', detail)));
      appendEvidence(li, f.evidence, 'Sources');
      findingTools(li, f);
      list.appendChild(li);
    });
    card.appendChild(list);
    return card;
  }

  /* ---------- D8 suggested skills ---------- */

  // Shown only when there is a suggestion or a skill he added.
  function renderSkills(model) {
    if (!model.suggestions.length && !model.accepted.length) return null;
    var card = section('skills', 'Suggested skills', null,
      'Work you repeat that Claude could do for you. Nothing is added until you say so.');
    card.classList.add('card--wide');

    if (!model.suggestions.length) {
      card.appendChild(empty('No new suggestions right now. Claude checks once a day.'));
    } else {
      var grid = el('ul', 'skill-grid');
      var openIds = readOpenSkills();
      model.suggestions.forEach(function (p) { grid.appendChild(skillCard(p, openIds)); });
      card.appendChild(grid);
    }

    if (model.accepted.length) {
      var added = el('div', 'skills-added');
      added.appendChild(el('h3', 'group-title', 'Skills you added'));
      added.appendChild(el('p', 'card-note', 'Claude Code uses these when you ask for the task.'));
      var ul = el('ul', 'added-list');
      model.accepted.forEach(function (p) {
        var li = el('li');
        li.appendChild(dirAuto(el('span', 'added-title', str(p.title) || str(p.name) || 'Skill')));
        var at = parseIso(p.accepted_at);
        if (at) li.appendChild(el('span', 'added-date num', 'Added ' + shortDate(at)));
        ul.appendChild(li);
      });
      added.appendChild(ul);
      card.appendChild(added);
    }
    return card;
  }

  function skillCard(p, openIds) {
    var id = str(p.id);
    var validId = PROPOSAL_ID_RE.test(id);
    var title = str(p.title) || str(p.name) || 'Suggested skill';
    var li = el('li', 'skill');
    li.appendChild(dirAuto(el('h3', 'skill-title', title)));

    var revising = p.state === 'revising';
    var feedback = arr(p.feedback).map(obj);
    var latest = feedback.length ? feedback[feedback.length - 1] : null;

    if (revising) {
      var note = latest ? str(latest.text) : '';
      var box = el('div', 'notice notice--info notice--inline');
      box.appendChild(icon('info'));
      var text = el('p', 'notice-text');
      text.appendChild(document.createTextNode('Claude is updating this skill with your note: '));
      text.appendChild(dirAuto(el('q', null, note || 'your change')));
      text.appendChild(document.createTextNode('. This usually takes about a minute.'));
      box.appendChild(text);
      li.appendChild(box);
    }
    var message = str(p.message);
    if (message) {
      var warn = notice('warning', message);
      warn.classList.add('notice--inline');
      li.appendChild(warn);
    }

    var noticed = str(p.noticed);
    var frequency = str(p.frequency);
    if (noticed || frequency) {
      li.appendChild(el('h4', 'sub-title', 'What Claude noticed'));
      if (noticed) li.appendChild(dirAuto(el('p', 'block-text', noticed)));
      if (frequency) li.appendChild(dirAuto(el('p', 'skill-frequency', frequency)));
    }
    appendTextList(li, 'What it learned from your emails', p.learned, 'ul');
    appendTextList(li, 'What it will do', p.steps, 'ol');
    appendTextList(li, 'It will ask you for', p.needs_from_you, 'ul');
    appendEvidence(li, p.evidence, 'Examples');

    if (Number(p.version) > 1 && latest) {
      li.appendChild(el('h4', 'sub-title', 'Changed after your note'));
      var asked = str(latest.text);
      if (asked) {
        var a = el('p', 'block-text');
        a.appendChild(document.createTextNode('You asked: '));
        a.appendChild(dirAuto(el('q', null, asked)));
        li.appendChild(a);
      }
      var changed = str(latest.change_summary);
      if (changed) {
        var c = el('p', 'block-text');
        c.appendChild(document.createTextNode('What changed: '));
        c.appendChild(dirAuto(el('span', null, changed)));
        li.appendChild(c);
      }
    }

    var body = str(p.skill_body);
    if (body) {
      var details = el('details', 'skill-full');
      // Open by default while he decides, so he sees exactly what Claude will follow.
      if (p.state === 'pending' || (validId && openIds.indexOf(id) !== -1)) details.open = true;
      var summaryEl = el('summary');
      details.appendChild(summaryEl);
      details.appendChild(dirAuto(el('pre', 'skill-body', body)));
      // The words follow the state: "Hide" while open, "Show" while closed.
      var label = function () { summaryEl.textContent = details.open ? 'Hide the full skill' : 'Show the full skill'; };
      label();
      details.addEventListener('toggle', function () {
        label();
        if (validId) rememberOpenSkill(id, details.open);
      });
      li.appendChild(details);
    }

    if (!revising && p.state === 'pending' && validId) {
      var waiting = el('p', 'skill-waiting');
      waiting.setAttribute('role', 'status');
      var actions = el('div', 'skill-actions');
      actions.appendChild(actionLink('accept', id, 'Add this skill', 'btn btn--primary', title, li, waiting));
      actions.appendChild(actionLink('edit', id, 'Ask Claude to change it', 'btn btn--secondary', title, li, waiting));
      actions.appendChild(actionLink('dismiss', id, 'Not now', 'btn btn--quiet', title, li, waiting));
      li.appendChild(actions);
      li.appendChild(waiting);
    }
    return li;
  }

  function actionLink(action, id, label, cls, title, card, waiting) {
    var a = el('a', cls);
    a.href = 'briefingdash://' + action + '?' + tokenParam() + 'id=' + id; // id already matched ^s_[a-z0-9]+$
    a.appendChild(document.createTextNode(label));
    a.appendChild(el('span', 'visually-hidden', ': ' + title));
    a.addEventListener('click', function () {
      waiting.textContent = 'Waiting for your confirmation';
      card.classList.add('is-waiting');
      scheduleReload(CONFIRM_RELOAD_MS);
    });
    return a;
  }

  // Lists of ids kept in the page memory: skills he left open, drafts and messages he closed, lists he
  // expanded. A reload reads them back, so it does not change what he sees.
  function readIds(key) {
    try {
      var v = JSON.parse(storeGet(key) || '[]');
      return Array.isArray(v) ? v.filter(function (x) { return typeof x === 'string'; }) : [];
    } catch (e) {
      return [];
    }
  }

  function rememberId(key, id, on, max) {
    var ids = readIds(key).filter(function (x) { return x !== id; });
    if (on) ids.push(id);
    storeSet(key, JSON.stringify(ids.slice(-(max || 20))));
  }

  function readOpenSkills() {
    return readIds(OPEN_KEY);
  }

  function rememberOpenSkill(id, open) {
    rememberId(OPEN_KEY, id, open);
  }

  // A ready draft or an access-request message: open, unless he closed it (contract section 32).
  function openUnlessClosed(det, key) {
    det.open = readIds(CLOSED_KEY).indexOf(key) === -1;
    det.addEventListener('toggle', function () { rememberId(CLOSED_KEY, key, !det.open, CLOSED_MAX); });
  }

  /* ---------- shared pieces ---------- */

  // `action` ({label, aria, key, run}) adds a button to the header, only when edits are on.
  function section(id, title, count, note, action) {
    var card = el('section', 'card');
    card.id = id;
    card.setAttribute('aria-labelledby', id + '-title');
    var h = el('h2', 'card-title');
    h.id = id + '-title';
    h.appendChild(document.createTextNode(title));
    if (typeof count === 'number' && count > 0) {
      h.appendChild(document.createTextNode(' '));
      h.appendChild(el('span', 'card-count num', String(count)));
    }
    if (action && canEdit()) {
      var head = el('div', 'card-head');
      head.appendChild(h);
      var add = smallButton(action.label, null, action.key, action.run);
      add.setAttribute('aria-label', action.aria);
      head.appendChild(add);
      card.appendChild(head);
    } else {
      card.appendChild(h);
    }
    if (note) card.appendChild(el('p', 'card-note', note));
    return card;
  }

  function empty(text) {
    return el('p', 'empty', text);
  }

  // Renders the first `cap` entries; returns a "Show N more" button for the rest, or null. `key` names the
  // list in the page memory: once he chose "Show N more", a reload shows the whole list again.
  function cappedList(list, entries, renderRow, cap, key) {
    var all = key && readIds(SHOWN_KEY).indexOf(key) !== -1;
    entries.slice(0, all ? entries.length : cap).forEach(function (e) { list.appendChild(renderRow(e)); });
    if (all || entries.length <= cap) return null;
    var rest = entries.slice(cap);
    var btn = el('button', 'more-button', 'Show ' + rest.length + ' more');
    btn.type = 'button';
    btn.addEventListener('click', function () {
      if (key) rememberId(SHOWN_KEY, key, true);
      var first = null;
      rest.forEach(function (e) {
        var row = renderRow(e);
        if (!first) first = row;
        list.appendChild(row);
      });
      if (btn.parentNode) btn.parentNode.removeChild(btn);
      if (first) {
        // A table entry is a <tbody>: focus its title, which a screen reader reads as the row's name.
        var target = first.tagName === 'TBODY' ? (first.querySelector('.row-title') || first) : first;
        target.setAttribute('tabindex', '-1');
        target.focus();
      }
    });
    return btn;
  }

  function appendMore(card, btn) {
    if (btn) card.appendChild(btn);
  }

  function appendTextList(parent, heading, values, listTag) {
    var list = arr(values).map(str).filter(Boolean);
    if (!list.length) return;
    parent.appendChild(el('h4', 'sub-title', heading));
    var ul = el(listTag, listTag === 'ol' ? 'steps' : 'bullets');
    list.forEach(function (v) { ul.appendChild(dirAuto(el('li', null, v))); });
    parent.appendChild(ul);
  }

  function appendEvidence(parent, evidence, heading) {
    var refs = arr(evidence).map(obj).filter(function (e) { return str(e.label) || safeHttps(e.link); });
    if (!refs.length) return;
    var wrap = el('div', 'evidence');
    wrap.appendChild(el('span', 'evidence-label', heading + ':'));
    var ul = el('ul', 'evidence-list');
    refs.forEach(function (e) {
      var li = el('li');
      var label = str(e.label) || (CALENDAR_SOURCES[e.source] ? 'Open in Calendar' : linkText(e));
      var link = extLink(e.link, label, 'link', true);
      li.appendChild(link || dirAuto(el('span', 'evidence-text', label)));
      ul.appendChild(li);
    });
    wrap.appendChild(ul);
    parent.appendChild(wrap);
  }

  function metaItem(meta, text, keep) {
    var span = el('span', keep ? 'meta-item meta-item--keep' : 'meta-item', text);
    meta.appendChild(span);
    return span;
  }

  function fromItem(meta, from) {
    var span = metaItem(meta);
    span.appendChild(document.createTextNode('From '));
    span.appendChild(dirAuto(el('span', null, from)));
  }

  // Slack items link to the message in Slack, everything else to the email.
  function linkText(it) { return obj(it).source === 'slack' ? 'Open in Slack' : 'Open email'; }

  function addLink(meta, url, text) {
    var a = extLink(url, text, 'link');
    if (a) metaItem(meta, null, true).appendChild(a);
  }

  function ownerNode(owner) {
    if (owner.toLowerCase() === 'you') return el('strong', 'owner-you', 'You');
    return dirAuto(el('span', null, owner));
  }

  function tag(text, tone, iconName) {
    var t = el('span', 'tag tag--' + tone);
    if (iconName) t.appendChild(icon(iconName));
    t.appendChild(el('span', null, text));
    return t;
  }

  function safeHttps(url) {
    if (typeof url !== 'string') return null;
    var u = url.trim();
    if (u.indexOf('https://') !== 0 || u.length <= 8) return null;
    if (/[\s"'<>\\\u0000-\u001f\u007f]/.test(u)) return null;
    return u;
  }

  function extLink(url, text, cls, textDirAuto) {
    var safe = safeHttps(url);
    if (!safe) return null;
    var a = el('a', cls || 'link');
    a.href = safe;
    a.target = '_blank';
    a.rel = 'noopener noreferrer';
    var label = el('span', null, text);
    if (textDirAuto) label.dir = 'auto';
    a.appendChild(label);
    a.appendChild(el('span', 'visually-hidden', ' (opens in a new tab)'));
    return a;
  }

  /* ---------- edits (contract section 16) ---------- */

  function canEdit() {
    return token !== '';
  }

  function tokenParam() {
    return token ? 't=' + token + '&' : '';
  }

  function validEditId(id) {
    return typeof id === 'string' && EDIT_ID_RE.test(id);
  }

  function readPending() {
    try {
      var v = JSON.parse(sessionStorage.getItem(PENDING_KEY) || 'null');
      return v && typeof v.seq === 'number' && typeof v.at === 'number' ? v : null;
    } catch (e) {
      return null;
    }
  }

  function clearPending() {
    try { sessionStorage.removeItem(PENDING_KEY); } catch (e) { /* storage off */ }
  }

  // Decides whether a sent change is still waiting for the Helper (section 16).
  function checkPending() {
    editWaiting = false;
    var p = readPending();
    if (!p) return;
    if (editSeq > p.seq) {
      clearPending();
    } else if (Date.now() - p.at > EDIT_WAIT_MS) {
      clearPending();
      editTimedOut = true;
    } else {
      editWaiting = true;
    }
  }

  function renderEditStatus() {
    var old = byId('edit-status');
    if (old && old.parentNode) old.parentNode.removeChild(old);
    var text = editWaiting ? 'Confirm in the Briefing Helper window'
      : (editTimedOut ? 'No confirmation arrived, so nothing was changed.' : '');
    if (!text) return;
    var n = notice('info', text);
    n.id = 'edit-status';
    n.setAttribute('role', 'status');
    byId('notices').appendChild(n);
  }

  // Builds the change URL and hands it to the Helper like the other links. False when it is too long.
  function sendChange(payload) {
    var url = 'briefingdash://change?' + tokenParam() + 'd=' + encodeURIComponent(JSON.stringify(payload));
    if (url.length > CHANGE_URL_MAX) return false;
    var stored = true;
    try {
      sessionStorage.setItem(PENDING_KEY, JSON.stringify({ seq: editSeq, at: Date.now() }));
    } catch (e) {
      stored = false;
    }
    editWaiting = true;
    editTimedOut = false;
    renderEditStatus();
    scheduleReload(stored ? EDIT_POLL_MS : CONFIRM_RELOAD_MS);
    window.location.href = url;
    return true;
  }

  function smallButton(text, hiddenSuffix, key, run) {
    var b = el('button', 'btn-small', text);
    b.type = 'button';
    if (hiddenSuffix) b.appendChild(el('span', 'visually-hidden', ': ' + hiddenSuffix));
    if (key) b.setAttribute('data-edit-key', key);
    b.addEventListener('click', function () { run(b); });
    return b;
  }

  // A row's line of buttons, with the "Copied" message (`live`) last. Null when there is no button.
  function toolsLine(buttons, live) {
    if (!buttons.length) return null;
    var p = el('p', live ? 'row-tools access-actions' : 'row-tools');
    buttons.forEach(function (b) { p.appendChild(b); });
    if (live) p.appendChild(live);
    if (!hasVisibleButton(p)) p.hidden = true;
    return p;
  }

  function toolsRow(parent, buttons, live) {
    var p = toolsLine(buttons, live);
    if (p) parent.appendChild(p);
  }

  function editTags(meta, it) {
    if (it.origin === 'user') metaItem(meta, null, true).appendChild(tag('Added by you', 'accent'));
    else if (arr(it.locked).length) metaItem(meta, null, true).appendChild(tag('Edited', 'neutral'));
  }

  // `first`: buttons that go before Edit on the same line ("Open draft", "Copy draft", "Make draft").
  function itemTools(body, it, first, live) {
    var buttons = (first || []).slice();
    var edit = editButton(it);
    if (edit) buttons.push(edit);
    toolsRow(body, buttons, live);
  }

  // The row's Edit, only with a page token.
  function editButton(it) {
    if (!canEdit() || !validEditId(it.id)) return null;
    return smallButton('Edit', str(it.title) || 'item', 'item:' + it.id, function () {
      openItemDialog({ item: it, openerKey: 'item:' + it.id });
    });
  }

  function findingTools(li, f) {
    if (!canEdit() || !validEditId(f.id)) return;
    toolsRow(li, [smallButton('Remove', str(f.title) || 'finding', 'finding:' + f.id, function () {
      sendChange({ op: 'remove_finding', id: f.id });
    })]);
  }

  function restoreFocus(key) {
    if (!key) return;
    var nodes = document.querySelectorAll('[data-edit-key]');
    for (var i = 0; i < nodes.length; i++) {
      if (nodes[i].getAttribute('data-edit-key') === key) {
        nodes[i].focus();
        return;
      }
    }
  }

  // A native <dialog> with an empty field list, an error line, an action row and the note about mail.
  function buildDialog(titleText, openerKey, noteText) {
    var uid = 'dlg' + (++fieldCounter);
    var dlg = el('dialog', 'edit-dialog');
    dlg.setAttribute('aria-labelledby', uid + '-title');
    var form = el('form', 'edit-form');
    var h = el('h2', 'edit-title', titleText);
    h.id = uid + '-title';
    form.appendChild(h);
    var fields = el('div', 'edit-fields');
    form.appendChild(fields);
    var err = el('p', 'edit-error');
    err.setAttribute('role', 'alert');
    form.appendChild(err);
    var actions = el('div', 'edit-actions');
    form.appendChild(actions);
    form.appendChild(el('p', 'edit-note', noteText || 'Changes stay on this page. Your mail and calendar are not changed.'));
    dlg.appendChild(form);
    document.body.appendChild(dlg);
    dlg.addEventListener('close', function () {
      if (dlg.parentNode) dlg.parentNode.removeChild(dlg);
      restoreFocus(openerKey);
    });
    return { dlg: dlg, form: form, fields: fields, err: err, actions: actions, uid: uid };
  }

  function addField(ctl, name, label, type, opts) {
    opts = opts || {};
    var id = ctl.uid + '-' + name;
    var wrap = el('div', type === 'checkbox' ? 'field field--check' : 'field');
    var input;
    if (type === 'textarea') {
      input = el('textarea');
      input.rows = 3;
    } else if (type === 'select') {
      input = el('select');
      opts.options.forEach(function (o) {
        var op = el('option', null, o[1]);
        op.value = o[0];
        input.appendChild(op);
      });
    } else {
      input = el('input');
      input.type = type;
    }
    input.id = id;
    input.name = name;
    if (opts.max) input.maxLength = opts.max;
    if (opts.required) input.required = true;
    if (type === 'checkbox') input.checked = opts.value === true;
    else if (opts.value !== undefined && opts.value !== null) input.value = opts.value;
    if (type === 'text' || type === 'textarea') input.dir = 'auto';
    var lab = el('label', null, label);
    lab.htmlFor = id;
    if (type === 'checkbox') {
      wrap.appendChild(input);
      wrap.appendChild(lab);
    } else {
      wrap.appendChild(lab);
      wrap.appendChild(input);
    }
    (opts.parent || ctl.fields).appendChild(wrap);
    return input;
  }

  function fieldRow(ctl) {
    var row = el('div', 'field-row');
    ctl.fields.appendChild(row);
    return row;
  }

  function addAction(ctl, text, cls, type, run) {
    var b = el('button', 'btn ' + cls, text);
    b.type = type;
    if (run) b.addEventListener('click', run);
    ctl.actions.appendChild(b);
    return b;
  }

  function finishDialog(ctl, firstInput, build, extra, saveLabel) {
    addAction(ctl, saveLabel || 'Save', 'btn--primary', 'submit');
    addAction(ctl, 'Cancel', 'btn--secondary', 'button', function () { ctl.dlg.close(); });
    (extra || []).forEach(function (x) {
      addAction(ctl, x.label, x.cls, 'button', function () {
        if (sendChange(x.payload)) ctl.dlg.close();
        else ctl.err.textContent = 'This change is too long to send.';
      });
    });
    ctl.form.addEventListener('submit', function (e) {
      e.preventDefault();
      var payload = build();
      if (typeof payload === 'string') {
        ctl.err.textContent = payload;
        return;
      }
      if (!sendChange(payload)) {
        ctl.err.textContent = 'This change is too long to send. Shorten the text and try again.';
        return;
      }
      ctl.dlg.close();
    });
    ctl.dlg.showModal();
    firstInput.focus();
  }

  /* ---------- settings (contract section 17) ---------- */

  var PREF_EMAIL_RE = /^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/;
  var PREF_DOMAIN_RE = /^@?[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/;
  var PREF_CONTROL_RE = new RegExp('[\\u0000-\\u001F\\u007F-\\u009F\\u2028\\u2029]');
  var PREF_CONTROL_NL_RE = new RegExp('[\\u0000-\\u0009\\u000B-\\u001F\\u007F-\\u009F\\u2028\\u2029]');
  var OWN_MAX = 1000;
  // Only the keys the page shows; meetings_days_ahead and due_soon_days stay in the store (section 17).
  var FALLBACK_SETTINGS = {
    refresh_hours: [], max_full_reads: 15,
    important_people: [], flag_topics: [], ignore_senders: [], own_instructions: '', outlook_web_full: false
  };

  // The effective settings and the defaults from the data, with a safe fallback for older data files.
  function readSettings(data) {
    var s = obj(data.settings);
    var prefs = obj(s.prefs);
    var out = {};
    Object.keys(FALLBACK_SETTINGS).forEach(function (k) {
      var v = prefs[k];
      var f = FALLBACK_SETTINGS[k];
      var ok = Array.isArray(f) ? Array.isArray(v) : typeof v === typeof f;
      out[k] = ok ? v : (k === 'refresh_hours' ? arr(obj(obj(data.status).schedule).hours) : f);
    });
    var defaults = {};
    var d = obj(s.defaults);
    Object.keys(FALLBACK_SETTINGS).forEach(function (k) { defaults[k] = d[k] !== undefined ? d[k] : FALLBACK_SETTINGS[k]; });
    return { prefs: out, defaults: defaults };
  }

  function sameValue(a, b) {
    return JSON.stringify(a) === JSON.stringify(b);
  }

  // The lines of a textarea as a clean list: trimmed, empty lines dropped, repeats (any case) dropped.
  function linesOf(text) {
    var seen = {};
    return String(text).split(/\r\n|\r|\n/).map(function (l) { return l.trim(); }).filter(function (l) {
      if (!l || seen[l.toLowerCase()]) return false;
      seen[l.toLowerCase()] = true;
      return true;
    });
  }

  function openSettingsDialog() {
    var cur = settings.prefs;
    var ctl = buildDialog('Settings', 'settings', 'These settings only change what Claude looks for. Your mail and calendar are not changed.');
    ctl.dlg.classList.add('settings-dialog');
    ctl.form.noValidate = true;   // the checks below say what is wrong in plain words
    var f = {};
    var hours = {};
    cur.refresh_hours.forEach(function (h) { hours[h] = true; });

    var g1 = el('fieldset', 'settings-group');
    g1.appendChild(el('legend', null, 'Schedule and limits'));
    ctl.fields.appendChild(g1);

    var times = el('div', 'field');
    var tl = el('p', 'field-label', 'Update times');
    tl.id = ctl.uid + '-times-label';
    times.appendChild(tl);
    var grid = el('div', 'hour-grid');
    grid.setAttribute('role', 'group');
    grid.setAttribute('aria-labelledby', tl.id);
    var hourBtns = [];
    for (var h = 0; h < 24; h++) {
      (function (hr) {
        var b = el('button', 'hour-btn num', pad2(hr) + ':00');
        b.type = 'button';
        b.setAttribute('aria-pressed', hours[hr] === true ? 'true' : 'false');
        b.addEventListener('click', function () {
          b.setAttribute('aria-pressed', b.getAttribute('aria-pressed') === 'true' ? 'false' : 'true');
        });
        hourBtns.push({ hour: hr, node: b });
        grid.appendChild(b);
      })(h);
    }
    times.appendChild(grid);
    times.appendChild(el('p', 'field-hint', 'Claude checks your mail at the times that are on. Pick at least one.'));
    g1.appendChild(times);

    f.max_full_reads = addField(ctl, 'max_full_reads', 'Emails Claude reads in full per update', 'number',
      { parent: g1, value: cur.max_full_reads });
    f.max_full_reads.min = '5';
    f.max_full_reads.max = '50';
    g1.lastChild.appendChild(el('p', 'field-hint', 'More finds more, but uses more of your Claude plan.'));

    var outlook = el('fieldset', 'settings-group');
    outlook.appendChild(el('legend', null, 'Outlook Web'));
    ctl.fields.appendChild(outlook);
    f.outlook_web_full = addField(ctl, 'outlook_web_full', 'Read full messages from Outlook Web in Chrome', 'checkbox',
      { parent: outlook, value: cur.outlook_web_full });
    var outlookHint = el('p', 'field-hint', 'In Outlook Web, go to Settings → Mail → Message handling → Mark as read. ' +
      'Choose “Don’t automatically mark items as read” and set read receipts to “Never send a response”. ' +
      'Save before turning this on, then leave the inbox open with the reading pane on.');
    outlookHint.id = ctl.uid + '-outlook-web-help';
    outlook.appendChild(outlookHint);
    f.outlook_web_full.setAttribute('aria-describedby', outlookHint.id);

    var g2 = el('fieldset', 'settings-group');
    g2.appendChild(el('legend', null, 'What matters to you'));
    ctl.fields.appendChild(g2);
    f.important_people = addField(ctl, 'important_people', 'People who matter (one per line, a name or an email)', 'textarea',
      { parent: g2, value: cur.important_people.join('\n') });
    f.flag_topics = addField(ctl, 'flag_topics', 'Topics to always flag (one per line)', 'textarea',
      { parent: g2, value: cur.flag_topics.join('\n') });
    f.ignore_senders = addField(ctl, 'ignore_senders', 'Senders or domains to ignore (one per line, like news@example.com or example.org)', 'textarea',
      { parent: g2, value: cur.ignore_senders.join('\n') });
    f.own_instructions = addField(ctl, 'own_instructions', 'Your own instructions to Claude', 'textarea',
      { parent: g2, value: cur.own_instructions });
    f.own_instructions.rows = 5;
    var count = el('p', 'field-hint num');
    count.setAttribute('aria-live', 'polite');
    function showCount() {
      var n = Array.from(f.own_instructions.value).length;
      count.textContent = n + ' of ' + OWN_MAX + ' characters';
      count.classList.toggle('field-hint--bad', n > OWN_MAX);
    }
    f.own_instructions.addEventListener('input', showCount);
    showCount();
    var ownWrap = f.own_instructions.parentNode;
    ownWrap.appendChild(count);
    ownWrap.appendChild(el('p', 'field-hint', 'Claude follows this when it fits. It can’t make Claude send, reply, change or delete anything.'));

    addFactsGroup(ctl);

    var allFields = [f.max_full_reads, f.important_people,
      f.flag_topics, f.ignore_senders, f.own_instructions];

    // Marks the field and moves focus there; returns the sentence for the error line.
    function bad(node, msg) {
      node.setAttribute('aria-invalid', 'true');
      node.focus();
      return msg;
    }

    function build() {
      allFields.forEach(function (n) { n.removeAttribute('aria-invalid'); });
      var out = {};
      var on = hourBtns.filter(function (x) { return x.node.getAttribute('aria-pressed') === 'true'; })
        .map(function (x) { return x.hour; });
      if (!on.length) return bad(hourBtns[0].node, 'Pick at least one update time.');
      if (!sameValue(on, cur.refresh_hours)) out.refresh_hours = on;

      var nums = [
        [f.max_full_reads, 'max_full_reads', 5, 50, 'Emails read in full']
      ];
      for (var i = 0; i < nums.length; i++) {
        var n = nums[i];
        var raw = n[0].value.trim();
        var v = /^\d{1,3}$/.test(raw) ? parseInt(raw, 10) : NaN;
        if (isNaN(v) || v < n[2] || v > n[3]) return bad(n[0], n[4] + ' must be a whole number from ' + n[2] + ' to ' + n[3] + '.');
        if (v !== cur[n[1]]) out[n[1]] = v;
      }

      var lists = [
        [f.important_people, 'important_people', 30, 'People who matter'],
        [f.flag_topics, 'flag_topics', 30, 'Topics'],
        [f.ignore_senders, 'ignore_senders', 50, 'Ignored senders']
      ];
      for (var j = 0; j < lists.length; j++) {
        var l = lists[j];
        var list = linesOf(l[0].value);
        if (list.length > l[2]) return bad(l[0], l[3] + ' can have at most ' + l[2] + ' lines.');
        for (var k = 0; k < list.length; k++) {
          if (PREF_CONTROL_RE.test(list[k])) return bad(l[0], l[3] + ' has characters that are not allowed.');
          if (Array.from(list[k]).length > 80) return bad(l[0], 'Each line in ' + l[3] + ' can be at most 80 characters.');
          if (l[1] === 'ignore_senders') {
            if (PREF_EMAIL_RE.test(list[k])) continue;
            if (!PREF_DOMAIN_RE.test(list[k])) return bad(l[0], 'Not an email address or a domain: ' + list[k].slice(0, 40));
            list[k] = list[k].replace(/^@/, '');
          }
        }
        if (!sameValue(list, cur[l[1]])) out[l[1]] = list;
      }

      var own = f.own_instructions.value.trim().replace(/\r\n?/g, '\n');
      if (PREF_CONTROL_NL_RE.test(own)) return bad(f.own_instructions, 'Your instructions have characters that are not allowed.');
      if (Array.from(own).length > OWN_MAX) return bad(f.own_instructions, 'Your instructions are too long (at most ' + OWN_MAX + ' characters).');
      if (own !== cur.own_instructions) out.own_instructions = own;
      if (f.outlook_web_full.checked !== cur.outlook_web_full) out.outlook_web_full = f.outlook_web_full.checked;

      if (!Object.keys(out).length) return 'Nothing is changed yet.';
      return { op: 'settings', prefs: out };
    }

    finishDialog(ctl, hourBtns[0].node, build, [
      { label: 'Reset to defaults', cls: 'btn--quiet', payload: { op: 'reset_settings' } }
    ]);
  }

  // "What Claude remembers for drafts" (contract section 28): each detail he gave, with Remove. Remove sends
  // forget_fact for that one and closes Settings, like "Reset to defaults": the Helper asks first.
  function addFactsGroup(ctl) {
    var group = el('fieldset', 'settings-group');
    group.appendChild(el('legend', null, 'What Claude remembers for drafts'));
    ctl.fields.appendChild(group);
    if (!facts.length) {
      group.appendChild(el('p', 'field-hint', 'Nothing yet. Details you give for a draft are kept here.'));
      return;
    }
    group.appendChild(el('p', 'field-hint', 'Claude uses these in drafts when they fit.'));
    var list = el('ul', 'fact-list');
    facts.forEach(function (fact) {
      var li = el('li', 'fact');
      var text = el('div', 'fact-text');
      var main = el('p', 'fact-main');
      main.appendChild(dirAuto(el('strong', null, str(fact.label))));
      main.appendChild(document.createTextNode(': '));
      main.appendChild(dirAuto(el('span', null, str(fact.value))));
      text.appendChild(main);
      var about = str(fact.about);
      if (about) {
        var from = el('p', 'fact-about');
        from.appendChild(document.createTextNode('First given for: '));
        from.appendChild(dirAuto(el('span', null, about)));
        text.appendChild(from);
      }
      li.appendChild(text);
      li.appendChild(smallButton('Remove', str(fact.label) + ': ' + str(fact.value), null, function () {
        if (sendChange({ op: 'forget_fact', id: str(fact.id) })) ctl.dlg.close();
        else ctl.err.textContent = 'This change is too long to send.';
      }));
      list.appendChild(li);
    });
    group.appendChild(list);
  }

  // Words he reads: one word per thing, so an action item is always "to do" (contract section 21).
  var KIND_NAMES = { deadline: 'deadline', action_item: 'to do', decision: 'decision', important_email: 'important email', access_request: 'access request' };
  var LEVEL_OPTIONS = [['high', 'High'], ['medium', 'Medium'], ['low', 'Low']];

  var ANSWER_OPTIONS = [['', 'None'], ['accepted', 'Accepted'], ['declined', 'Declined']];

  // Add (no o.item) or edit one access request (contract section 19).
  function openAccessDialog(o) {
    var it = o.item || null;
    var adding = !it;
    var ctl = buildDialog(adding ? 'Add an access request' : 'Edit this access request', o.openerKey,
      'Changes stay on this page. Your mail and calendar are not changed. Links are removed from the message.');
    var f = {};
    f.title = addField(ctl, 'title', 'What access, for whom', 'text', { max: 140, required: true, value: adding ? '' : str(it.title) });
    var row = fieldRow(ctl);
    f.name = addField(ctl, 'send_to_name', 'Send to: name', 'text', { parent: row, max: 80, value: adding ? '' : str(it.send_to_name) });
    f.email = addField(ctl, 'send_to_email', 'Send to: address', 'text', { parent: row, max: 120, value: adding ? '' : str(it.send_to_email) });
    f.email.setAttribute('inputmode', 'email');
    f.email.setAttribute('autocomplete', 'off');
    f.email.dir = 'ltr';
    f.subject = addField(ctl, 'draft_subject', 'Message subject', 'text', { max: 120, required: true, value: adding ? '' : str(it.draft_subject) });
    f.body = addField(ctl, 'draft_body', 'Message', 'textarea', { max: 600, required: true, value: adding ? '' : str(it.draft_body) });
    f.body.rows = 6;
    if (adding) {
      f.summary = addField(ctl, 'summary', 'Notes', 'textarea', { max: 400, value: '' });
    } else {
      var answer = str(it.answer);
      var options = ANSWER_OPTIONS.slice();
      if (answer === 'answered') options.push(['answered', 'Answered (check the reply)']);
      f.sent = addField(ctl, 'sent', 'I sent it', 'checkbox', { value: !!parseIso(it.sent_at) });
      f.answer = addField(ctl, 'answer', 'Answer', 'select', { options: options, value: answer });
    }

    function build() {
      var title = f.title.value.trim();
      var email = f.email.value.trim();
      var subject = f.subject.value.trim();
      var text = f.body.value.trim();
      if (!title) return 'Write what access and for whom.';
      if (email && !validAddress(email)) return 'That is not a valid email address.';
      if (!subject) return 'Write a subject for the message.';
      if (!text) return 'Write the message.';
      if (adding) {
        var p = { op: 'add_item', kind: 'access_request', title: title, draft_subject: subject, draft_body: text };
        if (f.name.value.trim()) p.send_to_name = f.name.value.trim();
        if (email) p.send_to_email = email;
        if (f.summary.value.trim()) p.summary = f.summary.value.trim();
        return p;
      }
      var fields = {};
      var n = 0;
      function change(k, now, was) {
        if (now !== was) {
          fields[k] = now;
          n++;
        }
      }
      change('title', title, str(it.title));
      change('send_to_name', f.name.value.trim(), str(it.send_to_name));
      change('send_to_email', email, str(it.send_to_email));
      change('draft_subject', subject, str(it.draft_subject));
      change('draft_body', text, str(it.draft_body));
      change('sent', f.sent.checked, !!parseIso(it.sent_at));
      change('answer', f.answer.value, str(it.answer));
      if (!n) return 'Nothing is changed yet.';
      return { op: 'edit_item', id: it.id, fields: fields };
    }

    var extra = adding ? [] : [
      { label: 'Mark done', cls: 'btn--secondary', payload: { op: 'edit_item', id: it.id, fields: { status: 'done' } } },
      { label: 'Remove', cls: 'btn--quiet', payload: { op: 'remove_item', id: it.id } }
    ];
    finishDialog(ctl, f.title, build, extra);
  }

  // o.item: edit that item. Otherwise o.kind is 'dated' (deadline or to do) or 'decision'.
  function openItemDialog(o) {
    var it = o.item || null;
    if (it && it.kind === 'access_request') { openAccessDialog(o); return; }
    var adding = !it;
    var kind = adding ? (o.kind === 'decision' ? 'decision' : 'deadline') : it.kind;
    var dated = kind === 'deadline' || kind === 'action_item';
    var heading = adding ? (dated ? 'Add a deadline or to do' : 'Add a decision')
      : 'Edit this ' + (KIND_NAMES[kind] || 'item');
    var ctl = buildDialog(heading, o.openerKey);
    var f = {};
    if (dated) {
      f.kind = addField(ctl, 'kind', 'Type', 'select', { options: [['deadline', 'Deadline'], ['action_item', 'To do']], value: kind });
    }
    f.title = addField(ctl, 'title', 'Title', 'text', { max: 140, required: true, value: adding ? '' : str(it.title) });
    if (dated) {
      var row = fieldRow(ctl);
      f.due_date = addField(ctl, 'due_date', 'Due date', 'date', { parent: row, value: adding ? '' : str(it.due_date), required: kind === 'deadline' });
      f.due_time = addField(ctl, 'due_time', 'Due time', 'time', { parent: row, value: adding ? '' : str(it.due_time) });
      f.owner = addField(ctl, 'owner', 'Owner', 'text', { max: 80, value: adding ? '' : str(it.owner) });
      f.kind.addEventListener('change', function () { f.due_date.required = f.kind.value === 'deadline'; });
    }
    f.importance = addField(ctl, 'importance', 'Importance', 'select', { options: LEVEL_OPTIONS, value: adding ? 'medium' : (str(it.importance) || 'medium') });
    f.summary = addField(ctl, 'summary', 'Notes', 'textarea', { max: 400, value: adding ? '' : str(it.summary) });
    // A decision gets the box only while it waits for his reply, so he can clear it (section 21).
    if (!adding && (kind !== 'decision' || it.needs_reply === true)) {
      f.needs_reply = addField(ctl, 'needs_reply', 'Waiting for your reply', 'checkbox', { value: it.needs_reply === true });
    }

    function build() {
      var title = f.title.value.trim();
      if (!title) return 'Write a title.';
      if (dated && f.kind.value === 'deadline' && !f.due_date.value) return 'A deadline needs a due date.';
      if (adding) {
        var p = { op: 'add_item', kind: dated ? f.kind.value : 'decision', title: title, importance: f.importance.value };
        if (dated) {
          if (f.due_date.value) p.due_date = f.due_date.value;
          if (f.due_time.value) p.due_time = f.due_time.value;
          if (f.owner.value.trim()) p.owner = f.owner.value.trim();
        }
        if (f.summary.value.trim()) p.summary = f.summary.value.trim();
        return p;
      }
      var fields = {};
      var n = 0;
      function change(k, now, was) {
        if (now !== was) {
          fields[k] = now;
          n++;
        }
      }
      change('title', title, str(it.title));
      if (dated) {
        change('kind', f.kind.value, kind);
        change('due_date', f.due_date.value || null, str(it.due_date) || null);
        change('due_time', f.due_time.value || null, str(it.due_time) || null);
        change('owner', f.owner.value.trim() || null, str(it.owner) || null);
      }
      change('importance', f.importance.value, str(it.importance) || 'medium');
      change('summary', f.summary.value.trim(), str(it.summary));
      if (f.needs_reply) change('needs_reply', f.needs_reply.checked, it.needs_reply === true);
      if (!n) return 'Nothing is changed yet.';
      return { op: 'edit_item', id: it.id, fields: fields };
    }

    var extra = adding ? [] : [
      { label: 'Mark done', cls: 'btn--secondary', payload: { op: 'edit_item', id: it.id, fields: { status: 'done' } } },
      { label: 'Remove', cls: 'btn--quiet', payload: { op: 'remove_item', id: it.id } }
    ];
    finishDialog(ctl, f.kind || f.title, build, extra);
  }

  // "Add" on Needs you: he picks what to add, then the usual add dialog opens. The buttons close this
  // one and act at once, without waiting for its close event (seen to arrive late, or not at all);
  // the event handles only Esc. Cancel and Esc put focus back on "Add".
  function openAddChooser() {
    var key = 'add:needs';
    var uid = 'dlg' + (++fieldCounter);
    var dlg = el('dialog', 'edit-dialog add-chooser');
    dlg.setAttribute('aria-labelledby', uid + '-title');
    var h = el('h2', 'edit-title', 'What do you want to add?');
    h.id = uid + '-title';
    dlg.appendChild(h);
    var done = false;
    function finish(next) {
      if (done) return;
      done = true;
      if (dlg.open) dlg.close();
      if (dlg.parentNode) dlg.parentNode.removeChild(dlg);
      if (next) next();
      else restoreFocus(key);
    }
    var choices = el('div', 'add-choices');
    function choice(label, cls, run) {
      var b = el('button', 'btn ' + cls, label);
      b.type = 'button';
      b.addEventListener('click', function () { finish(run); });
      choices.appendChild(b);
      return b;
    }
    var first = choice('Deadline or to do', 'btn--secondary', function () {
      openItemDialog({ kind: 'dated', openerKey: key });
    });
    choice('Access request', 'btn--secondary', function () { openAccessDialog({ openerKey: key }); });
    choice('Cancel', 'btn--quiet', null);
    dlg.appendChild(choices);
    document.body.appendChild(dlg);
    dlg.addEventListener('close', function () { finish(null); });
    dlg.showModal();
    first.focus();
  }

  /* ---------- icons: static shapes built with DOM calls, never from data ---------- */

  var ICONS = {
    warning: [['path', 'M8 1.9 14.6 13.6H1.4Z'], ['path', 'M8 6.2v3.3'], ['dot', 8, 11.5]],
    error: [['path', 'M5.3 1.75h5.4l3.55 3.55v5.4l-3.55 3.55H5.3L1.75 10.7V5.3Z'], ['path', 'M8 4.7v3.9'], ['dot', 8, 11]],
    info: [['circle', 8, 8, 6.25], ['path', 'M8 7.3v3.9'], ['dot', 8, 5.1]],
    ok: [['circle', 8, 8, 6.25], ['path', 'M5.3 8.2 7.1 10l3.6-3.9']],
    off: [['circle', 8, 8, 6.25], ['path', 'M5.2 8h5.6']],
    paused: [['circle', 8, 8, 6.25], ['path', 'M6.6 5.6v4.8'], ['path', 'M9.4 5.6v4.8']],
    unknown: [['circle', 8, 8, 6.25], ['path', 'M6.2 6.4a1.85 1.85 0 1 1 2.5 1.7c-.45.2-.7.55-.7 1v.3'], ['dot', 8, 11.2]],
    clock: [['circle', 8, 8, 6.25], ['path', 'M8 4.7V8l2.2 1.4']]
  };

  function icon(name) {
    var NS = 'http://www.w3.org/2000/svg';
    var svg = document.createElementNS(NS, 'svg');
    svg.setAttribute('viewBox', '0 0 16 16');
    svg.setAttribute('width', '16');
    svg.setAttribute('height', '16');
    svg.setAttribute('class', 'icon');
    svg.setAttribute('aria-hidden', 'true');
    svg.setAttribute('focusable', 'false');
    (ICONS[name] || ICONS.info).forEach(function (part) {
      var n;
      if (part[0] === 'path') {
        n = document.createElementNS(NS, 'path');
        n.setAttribute('d', part[1]);
        n.setAttribute('fill', 'none');
        n.setAttribute('stroke', 'currentColor');
        n.setAttribute('stroke-width', '1.5');
        n.setAttribute('stroke-linecap', 'round');
        n.setAttribute('stroke-linejoin', 'round');
      } else if (part[0] === 'circle') {
        n = document.createElementNS(NS, 'circle');
        n.setAttribute('cx', String(part[1]));
        n.setAttribute('cy', String(part[2]));
        n.setAttribute('r', String(part[3]));
        n.setAttribute('fill', 'none');
        n.setAttribute('stroke', 'currentColor');
        n.setAttribute('stroke-width', '1.5');
      } else {
        n = document.createElementNS(NS, 'circle');
        n.setAttribute('cx', String(part[1]));
        n.setAttribute('cy', String(part[2]));
        n.setAttribute('r', '0.95');
        n.setAttribute('fill', 'currentColor');
      }
      svg.appendChild(n);
    });
    return svg;
  }

  /* ---------- dates (formatted by hand so Safari and Chrome print the same thing) ---------- */

  function parseIso(v) {
    if (typeof v !== 'string' || !v) return null;
    var d = new Date(v);
    return isNaN(d.getTime()) ? null : d;
  }

  function dateMs(v) {
    var d = parseIso(v);
    return d ? d.getTime() : -Infinity;
  }

  function receivedMs(it) {
    return dateMs(it.received_at);
  }

  function parseYmd(v) {
    var m = typeof v === 'string' ? /^(\d{4})-(\d{2})-(\d{2})$/.exec(v.trim()) : null;
    if (!m) return null;
    var y = Number(m[1]);
    var mo = Number(m[2]);
    var d = Number(m[3]);
    if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
    return { y: y, m: mo, d: d };
  }

  function ymdDayNumber(o) {
    return Math.round(Date.UTC(o.y, o.m - 1, o.d) / DAY);
  }

  function localDayNumber(date) {
    return Math.round(Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()) / DAY);
  }

  function dayShortFromNumber(n) {
    var d = new Date(n * DAY);
    return DAYS_SHORT[d.getUTCDay()] + ' ' + d.getUTCDate() + ' ' + MONTHS_SHORT[d.getUTCMonth()];
  }

  function ymdShort(o) {
    return dayShortFromNumber(ymdDayNumber(o));
  }

  function validTime(v) {
    return typeof v === 'string' && /^([01]\d|2[0-3]):[0-5]\d$/.test(v.trim()) ? v.trim() : null;
  }

  function toMinutes(t) {
    return Number(t.slice(0, 2)) * 60 + Number(t.slice(3, 5));
  }

  function pad2(n) {
    return (n < 10 ? '0' : '') + n;
  }

  function hhmm(d) {
    return pad2(d.getHours()) + ':' + pad2(d.getMinutes());
  }

  function shortDate(d) {
    return DAYS_SHORT[d.getDay()] + ' ' + d.getDate() + ' ' + MONTHS_SHORT[d.getMonth()];
  }

  function longDate(d) {
    return DAYS_LONG[d.getDay()] + ' ' + d.getDate() + ' ' + MONTHS_LONG[d.getMonth()] + ' ' + d.getFullYear();
  }

  // "07:03" today, "yesterday 21:00", else "Sat 7 Nov 21:00".
  function whenShort(d, now) {
    var diff = localDayNumber(now) - localDayNumber(d);
    if (diff === 0) return hhmm(d);
    if (diff === 1) return 'yesterday ' + hhmm(d);
    return shortDate(d) + ' ' + hhmm(d);
  }

  // "Just now", "25 min ago", "2 h ago", "Yesterday 16:00", "Sat 10:00", "28 Oct".
  function receivedLabel(d, now) {
    var diff = now.getTime() - d.getTime();
    if (diff < MINUTE) return 'Just now';
    if (diff < HOUR) return Math.floor(diff / MINUTE) + ' min ago';
    var days = localDayNumber(now) - localDayNumber(d);
    if (days === 0) return Math.floor(diff / HOUR) + ' h ago';
    if (days === 1) return 'Yesterday ' + hhmm(d);
    if (days < 7) return DAYS_SHORT[d.getDay()] + ' ' + hhmm(d);
    return d.getDate() + ' ' + MONTHS_SHORT[d.getMonth()] + (d.getFullYear() !== now.getFullYear() ? ' ' + d.getFullYear() : '');
  }

  /* ---------- small helpers ---------- */

  function byId(id) {
    return document.getElementById(id);
  }

  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text !== undefined && text !== null) n.textContent = text;
    return n;
  }

  function dirAuto(node) {
    node.dir = 'auto';
    return node;
  }

  function clear(node) {
    while (node.firstChild) node.removeChild(node.firstChild);
    return node;
  }

  function str(v) {
    if (typeof v === 'string') return v.trim();
    if (typeof v === 'number' && isFinite(v)) return String(v);
    return '';
  }

  function arr(v) {
    return Array.isArray(v) ? v : [];
  }

  function obj(v) {
    return isPlainObject(v) ? v : {};
  }

  function isPlainObject(v) {
    return v !== null && typeof v === 'object' && !Array.isArray(v);
  }

  function importanceRank(it) {
    var r = IMPORTANCE_RANK[it.importance];
    return typeof r === 'number' ? r : 3;
  }

  function plural(n, one, many) {
    return n + ' ' + (n === 1 ? one : many);
  }

  function humanize(key) {
    var s = String(key).replace(/_/g, ' ');
    return s.charAt(0).toUpperCase() + s.slice(1);
  }

  function joinNames(names) {
    if (names.length < 2) return names.join('');
    return names.slice(0, -1).join(', ') + ' and ' + names[names.length - 1];
  }
})();
