// skills.js: repeated-work skills. Learn and revise prompts, apply their runs, accept, dismiss.
// Usage (docs/contract.md sections 6, 12 and 13):
//   osascript -l JavaScript skills.js learn-prompt  HOME NOW             prompt on stdout; exit 4 (no output) when 0 slots
//   osascript -l JavaScript skills.js apply-learn   HOME LOG NOW         exit 0, or 2 for an invalid run
//   osascript -l JavaScript skills.js learn-skipped HOME NOW             records last_learn_at when there were 0 slots
//   osascript -l JavaScript skills.js revise-prompt HOME ID NOW
//   osascript -l JavaScript skills.js apply-revise  HOME ID LOG NOW      exit 0, 2 invalid run, 3 not revising
//   osascript -l JavaScript skills.js set-state     HOME ID revising FEEDBACK_FILE NOW   exit 3 unless pending
//   osascript -l JavaScript skills.js accept        HOME ID [NOW]        prints the skill folder; exit 3 unless pending
//   osascript -l JavaScript skills.js dismiss       HOME ID [NOW]        exit 3 unless pending
//   osascript -l JavaScript skills.js title         HOME ID              prints the title; exit 1 if unknown
// Exit 1: usage, an ID that is not ^s_[a-z0-9]+$, an unknown ID, or an internal error (store untouched).
// NOW is optional for the helper's commands (accept, dismiss); it defaults to the system clock.
// Model output is untrusted: only JSON.parse, evidence refs checked against this run's tool results,
// and the only files ever written are SKILL.md and the .briefing-dashboard marker inside SKILLS_DIR.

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
var ID_RE = /^s_[a-z0-9]+$/;
var NAME_RE = /^[a-z0-9]+(-[a-z0-9]+)*$/;
var NAME_MAX = 48;
var REF_SOURCES = ['gmail', 'outlook_mail', 'google_calendar', 'outlook_calendar', 'teams'];
var MAX_OPEN = 5;              // pending (and revising) proposals at most
var DISMISS_DAYS = 90;
var MAX_EVIDENCE = 10;
var FEEDBACK_MAX = 2000;
var FEEDBACK_KEEP = 20;
var BODY_MAX = 6000;
var MARKER = '.briefing-dashboard';
var REVISE_FAILED = "Couldn't apply your change because the update didn't finish. Try again.";
var TEXT_FIELDS = ['name', 'title', 'noticed', 'frequency', 'learned', 'steps', 'needs_from_you',
  'skill_description', 'skill_body'];
var PROMPT_FIELDS = ['name', 'title', 'noticed', 'frequency', 'occurrences', 'learned', 'steps',
  'needs_from_you', 'skill_description', 'skill_body'];
var PROPOSAL_KEYS = ['id', 'name', 'title', 'noticed', 'frequency', 'occurrences', 'learned', 'steps',
  'needs_from_you', 'skill_description', 'skill_body', 'evidence', 'state', 'version', 'feedback', 'message',
  'proposed_at', 'updated_at', 'accepted_at', 'installed_path'];

function usage() {
  C.stderr('usage: skills.js learn-prompt HOME NOW | apply-learn HOME LOG NOW | learn-skipped HOME NOW\n' +
           '       skills.js revise-prompt HOME ID NOW | apply-revise HOME ID LOG NOW\n' +
           '       skills.js set-state HOME ID revising FEEDBACK_FILE NOW\n' +
           '       skills.js accept HOME ID [NOW] | dismiss HOME ID [NOW] | title HOME ID\n');
  return 1;
}

// A deliberate stop with an exit code (the store is not written).
function fail(code, msg) {
  var e = new Error(msg);
  e.exitCode = code;
  throw e;
}

function run(argv) {
  var code;
  try {
    code = main(argv || []);
  } catch (e) {
    if (e && typeof e.exitCode === 'number') {
      if (e.message) C.stderr('skills.js: ' + e.message + '\n');
      code = e.exitCode;
    } else {
      C.stderr('skills.js: internal error: ' + (e && e.message ? e.message : String(e)) +
               (e && e.line ? ' (line ' + e.line + ')' : '') + '\n');
      code = 1;
    }
  }
  C.exit(code);
}

function main(argv) {
  var a = argv.slice(1);
  switch (argv[0]) {
    case 'learn-prompt': return cmdLearnPrompt(a);
    case 'apply-learn': return cmdApplyLearn(a);
    case 'recover': return cmdRecover(a);
    case 'learn-skipped': return cmdLearnSkipped(a);
    case 'revise-prompt': return cmdRevisePrompt(a);
    case 'apply-revise': return cmdApplyRevise(a);
    case 'set-state': return cmdSetState(a);
    case 'accept': return cmdAccept(a);
    case 'dismiss': return cmdDismiss(a);
    case 'title': return cmdTitle(a);
    default: return usage();
  }
}

// ---------- small helpers ----------

function isObj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
function arr(v) { return Array.isArray(v) ? v : []; }
function cut(s, max) { return s.length > max ? Array.from(s).slice(0, max).join('') : s; }
function str(v, max) {
  if (typeof v !== 'string') return null;
  var s = v.trim();
  return s ? cut(s, max) : null;
}
function strList(v, maxItems, maxLen) {
  return arr(v).map(function (x) { return str(x, maxLen); }).filter(Boolean).slice(0, maxItems);
}
function intOrNull(v) { return typeof v === 'number' && isFinite(v) && v >= 0 ? Math.round(v) : null; }
function oneLine(v, max) {
  if (typeof v !== 'string') return '';
  return cut(v.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim(), max);
}
function timeOf(iso) { var d = C.parseISO(iso); return d ? d.getTime() : null; }

function nowArg(s) {
  var d = typeof s === 'string' ? C.parseISO(s) : null;
  if (!d) fail(1, 'NOW is not an ISO date-time');
  return d;
}

// NOW from the arguments, or the system clock (accept and dismiss come from the helper without NOW).
function optNow(s) {
  if (s === undefined || s === '') { var d = new Date(); return { iso: C.isoLocal(d), d: d }; }
  return { iso: s, d: nowArg(s) };
}

function checkId(id) {
  if (typeof id !== 'string' || !ID_RE.test(id)) fail(1, 'the proposal id must look like s_abc123');
  return id;
}

function intCfg(cfg, key, dflt, min, max) {
  var s = String(cfg[key] === undefined ? '' : cfg[key]).trim();
  if (!/^\d+$/.test(s)) return dflt;
  var n = parseInt(s, 10);
  return n >= min && n <= max ? n : dflt;
}

// Single pass, function replacement: text inserted for one placeholder is never expanded again.
function fill(tpl, vals) {
  return tpl.replace(/\{\{([A-Z_]+)\}\}/g, function (all, k) {
    return Object.prototype.hasOwnProperty.call(vals, k) ? vals[k] : all;
  });
}

function readPrompt(H, name) {
  var t = C.readText(C.paths(H).prompt(name));
  if (t === null) fail(1, 'prompt/' + name + '.md not found');
  return t;
}

// ---------- store access ----------

function shapeProposal(p) {
  var out = {};
  PROPOSAL_KEYS.forEach(function (k) { out[k] = p[k] === undefined ? null : p[k]; });
  ['learned', 'steps', 'needs_from_you', 'evidence', 'feedback'].forEach(function (k) {
    if (!Array.isArray(out[k])) out[k] = [];
  });
  if (typeof out.version !== 'number' || !isFinite(out.version) || out.version < 1) out.version = 1;
  return out;
}

function shapeSkills(store) {
  var s = isObj(store.skills) ? store.skills : {};
  store.skills = {
    last_learn_at: typeof s.last_learn_at === 'string' ? s.last_learn_at : null,
    last_learn_ok: typeof s.last_learn_ok === 'boolean' ? s.last_learn_ok : null,
    proposals: arr(s.proposals).filter(isObj).map(shapeProposal)
  };
  return store.skills;
}

// Every read and write of the store happens under the store lock (section 13).
function withStore(H, nowD, fn) {
  return C.withStoreLock(H, function () {
    var store = C.loadStore(H, nowD);
    return fn(store, shapeSkills(store));
  });
}

function byId(skills, id) {
  for (var i = 0; i < skills.proposals.length; i++) if (skills.proposals[i].id === id) return skills.proposals[i];
  return null;
}

function findOrFail(skills, id) {
  var p = byId(skills, id);
  if (!p) fail(1, 'unknown proposal ' + id);
  return p;
}

function needState(p, state) {
  if (p.state !== state) fail(3, 'proposal ' + p.id + ' is ' + p.state + ', not ' + state);
}

function isOpen(p) { return p.state === 'pending' || p.state === 'revising'; }

function dismissedAgeDays(p, nowD) {
  var t = timeOf(p.updated_at);
  return t === null ? null : (nowD.getTime() - t) / DAY;
}
function dismissedRecently(p, nowD) {
  if (p.state !== 'dismissed') return false;
  var age = dismissedAgeDays(p, nowD);
  return age === null || age <= DISMISS_DAYS;   // unknown age: keep treating it as recent
}

function openCount(skills) { return skills.proposals.filter(isOpen).length; }

function slotsFor(cfg, skills) {
  var maxNew = intCfg(cfg, 'LEARN_MAX_NEW', 2, 0, MAX_OPEN);
  return Math.max(0, Math.min(maxNew, MAX_OPEN - openCount(skills)));
}

// ---------- skill text ----------

// Body as it will be installed: no leading frontmatter, no shell-injection syntax, no control characters.
function cleanBody(text) {
  var b = String(text).replace(/\r\n?/g, '\n').replace(/[\u2028\u2029]/g, '\n');
  for (var i = 0; i < 10; i++) {
    b = b.replace(/^(?:[ \t]*\n)+/, '');
    if (!/^---[ \t]*(?:\n|$)/.test(b)) break;
    var m = /^---[ \t]*\n(?:[^\n]*\n)*?(?:---|\.\.\.)[ \t]*(?:\n|$)/.exec(b);
    b = m ? b.slice(m[0].length) : b.replace(/^---[ \t]*(?:\n|$)/, '');
  }
  // Claude Code runs !`command` and ```! blocks in a skill before Claude reads it: never from model text.
  b = b.replace(/!`/g, '! `').replace(/^([ \t]*(?:`{3,}|~{3,}))[ \t]*!/gm, '$1');
  b = b.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, '');
  return b.replace(/\s+$/, '');
}

// The description as a safe one-line YAML plain value: no newlines, no quotes, nothing YAML reads as syntax.
function yamlLine(v) {
  if (typeof v !== 'string') return '';
  var s = v.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ')
    .replace(/["'`\u2018\u2019\u201a\u201b\u201c\u201d\u201e\u201f]/g, '')
    .replace(/\s+/g, ' ')
    .replace(/:+(?=\s)/g, ' -')          // "key: value" would read as a mapping
    .replace(/:+$/, '')
    .replace(/(^|\s)#+/g, '$1')          // " #" starts a comment
    .replace(/\s+/g, ' ').trim()
    .replace(/^[-?:,\[\]{}#&*!|>%@\s]+/, '');   // indicators can't start a plain value
  s = cut(s, 1024).trim();
  if (/^(?:y|yes|n|no|true|false|on|off|null|~|[-+]?[0-9][0-9_.:eE+-]*)$/i.test(s)) return '';
  return s;
}

function skillMarkdown(folder, p, body, nowD) {
  var desc = yamlLine(p.skill_description) || yamlLine('Use for ' + (p.title || '')) || 'Use for ' + folder;
  return '---\n' +
    'name: ' + folder + '\n' +
    'description: ' + desc + '\n' +
    '---\n\n' +
    body + '\n\n' +
    '---\n' +
    'Made by Briefing Dashboard on ' + C.localDate(nowD) +
    ' from his own sent mail and meetings. Edit this file, or ask Claude to change it.\n';
}

// Validated text fields of a learn or revise proposal, or null when it is malformed.
function readFields(x) {
  if (!isObj(x)) return null;
  var name = typeof x.name === 'string' ? x.name.trim() : '';
  if (!NAME_RE.test(name) || name.length > NAME_MAX) return null;
  var title = str(x.title, 80);
  var desc = str(x.skill_description, 300);
  if (typeof x.skill_body !== 'string' || x.skill_body.length > BODY_MAX) return null;
  var body = cleanBody(x.skill_body);
  var learned = strList(x.learned, 8, 200), steps = strList(x.steps, 8, 200);
  if (!title || !desc || !body || !learned.length || !steps.length) return null;
  return {
    name: name,
    title: title,
    noticed: str(x.noticed, 400) || '',
    frequency: str(x.frequency, 80) || '',
    learned: learned,
    steps: steps,
    needs_from_you: strList(x.needs_from_you, 5, 160),
    skill_description: desc,
    skill_body: body
  };
}

// ---------- run logs ----------

function runValidity(parsed, shapeCheck) {
  if (parsed.missing) return 'The run log is missing';
  var r = parsed.result;
  if (!r) return 'No result event: the run did not finish';
  if (r.is_error !== false) return 'The run ended with an error (' + (str(r.subtype, 60) || 'unknown') + ')';
  if (!isObj(r.structured_output)) return 'No structured output';
  return shapeCheck(r.structured_output);
}

// Section 6: keep refs evidenced by their own source's connector in this run; links only when seen too.
function checkRefs(list, index) {
  var out = [], seen = {};
  arr(list).forEach(function (r) {
    if (!isObj(r)) return;
    var source = REF_SOURCES.indexOf(r.source) >= 0 ? r.source : null;
    var ref = typeof r.ref === 'string' && r.ref.trim() && r.ref.length <= 300 ? r.ref : null;
    if (!source || !ref || seen[source + '|' + ref]) return;
    var conn = C.connectorOfSource(source);
    if (!C.isEvidenced(index, conn, ref)) return;
    seen[source + '|' + ref] = true;
    out.push({ source: source, ref: ref, link: C.cleanLink(index, conn, r.link), label: str(r.label, 140) });
  });
  return out.slice(0, MAX_EVIDENCE);
}

// ---------- learn-prompt, learn-skipped ----------

function knownDigest(skills, nowD) {
  var lines = skills.proposals.filter(function (p) {
    return ID_RE.test(String(p.id)) && (isOpen(p) || p.state === 'accepted' || dismissedRecently(p, nowD));
  }).map(function (p) {
    return '- ' + p.id + ' | ' + p.state + ' | ' + oneLine(p.name, 60) + ' | ' + oneLine(p.title, 80) +
      ' | ' + oneLine(p.noticed, 200);
  });
  return lines.length ? lines.join('\n') : '(none)';
}

function cmdLearnPrompt(args) {
  var H = C.home(args[0]), now = args[1];
  if (!now) return usage();
  var nowD = nowArg(now);
  var cfg = C.loadConfig(H);
  var res = withStore(H, nowD, function (store, skills) {
    return { slots: slotsFor(cfg, skills), known: knownDigest(skills, nowD) };
  });
  if (res.slots <= 0) return 4;
  var tpl = readPrompt(H, 'learn');
  var days = intCfg(cfg, 'LEARN_WINDOW_DAYS', 14, 1, 365);
  var since = new Date(nowD.getFullYear(), nowD.getMonth(), nowD.getDate() - days,
    nowD.getHours(), nowD.getMinutes(), nowD.getSeconds());
  var meetTo = new Date(nowD.getFullYear(), nowD.getMonth(), nowD.getDate() + 7, 23, 59, 0);
  C.stdout(fill(tpl, {
    NOW: now,
    TIMEZONE: C.tzName(),
    LEARN_SINCE: C.isoLocal(since),
    LEARN_SINCE_DATE: C.localDate(since).replace(/-/g, '/'),
    LEARN_SINCE_LOCAL: C.localDate(since) + 'T00:00:00',
    MEET_TO: C.localDateTimeNoOffset(meetTo),
    LEARN_WINDOW_DAYS: String(days),
    LEARN_MAX_NEW: String(res.slots),
    KNOWN_SKILLS: res.known
  }));
  return 0;
}

// learn.sh calls this when learn-prompt reported 0 slots, so the scan is not retried until tomorrow.
function cmdLearnSkipped(args) {
  var H = C.home(args[0]), now = args[1];
  if (!now) return usage();
  var nowD = nowArg(now);
  return withStore(H, nowD, function (store, skills) {
    skills.last_learn_at = now;
    skills.last_learn_ok = true;
    C.saveStore(H, store, now);
    return 0;
  });
}

// ---------- recover ----------
// A revision killed mid-way (power loss, kill -9) would leave a proposal in
// `revising` forever. refresh.sh calls this after every run: anything revising
// for more than 30 minutes goes back to pending with a retry message.
var REVISING_STUCK_MINUTES = 30;

function cmdRecover(args) {
  var H = C.home(args[0]), now = args[1];
  if (!now) return usage();
  var nowD = nowArg(now);
  return withStore(H, nowD, function (store, skills) {
    var fixed = 0;
    skills.proposals.forEach(function (p) {
      if (p.state !== 'revising') return;
      var since = C.parseISO(p.updated_at);
      if (since && (nowD - since) / 60000 <= REVISING_STUCK_MINUTES) return;
      p.state = 'pending';
      p.message = "Couldn't apply your change because the update didn't finish. Try again.";
      p.updated_at = now;
      fixed++;
    });
    if (fixed) C.saveStore(H, store, now);
    C.stdout('recovered ' + fixed + '\n');
    return 0;
  });
}

// ---------- apply-learn ----------

function cmdApplyLearn(args) {
  var H = C.home(args[0]), log = args[1], now = args[2];
  if (!log || !now) return usage();
  var nowD = nowArg(now);
  var cfg = C.loadConfig(H);
  var parsed = C.parseRunLog(log);
  var bad = runValidity(parsed, function (so) {
    return Array.isArray(so.proposals) && isObj(so.sources) ? null : 'Structured output has the wrong shape';
  });
  var index = bad ? null : C.evidenceIndex(parsed);

  return withStore(H, nowD, function (store, skills) {
    // Dismissed more than 90 days ago: forget it (it may be proposed again).
    skills.proposals = skills.proposals.filter(function (p) {
      if (p.state !== 'dismissed') return true;
      var age = dismissedAgeDays(p, nowD);
      return age === null || age <= DISMISS_DAYS;
    });
    var st = { added: 0, updated: 0, unverified: 0, known: 0, malformed: 0, over_limit: 0 };
    if (!bad) mergeLearn(skills, parsed.result.structured_output.proposals, index, cfg, now, nowD, st);
    skills.last_learn_at = now;
    skills.last_learn_ok = !bad;
    C.saveStore(H, store, now);
    if (bad) {
      C.stderr('skills.js: invalid learn run: ' + bad + '\n');
      return 2;
    }
    C.stdout('new ' + st.added + ', updated ' + st.updated + ', dropped unverified ' + st.unverified +
      ', already known ' + st.known + ', malformed ' + st.malformed + ', over the limit ' + st.over_limit + '\n');
    return 0;
  });
}

function sameWork(p, f, normTitle) {
  return p.name === f.name || (normTitle !== '' && C.norm(p.title) === normTitle);
}

function mergeLearn(skills, list, index, cfg, now, nowD, st) {
  var props = skills.proposals;
  var slots = slotsFor(cfg, skills);

  arr(list).forEach(function (x) {
    var f = readFields(x);
    if (!f) { st.malformed++; return; }
    var evidence = checkRefs(x.evidence, index);
    if (evidence.length < 2) { st.unverified++; return; }
    var occ = intOrNull(x.occurrences);
    var nt = C.norm(f.title);

    var target = null;
    var eid = typeof x.existing_id === 'string' ? x.existing_id.trim() : '';
    if (ID_RE.test(eid)) {
      var named = byId(skills, eid);
      if (named && !isOpen(named)) { st.known++; return; }   // it names work he accepted or hid
      target = named;
    }
    // Never propose again what he accepted or hid in the last 90 days.
    var known = props.some(function (p) {
      return (p.state === 'accepted' || dismissedRecently(p, nowD)) && sameWork(p, f, nt);
    });
    if (known) { st.known++; return; }

    if (!target) {
      var id = 's_' + C.hash36(f.name);
      var same = byId(skills, id);
      if (same && !isOpen(same)) { st.known++; return; }
      target = same || props.filter(function (p) { return isOpen(p) && sameWork(p, f, nt); })[0] || null;
    }

    if (target) {
      mergeInto(target, f, evidence, occ, now);
      st.updated++;
      return;
    }
    if (st.added >= slots) { st.over_limit++; return; }
    props.push({
      id: 's_' + C.hash36(f.name),
      name: f.name,
      title: f.title,
      noticed: f.noticed,
      frequency: f.frequency,
      occurrences: occ !== null ? occ : evidence.length,
      learned: f.learned,
      steps: f.steps,
      needs_from_you: f.needs_from_you,
      skill_description: f.skill_description,
      skill_body: f.skill_body,
      evidence: evidence,
      state: 'pending',
      version: 1,
      feedback: [],
      message: null,
      proposed_at: now,
      updated_at: now,
      accepted_at: null,
      installed_path: null
    });
    st.added++;
  });
}

// New evidence is added (deduped by source and ref, max 10). His version is never overwritten:
// the text is replaced only while the proposal is version 1 with no feedback.
function mergeInto(p, f, evidence, occ, now) {
  var out = [], at = {};
  arr(p.evidence).filter(isObj).forEach(function (r) {
    var k = r.source + '|' + r.ref;
    if (at[k] !== undefined) return;
    at[k] = out.length;
    out.push(r);
  });
  evidence.forEach(function (r) {
    var k = r.source + '|' + r.ref;
    if (at[k] !== undefined) {
      if (!out[at[k]].link && r.link) out[at[k]].link = r.link;
      return;
    }
    at[k] = out.length;
    out.push(r);
  });
  p.evidence = out.slice(0, MAX_EVIDENCE);
  if (occ !== null) p.occurrences = occ;
  if (p.version === 1 && p.feedback.length === 0) {
    TEXT_FIELDS.forEach(function (k) { p[k] = f[k]; });
  }
  p.updated_at = now;
}

// ---------- revise ----------

function cmdSetState(args) {
  var H = C.home(args[0]), id = checkId(args[1]), state = args[2], file = args[3], now = args[4];
  if (state !== 'revising') fail(1, 'set-state only supports the state revising');
  if (!file || !now) return usage();
  var nowD = nowArg(now);
  var raw = C.readText(file);
  if (raw === null) fail(1, 'cannot read the feedback file');
  var text = cut(raw.replace(/\r\n?/g, '\n').trim(), FEEDBACK_MAX).trim();
  if (!text) fail(1, 'the feedback is empty');
  return withStore(H, nowD, function (store, skills) {
    var p = findOrFail(skills, id);
    needState(p, 'pending');
    p.feedback = p.feedback.concat([{ at: now, text: text, change_summary: null }]).slice(-FEEDBACK_KEEP);
    p.state = 'revising';
    p.message = null;
    p.updated_at = now;
    C.saveStore(H, store, now);
    return 0;
  });
}

function cmdRevisePrompt(args) {
  var H = C.home(args[0]), id = checkId(args[1]), now = args[2];
  if (!now) return usage();
  var nowD = nowArg(now);
  var p = withStore(H, nowD, function (store, skills) { return findOrFail(skills, id); });
  var last = p.feedback.length ? p.feedback[p.feedback.length - 1] : null;
  var text = isObj(last) && typeof last.text === 'string' ? cut(last.text.trim(), FEEDBACK_MAX) : '';
  if (!text) fail(1, 'proposal ' + id + ' has no feedback to send');
  // His text sits between <<< and >>>: it can't close that block early.
  text = text.replace(/<{3,}|>{3,}/g, function (m) { return m.split('').join(' '); });
  var view = {};
  PROMPT_FIELDS.forEach(function (k) { view[k] = p[k]; });
  C.stdout(fill(readPrompt(H, 'revise'), { FEEDBACK: text, PROPOSAL_JSON: JSON.stringify(view, null, 2) }));
  return 0;
}

function cmdApplyRevise(args) {
  var H = C.home(args[0]), id = checkId(args[1]), log = args[2], now = args[3];
  if (!log || !now) return usage();
  var nowD = nowArg(now);
  var parsed = C.parseRunLog(log);
  var bad = runValidity(parsed, function (so) {
    return isObj(so.proposal) && typeof so.change_summary === 'string' ? null : 'Structured output has the wrong shape';
  });
  var f = null;
  if (!bad) {
    f = readFields(parsed.result.structured_output.proposal);
    if (!f) bad = 'The revised proposal is malformed';
  }
  return withStore(H, nowD, function (store, skills) {
    var p = findOrFail(skills, id);
    needState(p, 'revising');
    p.state = 'pending';
    p.updated_at = now;
    if (bad) {
      p.message = REVISE_FAILED;
      C.saveStore(H, store, now);
      C.stderr('skills.js: invalid revise run: ' + bad + '\n');
      return 2;
    }
    TEXT_FIELDS.forEach(function (k) { p[k] = f[k]; });
    p.version = Math.floor(p.version) + 1;
    var last = p.feedback.length ? p.feedback[p.feedback.length - 1] : null;
    if (isObj(last)) last.change_summary = str(parsed.result.structured_output.change_summary, 300);
    p.message = null;
    C.saveStore(H, store, now);
    return 0;
  });
}

// ---------- accept, dismiss, title ----------

function fileType(path) {
  var attrs = $.NSFileManager.defaultManager.attributesOfItemAtPathError(path, null);   // does not follow links
  if (attrs.isNil()) return null;
  var t = attrs.objectForKey('NSFileType');
  return t.isNil() ? 'other' : t.js;
}

function resolved(path) { return $(path).stringByResolvingSymlinksInPath.js; }

function skillsDirOf(cfg) {
  var d = typeof cfg.SKILLS_DIR === 'string' ? cfg.SKILLS_DIR.trim() : '';
  if (!d) d = (C.env('HOME') || '') + '/.claude/skills';
  d = $(d).stringByExpandingTildeInPath.js;
  if (d.charAt(0) !== '/') fail(1, 'SKILLS_DIR must be an absolute path');
  return $(d).stringByStandardizingPath.js;
}

// Ours only when it is a real folder whose marker holds this proposal's id.
function ownFolder(path, id) {
  if (fileType(path) !== 'NSFileTypeDirectory') return false;
  var m = path + '/' + MARKER;
  if (fileType(m) !== 'NSFileTypeRegular') return false;
  var t = C.readText(m);
  return t !== null && t.trim() === id;
}

function installSkill(skillsDir, p, body, nowD) {
  if (!C.mkdirp(skillsDir)) fail(1, 'cannot create ' + skillsDir);
  if (fileType(resolved(skillsDir)) !== 'NSFileTypeDirectory') fail(1, 'SKILLS_DIR is not a folder');
  var root = resolved(skillsDir);
  var folder = null;
  for (var n = 1; n <= 99; n++) {
    var cand = n === 1 ? p.name : p.name + '-' + n;
    var t = fileType(skillsDir + '/' + cand);
    if (t === null || ownFolder(skillsDir + '/' + cand, p.id)) { folder = cand; break; }
    // Anything else (his own skill, a file, a link) is never touched.
  }
  if (!folder) fail(1, 'no free folder name for ' + p.name + ' in ' + skillsDir);
  var dir = skillsDir + '/' + folder;
  var created = !C.exists(dir);
  if (created && !C.mkdirp(dir)) fail(1, 'cannot create ' + dir);
  if (fileType(dir) !== 'NSFileTypeDirectory' || resolved(dir) !== root + '/' + folder) {
    if (created) C.remove(dir);
    fail(1, 'refusing to write outside ' + skillsDir);
  }
  try {
    // Marker first: if SKILL.md then fails, the folder is still ours and the next accept updates it.
    C.writeTextAtomic(dir + '/' + MARKER, p.id + '\n');
    C.writeTextAtomic(dir + '/SKILL.md', skillMarkdown(folder, p, body, nowD));
  } catch (e) {
    if (created) C.remove(dir);
    throw e;
  }
  return dir;
}

function cmdAccept(args) {
  var H = C.home(args[0]), id = checkId(args[1]), n = optNow(args[2]);
  var cfg = C.loadConfig(H);
  return withStore(H, n.d, function (store, skills) {
    var p = findOrFail(skills, id);
    needState(p, 'pending');
    if (typeof p.name !== 'string' || !NAME_RE.test(p.name) || p.name.length > NAME_MAX) {
      fail(1, 'the skill name is not safe to use as a folder name');
    }
    var body = cleanBody(typeof p.skill_body === 'string' ? p.skill_body : '');
    if (!body) fail(1, 'the skill has no instructions');
    var dir = installSkill(skillsDirOf(cfg), p, body, n.d);
    p.state = 'accepted';
    p.accepted_at = n.iso;
    p.updated_at = n.iso;
    p.installed_path = dir;
    p.message = null;
    C.saveStore(H, store, n.iso);
    C.stdout(dir + '\n');
    return 0;
  });
}

function cmdDismiss(args) {
  var H = C.home(args[0]), id = checkId(args[1]), n = optNow(args[2]);
  return withStore(H, n.d, function (store, skills) {
    var p = findOrFail(skills, id);
    needState(p, 'pending');
    p.state = 'dismissed';
    p.updated_at = n.iso;
    C.saveStore(H, store, n.iso);
    return 0;
  });
}

function cmdTitle(args) {
  var H = C.home(args[0]), id = checkId(args[1]);
  var p = withStore(H, new Date(), function (store, skills) { return findOrFail(skills, id); });
  C.stdout((oneLine(p.title, 200) || oneLine(p.name, 60) || 'this skill') + '\n');
  return 0;
}
