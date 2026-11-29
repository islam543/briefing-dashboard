// common.js: shared JXA helpers for store.js, prep.js and skills.js (docs/contract.md).
// Runtime: osascript -l JavaScript only. No Node, Python or jq on the target Mac.
//
// Load it at the TOP LEVEL of another JXA script, so that C becomes a global:
//   var C = (function () {
//     ObjC.import('Foundation');
//     var a = $.NSProcessInfo.processInfo.arguments, file = null;
//     for (var i = 1; i < a.count; i++) {
//       var s = a.objectAtIndex(i).js;
//       if (s === '-l' || s === '-s') { i++; continue; }
//       if (s.charAt(0) !== '-') { file = s; break; }
//     }
//     var dir = $(file).stringByStandardizingPath.stringByDeletingLastPathComponent.js || '.';
//     var t = $.NSString.stringWithContentsOfFileEncodingError(dir + '/common.js', $.NSUTF8StringEncoding, null);
//     if (t.isNil()) throw new Error('common.js not found next to ' + file);
//     return (0, eval)(t.js + '\n;C');
//   })();
// Indirect eval runs it in global scope. Do not add 'use strict' at file level (it would hide C).
//
// Extras beyond the T1 API list: C.env, C.stdout, C.stderr, C.parseHours, C.checkPref, C.loadPrefs, C.shapeStore,
// C.connectorOfServer, C.serverStatus, C.writeTools, C.loadFacts, C.saveFacts. saveStore and loadStore take an
// optional NOW.

var C = (function () {
  'use strict';
  ObjC.import('Foundation');
  ObjC.import('stdlib');
  ObjC.import('stdio');
  ObjC.import('unistd');

  var fm = $.NSFileManager.defaultManager;
  var UTF8 = $.NSUTF8StringEncoding;
  var C = {};

  // ---------- process ----------

  function nsStr(v) {
    if (v === undefined || v === null) return null;
    if (typeof v === 'string') return v;
    return v.isNil() ? null : v.js;
  }

  C.env = function (name) {
    var v = $.NSProcessInfo.processInfo.environment.objectForKey(name);
    return nsStr(v);
  };

  function absPath(p) {
    var s = $(String(p)).stringByExpandingTildeInPath.js;
    if (s.charAt(0) !== '/') s = fm.currentDirectoryPath.js + '/' + s;
    return $(s).stringByStandardizingPath.js;
  }

  // Index of the program file in osascript's own argv, and its absolute path.
  function programFile() {
    var a = $.NSProcessInfo.processInfo.arguments;
    for (var i = 1; i < a.count; i++) {
      var s = a.objectAtIndex(i).js;
      if (s === '-l' || s === '-s') { i++; continue; }
      if (s === '-e') return null;
      if (s.length > 1 && s.charAt(0) === '-') continue;
      return { index: i, path: absPath(s), argv: a };
    }
    return null;
  }

  C.args = function () {
    var p = programFile();
    if (!p) return [];
    var out = [];
    for (var i = p.index + 1; i < p.argv.count; i++) out.push(p.argv.objectAtIndex(i).js);
    return out;
  };

  C.exit = function (code) { $.exit(code | 0); };

  function writeFd(handle, text) {
    var d = $(wellFormed(String(text))).dataUsingEncoding(UTF8);
    if (!d.isNil()) handle.writeData(d);
  }
  C.stdout = function (text) { writeFd($.NSFileHandle.fileHandleWithStandardOutput, text); };
  C.stderr = function (text) { writeFd($.NSFileHandle.fileHandleWithStandardError, text); };

  function sleepMs(ms) {
    if (typeof $.usleep === 'function') $.usleep(ms * 1000);
    else delay(ms / 1000);
  }

  // ---------- files ----------

  // Replace lone UTF-16 surrogates with U+FFFD so the text always encodes as UTF-8.
  function wellFormed(s) {
    if (!/[\uD800-\uDFFF]/.test(s)) return s;
    var out = '';
    for (var i = 0; i < s.length; i++) {
      var c = s.charCodeAt(i);
      if (c >= 0xD800 && c <= 0xDBFF) {
        var n = s.charCodeAt(i + 1);
        if (n >= 0xDC00 && n <= 0xDFFF) { out += s.charAt(i) + s.charAt(i + 1); i++; continue; }
        out += '\uFFFD';
      } else if (c >= 0xDC00 && c <= 0xDFFF) {
        out += '\uFFFD';
      } else {
        out += s.charAt(i);
      }
    }
    return out;
  }

  C.readText = function (path) {
    if (!path) return null;
    var s = $.NSString.stringWithContentsOfFileEncodingError(String(path), UTF8, null);
    return s.isNil() ? null : s.js;
  };

  // Write `text` to a new temp file next to `path` (UTF-8, mode 600). Returns the temp path.
  function writeTemp(path, text) {
    var data = $(wellFormed(String(text))).dataUsingEncoding(UTF8);
    if (data.isNil()) throw new Error('cannot encode text for ' + path);
    var tmp = path + '.tmp-' + $.getpid();
    fm.removeItemAtPathError(tmp, null);
    if (!fm.createFileAtPathContentsAttributes(tmp, data, $({ NSFilePosixPermissions: 384 }))) {
      throw new Error('cannot write ' + tmp);
    }
    return tmp;
  }

  function commitTemp(tmp, path) {
    if ($.rename(tmp, path) !== 0) {
      fm.removeItemAtPathError(tmp, null);
      throw new Error('cannot rename ' + tmp + ' to ' + path);
    }
  }

  C.writeTextAtomic = function (path, text) {
    commitTemp(writeTemp(path, text), path);
  };

  C.readJSON = function (path) {
    var t = C.readText(path);
    if (t === null) return null;
    try { return JSON.parse(t); } catch (e) { return null; }
  };

  C.writeJSONAtomic = function (path, obj) {
    C.writeTextAtomic(path, JSON.stringify(obj, null, 1) + '\n');
  };

  C.exists = function (path) { return !!path && fm.fileExistsAtPath(String(path)); };

  C.mkdirp = function (path) {
    if (C.exists(path)) return true;
    return fm.createDirectoryAtPathWithIntermediateDirectoriesAttributesError(
      String(path), true, $({ NSFilePosixPermissions: 448 }), null);
  };

  C.listDir = function (path) {
    var list = fm.contentsOfDirectoryAtPathError(String(path), null);
    if (list.isNil()) return [];
    var out = [];
    for (var i = 0; i < list.count; i++) out.push(list.objectAtIndex(i).js);
    return out.sort();
  };

  C.remove = function (path) {
    if (!path) return false;
    return fm.removeItemAtPathError(String(path), null);
  };

  C.mtime = function (path) {
    var attrs = fm.attributesOfItemAtPathError(String(path), null);
    if (attrs.isNil()) return null;
    var d = attrs.objectForKey('NSFileModificationDate');
    if (d.isNil()) return null;
    return new Date(d.timeIntervalSince1970 * 1000);
  };

  // ---------- locations and config ----------

  C.appDir = function () {
    var p = programFile();
    var dir = p ? $(p.path).stringByDeletingLastPathComponent.js : fm.currentDirectoryPath.js;
    var d = dir;
    for (var i = 0; i < 4; i++) {
      var isDir = Ref();
      if (fm.fileExistsAtPathIsDirectory(d + '/bin', isDir) && isDir[0]) return d;
      var up = $(d).stringByDeletingLastPathComponent.js;
      if (!up || up === d) break;
      d = up;
    }
    return $(dir).stringByDeletingLastPathComponent.js;
  };

  C.home = function (arg) {
    if (arg) return absPath(arg);
    var e = C.env('BRIEFING_HOME');
    if (e) return absPath(e);
    return C.appDir();
  };

  C.paths = function (home) {
    var app = C.appDir();
    var data = home + '/data';
    return {
      config: home + '/config',
      configDefault: app + '/config.default',
      data: data,
      logs: home + '/logs',
      work: home + '/work',
      store: data + '/store.json',
      dataJs: data + '/data.js',
      // Same content next to the page: Safari only lets a file:// page load files from
      // its own folder or below, never ../data/.
      pageJs: home + '/dashboard/data.js',
      usage: data + '/usage.json',
      pageToken: data + '/page-token',
      tools: data + '/tools.json',
      draftMemory: data + '/draft-memory.json',      // details he gave for reply drafts (section 28), mode 600
      outlook: home + '/work/outlook.json',          // the Outlook Web reader's file for this run (section 22)
      outlookSeen: data + '/outlook-seen.json',      // rows of the last ok read: {ref: hash of label}
      runLock: data + '/.lock',
      storeLock: data + '/.store.lock',
      prompt: function (name) {
        return app + '/prompt/' + (/\.[A-Za-z]+$/.test(name) ? name : name + '.md');
      },
      schema: function (name) {
        return app + '/prompt/' + (/\.json$/.test(name) ? name : name + '.schema.json');
      }
    };
  };

  function parseConfigText(text) {
    var out = {};
    var home = C.env('HOME') || '';
    String(text || '').split(/\r?\n/).forEach(function (raw) {
      var line = raw.trim();
      if (!line || line.charAt(0) === '#') return;
      if (line.indexOf('export ') === 0) line = line.slice(7).trim();
      var m = /^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/.exec(line);
      if (!m) return;
      var v = m[2].trim(), expand = true;
      if (v.charAt(0) === '"') {
        var end = v.indexOf('"', 1);
        v = end > 0 ? v.slice(1, end) : v.slice(1);
      } else if (v.charAt(0) === "'") {
        var end2 = v.indexOf("'", 1);
        v = end2 > 0 ? v.slice(1, end2) : v.slice(1);
        expand = false;
      } else {
        v = v.replace(/\s+#.*$/, '').trim();
      }
      if (expand) v = v.replace(/\$\{HOME\}|\$HOME(?![A-Za-z0-9_])/g, function () { return home; });
      out[m[1]] = v;
    });
    return out;
  }

  // config.default first, then the user's config on top (so new keys always have a value).
  C.loadConfig = function (home) {
    var P = C.paths(home);
    var cfg = parseConfigText(C.readText(P.configDefault));
    var own = C.readText(P.config);
    if (own !== null) {
      var o = parseConfigText(own);
      Object.keys(o).forEach(function (k) { cfg[k] = o[k]; });
    }
    return cfg;
  };

  var DEFAULT_HOURS = [7, 9, 11, 13, 15, 17, 19, 21];

  C.parseHours = function (v) {
    var list = Array.isArray(v) ? v : String(v === undefined || v === null ? '' : v).split(/[\s,]+/);
    var seen = {}, out = [];
    list.forEach(function (x) {
      var s = String(x).trim();
      if (!/^\d{1,2}$/.test(s)) return;
      var n = parseInt(s, 10);
      if (n >= 0 && n <= 23 && !seen[n]) { seen[n] = true; out.push(n); }
    });
    out.sort(function (a, b) { return a - b; });
    return out.length ? out : DEFAULT_HOURS.slice();
  };

  // ---------- settings from the page (section 17) ----------

  var PREF_KEYS = ['refresh_hours', 'meetings_days_ahead', 'due_soon_days', 'max_full_reads',
    'important_people', 'flag_topics', 'ignore_senders', 'own_instructions', 'outlook_web_full'];
  var EMAIL_RE = /^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/;
  var DOMAIN_RE = /^@?[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/;
  var NO_CONTROL = new RegExp('[\\u0000-\\u001F\\u007F-\\u009F\\u2028\\u2029]');
  var NO_CONTROL_NL = new RegExp('[\\u0000-\\u0009\\u000B-\\u001F\\u007F-\\u009F\\u2028\\u2029]');
  C.PREF_KEYS = PREF_KEYS;

  function prefInt(v, min, max, label) {
    if (typeof v !== 'number' || !isFinite(v) || Math.floor(v) !== v || v < min || v > max) {
      return { error: label + ' must be a whole number from ' + min + ' to ' + max + '.' };
    }
    return { value: v };
  }

  function prefList(v, max, label, each) {
    if (!Array.isArray(v)) return { error: label + ' must be a list.' };
    var seen = {}, out = [];
    for (var i = 0; i < v.length; i++) {
      if (typeof v[i] !== 'string') return { error: label + ' must be text.' };
      var s = v[i].trim();
      if (!s) continue;
      var r = each(s);
      if (r.error) return r;
      var key = r.value.toLowerCase();
      if (seen[key]) continue;
      seen[key] = true;
      out.push(r.value);
    }
    if (out.length > max) return { error: label + ' can have at most ' + max + ' entries.' };
    return { value: out };
  }

  function prefName(label) {
    return function (s) {
      if (NO_CONTROL.test(s)) return { error: label + ' has characters that are not allowed.' };
      if (Array.from(s).length > 80) return { error: label + ' entries can be at most 80 characters.' };
      return { value: s };
    };
  }

  // One setting: {value} (cleaned) or {error} (a plain sentence). Used strictly by store.js and,
  // ignoring errors, by loadPrefs.
  C.checkPref = function (key, v) {
    switch (key) {
      case 'refresh_hours':
        if (!Array.isArray(v)) return { error: 'Update times must be a list of hours.' };
        var seen = {}, hrs = [];
        for (var i = 0; i < v.length; i++) {
          var r = prefInt(v[i], 0, 23, 'An update time');
          if (r.error) return r;
          if (!seen[r.value]) { seen[r.value] = true; hrs.push(r.value); }
        }
        if (!hrs.length) return { error: 'Pick at least one update time.' };
        return { value: hrs.sort(function (a, b) { return a - b; }) };
      case 'meetings_days_ahead': return prefInt(v, 1, 30, 'Meeting days');
      case 'due_soon_days': return prefInt(v, 1, 30, 'Due soon days');
      case 'max_full_reads': return prefInt(v, 5, 50, 'Emails read in full');
      case 'outlook_web_full':
        return typeof v === 'boolean' ? { value: v } : { error: 'Full messages from Outlook Web must be on or off.' };
      case 'important_people': return prefList(v, 30, 'Important people', prefName('Important people'));
      case 'flag_topics': return prefList(v, 30, 'Topics', prefName('Topics'));
      case 'ignore_senders':
        return prefList(v, 50, 'Ignored senders', function (s) {
          if (EMAIL_RE.test(s)) return { value: s };
          if (DOMAIN_RE.test(s)) return { value: s.replace(/^@/, '') };
          return { error: 'Ignored senders must be email addresses or domains (like news@example.com or example.org): ' + s.slice(0, 40) + '.' };
        });
      case 'own_instructions':
        if (typeof v !== 'string') return { error: 'Your instructions must be text.' };
        var t = v.trim();
        if (NO_CONTROL_NL.test(t)) return { error: 'Your instructions have characters that are not allowed.' };
        if (Array.from(t).length > 1000) return { error: 'Your instructions are too long (at most 1000 characters).' };
        return { value: t.replace(/\r\n?/g, '\n') };
    }
    return { error: 'Unknown setting: ' + String(key).slice(0, 40) + '.' };
  };

  // The values everything reads (prefs over config over built-in defaults) and the defaults alone.
  C.loadPrefs = function (home, cfg) {
    cfg = cfg || C.loadConfig(home);
    var reads = /^\d{1,6}$/.test(String(cfg.MAX_FULL_READS || '').trim()) ? parseInt(cfg.MAX_FULL_READS, 10) : 0;
    var defaults = {
      refresh_hours: C.parseHours(cfg.REFRESH_HOURS),
      meetings_days_ahead: 7,
      due_soon_days: 7,
      max_full_reads: reads >= 1 ? reads : 15,
      important_people: [],
      flag_topics: [],
      ignore_senders: [],
      own_instructions: '',
      outlook_web_full: false
    };
    var file = C.readJSON(C.paths(home).data + '/settings.json');
    var saved = isObj(file) && isObj(file.prefs) ? file.prefs : {};
    var prefs = {};
    PREF_KEYS.forEach(function (k) {
      var r = Object.prototype.hasOwnProperty.call(saved, k) ? C.checkPref(k, saved[k]) : { error: 'unset' };
      prefs[k] = r.error ? defaults[k] : r.value;
    });
    return { prefs: prefs, defaults: defaults };
  };

  // ---------- ids ----------

  function utf8Bytes(s) {
    var out = [];
    for (var i = 0; i < s.length; i++) {
      var c = s.charCodeAt(i);
      if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
        var n = s.charCodeAt(i + 1);
        if (n >= 0xDC00 && n <= 0xDFFF) { c = 0x10000 + ((c - 0xD800) << 10) + (n - 0xDC00); i++; }
        else c = 0xFFFD;
      } else if (c >= 0xD800 && c <= 0xDFFF) {
        c = 0xFFFD;
      }
      if (c < 0x80) out.push(c);
      else if (c < 0x800) out.push(0xC0 | (c >> 6), 0x80 | (c & 63));
      else if (c < 0x10000) out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
      else out.push(0xF0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
    }
    return out;
  }

  // FNV-1a 32-bit over the UTF-8 bytes, in base 36.
  C.hash36 = function (s) {
    var h = 0x811c9dc5;
    var b = utf8Bytes(String(s));
    for (var i = 0; i < b.length; i++) {
      h ^= b[i];
      h = Math.imul(h, 0x01000193) >>> 0;
    }
    return (h >>> 0).toString(36);
  };

  // Lowercase, keep letters and digits of any script, collapse spaces, first 60 characters.
  // Combining marks (Arabic harakat and similar) are removed so they don't change ids.
  C.norm = function (title) {
    var s = String(title === undefined || title === null ? '' : title);
    if (s.normalize) s = s.normalize('NFKC');
    s = s.toLowerCase().replace(/\p{M}+/gu, '').replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
    return Array.from(s).slice(0, 60).join('').trim();
  };

  // ---------- dates ----------

  function pad(n, w) { var s = String(Math.abs(n)); while (s.length < (w || 2)) s = '0' + s; return s; }

  C.parseISO = function (s) {
    if (typeof s !== 'string') return null;
    var m = /^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:[.,](\d{1,9}))?)?)?\s*(Z|z|[+-]\d{2}(?::?\d{2})?)?$/.exec(s.trim());
    if (!m) return null;
    var y = +m[1], mo = +m[2], d = +m[3];
    var h = m[4] ? +m[4] : 0, mi = m[5] ? +m[5] : 0, se = m[6] ? +m[6] : 0;
    var ms = m[7] ? Math.floor(+('0.' + m[7]) * 1000) : 0;
    if (mo < 1 || mo > 12 || d < 1 || h > 23 || mi > 59 || se > 60) return null;
    var dim = new Date(Date.UTC(y, mo, 0)).getUTCDate();
    if (d > dim) return null;
    if (se === 60) se = 59;
    var t;
    if (m[8]) {
      var off = 0;
      if (m[8] !== 'Z' && m[8] !== 'z') {
        var om = /^([+-])(\d{2}):?(\d{2})?$/.exec(m[8]);
        if (!om) return null;
        off = (+om[2] * 60 + (om[3] ? +om[3] : 0)) * (om[1] === '-' ? -1 : 1);
      }
      t = Date.UTC(y, mo - 1, d, h, mi, se, ms) - off * 60000;
    } else {
      t = new Date(y, mo - 1, d, h, mi, se, ms).getTime();
    }
    return isNaN(t) ? null : new Date(t);
  };

  C.localDate = function (date) {
    return date.getFullYear() + '-' + pad(date.getMonth() + 1) + '-' + pad(date.getDate());
  };

  C.localDateTimeNoOffset = function (date) {
    return C.localDate(date) + 'T' + pad(date.getHours()) + ':' + pad(date.getMinutes()) + ':' + pad(date.getSeconds());
  };

  C.isoLocal = function (date) {
    var off = -date.getTimezoneOffset();
    var sign = off >= 0 ? '+' : '-';
    return C.localDateTimeNoOffset(date) + sign + pad(Math.floor(Math.abs(off) / 60)) + ':' + pad(Math.abs(off) % 60);
  };

  // SINCE (section 9) as a Date: the last success minus 15 minutes (a last success "after" NOW, when the clock
  // moved back, still gives a window that ends before NOW), or NOW minus FIRST_RUN_LOOKBACK_DAYS (a whole number,
  // at least 1, else 7) on the first run. prep.js puts it in the prompt; olk.js reads the Outlook app with the
  // same value (section 25).
  C.runSince = function (lastSuccessAt, lookbackDays, nowD) {
    var last = C.parseISO(lastSuccessAt);
    if (last) return new Date(Math.min(last.getTime(), nowD.getTime()) - 15 * 60000);
    var s = String(lookbackDays === undefined || lookbackDays === null ? '' : lookbackDays).trim();
    var days = /^\d{1,6}$/.test(s) && parseInt(s, 10) >= 1 ? parseInt(s, 10) : 7;
    return new Date(nowD.getFullYear(), nowD.getMonth(), nowD.getDate() - days,
      nowD.getHours(), nowD.getMinutes(), nowD.getSeconds());
  };

  // IANA name. TZ (when set, e.g. in tests) wins; else the /etc/localtime link; else Foundation's.
  C.tzName = function () {
    var tz = C.env('TZ');
    if (tz) {
      var z = $.NSTimeZone.localTimeZone.name.js;
      if (z) return z;
    }
    var link = fm.destinationOfSymbolicLinkAtPathError('/etc/localtime', null);
    if (!link.isNil()) {
      var m = /zoneinfo\/(.+)$/.exec(link.js);
      if (m) return m[1];
    }
    return $.NSTimeZone.localTimeZone.name.js || 'UTC';
  };

  // The first scheduled local hour (minute 0) strictly after `now`.
  C.nextScheduledHour = function (hours, now) {
    var hs = C.parseHours(hours);
    for (var dayAdd = 0; dayAdd < 2; dayAdd++) {
      for (var i = 0; i < hs.length; i++) {
        var d = new Date(now.getFullYear(), now.getMonth(), now.getDate() + dayAdd, hs[i], 0, 0, 0);
        if (d.getTime() > now.getTime()) return d;
      }
    }
    return new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1, hs[0], 0, 0, 0);
  };

  // ---------- store lock (section 13) ----------

  C.withStoreLock = function (home, fn) {
    var P = C.paths(home);
    C.mkdirp(P.data);
    var lock = P.storeLock, waited = 0, breaks = 0, missing = 0;
    for (;;) {
      if (fm.createDirectoryAtPathWithIntermediateDirectoriesAttributesError(
        lock, false, $({ NSFilePosixPermissions: 448 }), null)) break;
      var mt = C.mtime(lock);
      // mkdir failed but there is no lock: not contention (e.g. data/ not writable). Fail fast.
      if (!mt && !C.exists(lock)) {
        if (++missing > 5) throw new Error('cannot create the store lock ' + lock);
        continue;
      }
      // Staleness uses the system clock on purpose: it is about real elapsed time.
      if (mt && Date.now() - mt.getTime() > 120000 && breaks < 3) {
        C.remove(lock);
        breaks++;
        continue;
      }
      if (waited >= 30000) throw new Error('store lock is busy: ' + lock);
      sleepMs(100);
      waited += 100;
    }
    try {
      return fn();
    } finally {
      C.remove(lock);
    }
  };

  var LS = new RegExp('\\u2028', 'g'), PS = new RegExp('\\u2029', 'g');

  // ---------- store shape (section 7) ----------

  var SOURCES = ['gmail', 'google_calendar', 'outlook_mail', 'outlook_calendar', 'slack'];
  var ITEM_KEYS = ['id', 'kind', 'title', 'summary', 'importance', 'status', 'due_date', 'due_time', 'owner',
    'from', 'source', 'ref', 'link', 'received_at', 'meeting_id', 'needs_reply', 'first_seen_at', 'updated_at',
    'origin', 'locked', 'send_to_name', 'send_to_email', 'draft_subject', 'draft_body', 'sent_at', 'sent_ref',
    'answer', 'answer_at', 'answer_ref', 'reply_draft', 'excerpt'];
  var DRAFT_STATES = ['ready', 'needs_input', 'drafting', 'failed'];
  var DRAFT_KEY = /^[a-z0-9_]{1,40}$/;
  var FACT_ID = /^[a-z0-9_]{2,64}$/;
  C.MAX_FACTS = 200;
  var MEETING_KEYS = ['id', 'source', 'ref', 'title', 'start', 'end', 'all_day', 'online', 'location',
    'organizer', 'attendee_count', 'my_response', 'link'];
  var USER_MEETING_KEYS = MEETING_KEYS.concat(['notes']);
  var RUN_KEYS = ['at', 'kind', 'ok', 'secs', 'model', 'turns', 'tool_calls', 'threads_seen', 'threads_read',
    'items_in', 'items_kept', 'dropped_unverified', 'out_tokens', 'note'];

  function isObj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
  function arr(v) { return Array.isArray(v) ? v : []; }
  function nul(v) { return v === undefined ? null : v; }
  function pick(o, keys) {
    var out = {};
    keys.forEach(function (k) { out[k] = isObj(o) ? nul(o[k]) : null; });
    return out;
  }
  function shapeRef(r) { return pick(r, ['source', 'ref', 'link', 'label']); }

  // A reply draft (section 28), or null when the stored value is not one. The text rules (links, length) are
  // enforced where text comes in (store.js); this only keeps the shape.
  function shapeDraft(d) {
    if (!isObj(d) || DRAFT_STATES.indexOf(d.state) < 0) return null;
    var seen = {};
    var questions = arr(d.questions).filter(isObj).filter(function (q) {
      var ok = typeof q.key === 'string' && DRAFT_KEY.test(q.key) && !seen[q.key] &&
        typeof q.label === 'string' && q.label.trim() !== '';
      if (ok) seen[q.key] = true;
      return ok;
    }).slice(0, 6).map(function (q) {
      return { key: q.key, label: q.label, hint: typeof q.hint === 'string' && q.hint ? q.hint : null };
    });
    var answers = {};
    if (isObj(d.answers)) {
      Object.keys(d.answers).forEach(function (k) {
        if (DRAFT_KEY.test(k) && typeof d.answers[k] === 'string' && d.answers[k]) answers[k] = d.answers[k];
      });
    }
    return {
      state: d.state,
      body: typeof d.body === 'string' && d.body ? d.body : null,
      questions: questions,
      answers: answers,
      source: d.source === 'asked' ? 'asked' : 'auto',
      made_at: typeof d.made_at === 'string' ? d.made_at : null,
      detail: typeof d.detail === 'string' && d.detail ? d.detail : null
    };
  }

  // One remembered detail (section 28), or null when it is not one.
  function shapeFact(f) {
    if (!isObj(f)) return null;
    if (typeof f.id !== 'string' || !FACT_ID.test(f.id) || typeof f.key !== 'string' || !DRAFT_KEY.test(f.key)) return null;
    if (typeof f.label !== 'string' || !f.label.trim() || typeof f.value !== 'string' || !f.value.trim()) return null;
    return {
      id: f.id,
      key: f.key,
      label: f.label,
      value: f.value,
      about: typeof f.about === 'string' ? f.about : '',
      saved_at: typeof f.saved_at === 'string' ? f.saved_at : null,
      used_at: typeof f.used_at === 'string' ? f.used_at : null,
      uses: typeof f.uses === 'number' && isFinite(f.uses) && f.uses >= 0 ? Math.floor(f.uses) : 0
    };
  }

  function defaultSkills() { return { last_learn_at: null, last_learn_ok: null, proposals: [] }; }

  C.shapeStore = function (s) {
    s = isObj(s) ? s : {};
    var st = isObj(s.status) ? s.status : {};
    var src = isObj(st.sources) ? st.sources : {};
    var sources = {};
    SOURCES.forEach(function (k) {
      var x = isObj(src[k]) ? src[k] : {};
      var state = ['ok', 'not_connected', 'error', 'unknown', 'off'].indexOf(x.state) >= 0 ? x.state : 'unknown';
      sources[k] = { state: state, detail: nul(x.detail), checked_at: nul(x.checked_at) };
    });
    var sch = isObj(st.schedule) ? st.schedule : {};
    var stale = typeof sch.stale_after_hours === 'number' && isFinite(sch.stale_after_hours) ? sch.stale_after_hours : 3;
    var usage = null;
    if (isObj(st.usage)) usage = pick(st.usage, ['five_hour', 'seven_day', 'five_hour_resets_at']);
    return {
      schema_version: 1,
      generated_at: nul(s.generated_at),
      timezone: nul(s.timezone),
      status: {
        last_run_at: nul(st.last_run_at),
        last_run_kind: ['refresh', 'skipped', 'failed'].indexOf(st.last_run_kind) >= 0 ? st.last_run_kind : null,
        last_run_ok: typeof st.last_run_ok === 'boolean' ? st.last_run_ok : null,
        last_success_at: nul(st.last_success_at),
        message: nul(st.message),
        message_level: ['info', 'warning', 'error'].indexOf(st.message_level) >= 0 ? st.message_level : null,
        sources: sources,
        schedule: { hours: C.parseHours(sch.hours), stale_after_hours: stale },
        usage: usage,
        claude: isObj(st.claude) ? { version: nul(st.claude.version), previous: nul(st.claude.previous),
          changed_at: nul(st.claude.changed_at) } : null,
        health: arr(st.health).filter(function (h) { return isObj(h) && typeof h.text === 'string' && h.text; })
          .slice(0, 5).map(function (h) {
            return { code: nul(h.code), at: nul(h.at), text: h.text,
              level: ['info', 'warning', 'error'].indexOf(h.level) >= 0 ? h.level : 'warning' };
          }),
        runs: arr(st.runs).filter(isObj).slice(0, 30).map(function (r) { return pick(r, RUN_KEYS); })
      },
      meetings: arr(s.meetings).filter(isObj).map(function (m) { return pick(m, MEETING_KEYS); }),
      meeting_outcomes: arr(s.meeting_outcomes).filter(isObj).map(function (o) {
        var x = pick(o, ['id', 'meeting_id', 'meeting_title', 'meeting_start', 'summary', 'decisions',
          'action_items', 'evidence', 'updated_at']);
        x.decisions = arr(o.decisions);
        x.action_items = arr(o.action_items).filter(isObj).map(function (a) { return pick(a, ['task', 'owner', 'due_date']); });
        x.evidence = arr(o.evidence).filter(isObj).map(shapeRef);
        return x;
      }),
      items: arr(s.items).filter(isObj).map(function (i) {
        var x = pick(i, ITEM_KEYS);
        x.origin = i.origin === 'user' ? 'user' : 'ai';
        x.locked = arr(i.locked).filter(function (f, n, a) { return typeof f === 'string' && a.indexOf(f) === n; });
        x.reply_draft = shapeDraft(i.reply_draft);
        x.excerpt = typeof i.excerpt === 'string' && i.excerpt ? i.excerpt : null;
        return x;
      }),
      findings: arr(s.findings).filter(isObj).map(function (f) {
        var x = pick(f, ['id', 'title', 'detail', 'importance', 'evidence', 'updated_at']);
        x.evidence = arr(f.evidence).filter(isObj).map(shapeRef);
        return x;
      }),
      // Owned by skills.js: kept exactly as found.
      skills: isObj(s.skills) ? s.skills : defaultSkills(),
      // Page edits (section 16).
      user_meetings: arr(s.user_meetings).filter(isObj).map(function (m) { return pick(m, USER_MEETING_KEYS); }),
      hidden_meetings: arr(s.hidden_meetings).filter(function (id) { return typeof id === 'string'; }),
      removed_findings: arr(s.removed_findings).filter(isObj).map(function (r) { return pick(r, ['id', 'removed_at']); }),
      edit_seq: typeof s.edit_seq === 'number' && isFinite(s.edit_seq) && s.edit_seq >= 0 ? Math.floor(s.edit_seq) : 0,
      edited_at: nul(s.edited_at)
    };
  };

  C.emptyStore = function () { return C.shapeStore({}); };

  // n random bytes from /dev/urandom as 2n lowercase hex characters.
  C.randomHex = function (n) {
    var fh = $.NSFileHandle.fileHandleForReadingAtPath('/dev/urandom');
    if (fh.isNil()) throw new Error('cannot read /dev/urandom');
    var data = fh.readDataOfLength(n);
    fh.closeFile;
    if (data.isNil()) throw new Error('cannot read random bytes');
    // base64 to hex
    var B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var b64 = data.base64EncodedStringWithOptions(0).js.replace(/=+$/, ''), hex = '', acc = 0, bits = 0;
    for (var i = 0; i < b64.length; i++) {
      acc = ((acc << 6) | B64.indexOf(b64.charAt(i))) & 0xffff;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        var byte = (acc >> bits) & 255;
        hex += (byte < 16 ? '0' : '') + byte.toString(16);
      }
    }
    if (hex.length !== n * 2) throw new Error('cannot read random bytes');
    return hex;
  };

  // The secret the page puts in every helper link (section 16). 64 lowercase hex chars in
  // data/page-token (mode 600), made on first need from /dev/urandom, replaced when malformed.
  C.pageToken = function (home) {
    var P = C.paths(home);
    var old = C.readText(P.pageToken);
    if (old !== null && /^[0-9a-f]{64}$/.test(old.trim())) return old.trim();
    var hex = C.randomHex(32);
    C.mkdirp(P.data);
    C.writeTextAtomic(P.pageToken, hex);
    return hex;
  };

  // ---------- draft memory (section 28) ----------

  function factTime(f) {
    var d = C.parseISO(f.used_at) || C.parseISO(f.saved_at);
    return d ? d.getTime() : 0;
  }

  // The remembered details of data/draft-memory.json, most recently used first (ties keep file order),
  // one per key (the most recently used wins), at most 200. A missing or damaged file gives [].
  C.loadFacts = function (home) {
    var o = C.readJSON(C.paths(home).draftMemory);
    var list = [];
    if (isObj(o)) arr(o.facts).forEach(function (f) { var s = shapeFact(f); if (s) list.push(s); });
    var order = list.map(function (f, i) { return { f: f, i: i }; });
    order.sort(function (a, b) { return (factTime(b.f) - factTime(a.f)) || (a.i - b.i); });
    var seen = {}, out = [];
    order.forEach(function (x) {
      if (seen[x.f.key] || out.length >= C.MAX_FACTS) return;
      seen[x.f.key] = true;
      out.push(x.f);
    });
    return out;
  };

  // Writes data/draft-memory.json (mode 600, atomic). Call inside withStoreLock. Keeps the 200 most recently used.
  C.saveFacts = function (home, facts) {
    var P = C.paths(home);
    C.mkdirp(P.data);
    var list = [];
    arr(facts).forEach(function (f) { var s = shapeFact(f); if (s) list.push(s); });
    var order = list.map(function (f, i) { return { f: f, i: i }; });
    order.sort(function (a, b) { return (factTime(b.f) - factTime(a.f)) || (a.i - b.i); });
    C.writeJSONAtomic(P.draftMemory, { facts: order.slice(0, C.MAX_FACTS).map(function (x) { return x.f; }) });
  };

  function stampForFile(d) {
    return d.getFullYear() + pad(d.getMonth() + 1) + pad(d.getDate()) + '-' +
      pad(d.getHours()) + pad(d.getMinutes()) + pad(d.getSeconds());
  }

  // Missing file: an empty store. Unreadable or not a store: renamed to store.json.bad-<stamp>, then empty.
  C.loadStore = function (home, now) {
    var P = C.paths(home);
    if (!C.exists(P.store)) return C.emptyStore();
    var text = C.readText(P.store), obj = null;
    if (text !== null) { try { obj = JSON.parse(text); } catch (e) { obj = null; } }
    if (isObj(obj) && obj.schema_version === 1) return C.shapeStore(obj);
    var when = now instanceof Date ? now : (C.parseISO(now) || new Date());
    var bad = P.store + '.bad-' + stampForFile(when), n = 2;
    while (C.exists(bad)) bad = P.store + '.bad-' + stampForFile(when) + '-' + (n++);
    if ($.rename(P.store, bad) !== 0) throw new Error('cannot move the damaged store aside');
    C.stderr('store.json was damaged; moved to ' + bad + ' and started empty\n');
    return C.emptyStore();
  };

  // Writes store.json and data.js: both temp files first, then data.js, then store.json last, so
  // store.json only changes when everything else worked. Call inside withStoreLock.
  // generated_at = now (ISO string or Date) when given, else the system clock.
  C.saveStore = function (home, store, now) {
    var P = C.paths(home);
    C.mkdirp(P.data);
    var s = C.shapeStore(store);
    s.generated_at = typeof now === 'string' ? now : C.isoLocal(now instanceof Date ? now : new Date());
    s.timezone = C.tzName();
    var json = JSON.stringify(s, null, 1);
    // The page token goes into data.js only, never into store.json.
    var pageObj = {};
    Object.keys(s).forEach(function (k) { pageObj[k] = s[k]; });
    pageObj.page_token = C.pageToken(home);
    pageObj.settings = C.loadPrefs(home);
    // What he told Claude for drafts (section 28) lives in data/draft-memory.json; the page gets it here, never store.json.
    pageObj.draft_memory = { facts: C.loadFacts(home) };
    var pageJson = JSON.stringify(pageObj, null, 1);
    // U+2028 and U+2029 are escaped so data.js parses as a script in every browser.
    var js = 'window.BRIEFING = ' + pageJson.replace(LS, '\\u2028').replace(PS, '\\u2029') + ';\n';
    var t1 = writeTemp(P.store, json + '\n');
    var t2;
    try { t2 = writeTemp(P.dataJs, js); } catch (e) { C.remove(t1); throw e; }
    try { commitTemp(t2, P.dataJs); } catch (e3) { C.remove(t1); throw e3; }
    if (C.exists(home + '/dashboard')) {
      try { commitTemp(writeTemp(P.pageJs, js), P.pageJs); } catch (e4) { C.remove(t1); throw e4; }
    }
    commitTemp(t1, P.store);
    for (var k in store) { if (Object.prototype.hasOwnProperty.call(store, k)) delete store[k]; }
    Object.keys(s).forEach(function (k) { store[k] = s[k]; });
    return store;
  };

  // ---------- run log (section 4) ----------

  function contentTexts(content) {
    if (typeof content === 'string') return [content];
    var out = [];
    arr(content).forEach(function (b) {
      if (typeof b === 'string') out.push(b);
      else if (isObj(b) && typeof b.text === 'string' && (b.type === 'text' || b.type === undefined)) out.push(b.text);
    });
    return out;
  }

  function blocksOf(ev) {
    return isObj(ev.message) ? arr(ev.message.content).filter(isObj) : [];
  }

  C.parseRunLog = function (path) {
    var out = { init: null, toolUses: [], toolResults: [], rateLimit: null, result: null, badLines: 0, missing: false };
    var text = C.readText(path);
    if (text === null) { out.missing = true; return out; }
    text.split(/\r?\n/).forEach(function (line) {
      if (!line.trim()) return;
      var ev;
      try { ev = JSON.parse(line); } catch (e) { out.badLines++; return; }
      if (!isObj(ev)) { out.badLines++; return; }
      if (ev.type === 'system' && ev.subtype === 'init') {
        out.init = ev;
      } else if (ev.type === 'assistant') {
        blocksOf(ev).forEach(function (b) {
          if (b.type === 'tool_use') {
            out.toolUses.push({ id: typeof b.id === 'string' ? b.id : null, name: typeof b.name === 'string' ? b.name : null, input: nul(b.input) });
          }
        });
      } else if (ev.type === 'user') {
        blocksOf(ev).forEach(function (b) {
          if (b.type !== 'tool_result') return;
          var texts = contentTexts(b.content);
          out.toolResults.push({
            tool_use_id: typeof b.tool_use_id === 'string' ? b.tool_use_id : null,
            name: null,
            is_error: b.is_error === true,
            text: texts.join('\n'),
            texts: texts
          });
        });
      } else if (ev.type === 'rate_limit_event') {
        if (isObj(ev.rate_limit_info) && (isObj(ev.rate_limit_info.unifiedWindows) || !out.rateLimit)) {
          out.rateLimit = ev.rate_limit_info;
        }
      } else if (ev.type === 'result') {
        out.result = ev;
      }
    });
    var names = {};
    out.toolUses.forEach(function (u) { if (u.id) names[u.id] = u.name; });
    out.toolResults.forEach(function (r) { r.name = (r.tool_use_id && names[r.tool_use_id]) || null; });
    return out;
  };

  // ---------- connectors (section 5) ----------

  var PREFIX = {
    gmail: 'mcp__claude_ai_Gmail__',
    google_calendar: 'mcp__claude_ai_Google_Calendar__',
    microsoft_365: 'mcp__claude_ai_Microsoft_365__',
    slack: 'mcp__claude_ai_Slack__'
  };
  C.CONNECTOR_PREFIX = PREFIX;

  C.connectorOf = function (toolName) {
    if (typeof toolName !== 'string') return null;
    for (var k in PREFIX) {
      if (toolName.indexOf(PREFIX[k]) === 0 && toolName.length > PREFIX[k].length) return k;
    }
    return null;
  };

  C.connectorOfSource = function (source) {
    switch (source) {
      case 'gmail': return 'gmail';
      case 'google_calendar': return 'google_calendar';
      case 'outlook_mail': case 'outlook_calendar': case 'teams': return 'microsoft_365';
      case 'slack': return 'slack';
      default: return null;
    }
  };

  // mcp_servers[].name ("claude.ai Gmail") to a connector key.
  C.connectorOfServer = function (name) {
    var n = String(name || '').toLowerCase().replace(/^claude\.ai\s+/, '').trim();
    if (n === 'gmail') return 'gmail';
    if (n === 'google calendar') return 'google_calendar';
    if (n === 'microsoft 365') return 'microsoft_365';
    if (n === 'slack') return 'slack';
    return null;
  };

  // Server status from the init event: 'connected', 'needs-auth', 'failed', 'pending', ... or 'absent'.
  C.serverStatus = function (init, connector) {
    var servers = isObj(init) ? arr(init.mcp_servers) : [];
    for (var i = 0; i < servers.length; i++) {
      if (isObj(servers[i]) && C.connectorOfServer(servers[i].name) === connector) {
        return String(servers[i].status || 'unknown').toLowerCase().replace(/_/g, '-');
      }
    }
    return 'absent';
  };

  // tools.json: the init event's tools and mcp_servers, for the next allowlist (prep.js).
  C.writeTools = function (home, init, now) {
    var P = C.paths(home);
    C.mkdirp(P.data);
    var tools = arr(init && init.tools).filter(function (t) { return typeof t === 'string'; });
    var servers = arr(init && init.mcp_servers).filter(isObj).map(function (s) {
      return { name: nul(s.name), status: nul(s.status) };
    });
    // A run can start before Claude has loaded its connectors: the init event then shows a connector
    // as "pending", or lists no claude.ai connector at all, and none of its tools. Forgetting the
    // tools then would lock the next run out of that connector (seen on the pilot, 2026-11-11), so
    // the names last seen for it are kept. A connector that is signed out, failed or gone is forgotten.
    var old = C.readJSON(P.tools);
    var oldTools = isObj(old) ? arr(old.tools).filter(function (t) { return typeof t === 'string'; }) : [];
    var anyLoaded = servers.some(function (x) { return /^claude\.ai\s/i.test(String(x.name || '')); });
    Object.keys(PREFIX).forEach(function (k) {
      var prefix = PREFIX[k];
      if (tools.some(function (t) { return t.indexOf(prefix) === 0; })) return; // a fresh list
      if (anyLoaded && C.serverStatus(init, k) !== 'pending') return;
      oldTools.forEach(function (t) { if (t.indexOf(prefix) === 0 && tools.indexOf(t) < 0) tools.push(t); });
    });
    C.writeJSONAtomic(P.tools, { tools: tools, mcp_servers: servers, updated_at: nul(now) });
  };

  // ---------- evidence (section 6) ----------

  var ID_CHAR = /[A-Za-z0-9_-]/;
  var MIN_RAW_MATCH = 8; // shorter values must match a whole JSON string value exactly

  function unescapeText(t) {
    return t
      .replace(/\\u([0-9a-fA-F]{4})/g, function (m, h) { return String.fromCharCode(parseInt(h, 16)); })
      .replace(/\\\//g, '/')
      .replace(/&(amp|#38|#x26);/gi, '&');
  }

  function parseLoose(text) {
    var t = String(text || '').trim();
    if (!t) return undefined;
    try { return JSON.parse(t); } catch (e) { /* not plain JSON */ }
    var a = t.search(/[\[{]/), b = Math.max(t.lastIndexOf('}'), t.lastIndexOf(']'));
    if (a >= 0 && b > a) {
      try { return JSON.parse(t.slice(a, b + 1)); } catch (e2) { /* not embedded JSON */ }
    }
    return undefined;
  }

  function collectStrings(v, set, depth) {
    if (typeof v === 'string') {
      set.add(v);
      if (v.indexOf('&') >= 0) set.add(unescapeText(v));
      var t = v.trim();
      if (depth < 3 && t.length > 1 && (t.charAt(0) === '{' || t.charAt(0) === '[')) {
        var p = parseLoose(t);
        if (p !== undefined) collectStrings(p, set, depth + 1);
      }
    } else if (Array.isArray(v)) {
      for (var i = 0; i < v.length; i++) collectStrings(v[i], set, depth);
    } else if (isObj(v)) {
      for (var k in v) if (Object.prototype.hasOwnProperty.call(v, k)) collectStrings(v[k], set, depth);
    }
  }

  // Section 20: he chose "never direct messages". The prompt says so, and this makes it a rule:
  // a search that did not limit channel_types to channels and group chats (the default includes
  // direct messages), or a thread read in a direct-message channel (IDs start with D), is ignored.
  var SLACK_CHANNEL_TYPES = ['public_channel', 'private_channel', 'mpim'];
  C.slackCallAllowed = function (toolName, input) {
    var short = typeof toolName === 'string' ? toolName.slice(PREFIX.slack.length) : '';
    var inp = input !== null && typeof input === 'object' ? input : {};
    if (short === 'slack_search_public_and_private') {
      if (typeof inp.channel_types !== 'string' || !inp.channel_types.trim()) return false;
      return inp.channel_types.split(',').every(function (t) { return SLACK_CHANNEL_TYPES.indexOf(t.trim()) >= 0; });
    }
    if (short === 'slack_read_thread') {
      return typeof inp.channel_id === 'string' && /^[CG][A-Z0-9]+$/.test(inp.channel_id);
    }
    return short === 'slack_search_public' || short === 'slack_read_user_profile';
  };

  C.evidenceIndex = function (parsed) {
    var idx = { connectors: {}, toolCalls: arr(parsed && parsed.toolUses).length };
    Object.keys(PREFIX).forEach(function (k) {
      idx.connectors[k] = { okCalls: 0, okByTool: {}, set: new Set(), raw: [], rawNorm: [] };
    });
    var inputs = {};
    arr(parsed && parsed.toolUses).forEach(function (u) { if (u && u.id) inputs[u.id] = u.input; });
    arr(parsed && parsed.toolResults).forEach(function (r) {
      if (!r || r.is_error === true) return;
      var conn = C.connectorOf(r.name);
      if (!conn) return; // ToolSearch and other non-connector tools are never evidence
      var e = idx.connectors[conn];
      // Slack: a result that could hold direct messages is not evidence and not a successful read.
      if (conn === 'slack' && !C.slackCallAllowed(r.name, inputs[r.tool_use_id])) {
        e.skipped = (e.skipped || 0) + 1;
        return;
      }
      e.okCalls++;
      e.okByTool[r.name] = (e.okByTool[r.name] || 0) + 1;
      var text = typeof r.text === 'string' ? r.text : '';
      e.raw.push(text);
      e.rawNorm.push(unescapeText(text));
      var parts = arr(r.texts).length ? r.texts : [text];
      parts.forEach(function (t) {
        var p = parseLoose(t);
        if (p !== undefined) collectStrings(p, e.set, 0);
      });
      if (parts.length > 1) {
        var whole = parseLoose(text);
        if (whole !== undefined) collectStrings(whole, e.set, 0);
      }
    });
    return idx;
  };

  // `needle` occurs in `hay` and is not part of a longer id on either side.
  function boundedIncludes(hay, needle) {
    var checkStart = ID_CHAR.test(needle.charAt(0));
    var checkEnd = ID_CHAR.test(needle.charAt(needle.length - 1));
    var from = 0, i;
    while ((i = hay.indexOf(needle, from)) !== -1) {
      var before = i > 0 ? hay.charAt(i - 1) : '';
      var after = hay.charAt(i + needle.length);
      if ((!checkStart || !before || !ID_CHAR.test(before)) && (!checkEnd || !after || !ID_CHAR.test(after))) return true;
      from = i + 1;
    }
    return false;
  }

  C.isEvidenced = function (index, connector, value) {
    if (typeof value !== 'string' || !value.trim()) return false;
    var e = index && index.connectors && index.connectors[connector];
    if (!e) return false;
    if (e.set.has(value)) return true;
    if (value.length < MIN_RAW_MATCH) return false;
    for (var i = 0; i < e.raw.length; i++) {
      if (boundedIncludes(e.raw[i], value) || boundedIncludes(e.rawNorm[i], value)) return true;
    }
    return false;
  };

  C.LINK_HOSTS = ['mail.google.com', 'calendar.google.com', 'www.google.com',
    'outlook.office.com', 'outlook.office365.com', 'outlook.live.com', 'outlook.cloud.microsoft',
    'teams.microsoft.com'];

  // https:// links seen in this run's tool results for that connector; &amp; and & become &.
  C.cleanLink = function (index, connector, link) {
    if (typeof link !== 'string') return null;
    var l = link.trim();
    if (!l || l.length > 2000) return null;
    var plain = unescapeText(l);
    if (plain.indexOf('https://') !== 0 || plain.length <= 8) return null;
    if (/[\s"<>\\\u0000-\u001f\u007f]/.test(plain)) return null;
    // Only links into his own mail and calendar apps. A URL written inside an email
    // is evidenced too, so without this an email could plant a phishing "Open email" link.
    var host = (plain.slice(8).split(/[\/?#]/)[0] || '').toLowerCase();
    if (C.LINK_HOSTS.indexOf(host) === -1) {
      // Slack workspaces have their own host: slack.com or <workspace>.slack.com, never anything else.
      if (!(host === 'slack.com' || /^[a-z0-9-]+(\.[a-z0-9-]+)*\.slack\.com$/.test(host))) return null;
    }
    if (C.isEvidenced(index, connector, plain) || (l !== plain && C.isEvidenced(index, connector, l))) return plain;
    return null;
  };

  // ---------- Outlook readers (sections 22 and 25) ----------
  // Shared by owa.js and olk.js (write work/outlook.json), prep.js (prompt block) and store.js (evidence, seen list).
  // The file's route says which reader wrote it: web (owa.js, his browser tab) or app (olk.js).
  // A file without a route is a web file. Browser bodies have their own refs and coverage hashes.

  C.OUTLOOK_HOSTS = ['outlook.live.com', 'outlook.office.com', 'outlook.office365.com', 'outlook.cloud.microsoft'];
  // States of the browser route (section 22, tab_hidden from section 26). The file can also say app_scripting_off
  // (section 25).
  C.OUTLOOK_WEB_STATES = ['ok', 'browser_closed', 'no_tab', 'js_off', 'signed_out', 'not_inbox', 'layout_changed', 'tab_hidden', 'error'];
  C.OUTLOOK_STATES = C.OUTLOOK_WEB_STATES.concat(['app_scripting_off']);
  // States of the app route. Only ok and app_scripting_off can become the file's state; the others only mean
  // the browser route is read (outlook-read.sh hands the app state to owa.js, which keeps it as app_state).
  C.OLK_STATES = ['ok', 'app_closed', 'no_account', 'app_scripting_off', 'error'];
  C.OLK_MAX_MAILS = 100;
  C.OLK_MAX_BODY = 4000;        // characters per body
  C.OLK_MAX_BODIES = 200000;    // characters of all bodies together: later mails get a shorter body, never dropped
  C.OLK_MAX_SUBJECT = 300;
  C.OLK_MAX_NAME = 120;
  C.OLK_MAX_ADDRESS = 254;
  C.OUTLOOK_MAX_ROWS = 100;
  C.OUTLOOK_MAX_LABEL = 600;
  C.OUTLOOK_MAX_BODY = 12000;
  C.OUTLOOK_MAX_BODIES = 180000;
  C.OUTLOOK_FIRST_READ = 100;   // rows offered when there is no seen list yet
  C.OUTLOOK_MAX_SEEN = 300;
  C.OUTLOOK_BODY_REASONS = ['browser_in_use', 'compose', 'pane_unavailable', 'unread_changed', 'limit', 'inbox_view', 'chrome_needed'];
  // A data-convid value: base64-like, no spaces, no pipe. Anything else is not a row we can trust.
  var OWA_REF = /^[A-Za-z0-9+\/=_.:-]{8,300}$/;
  var OWA_CTRL = new RegExp('[\\u0000-\\u001F\\u007F-\\u009F\\u2028\\u2029]', 'g');

  C.outlookRefOk = function (v) { return typeof v === 'string' && OWA_REF.test(v); };

  // The row's label as the reader keeps it: one line, whitespace collapsed, at most 600 characters.
  C.outlookLabel = function (v) {
    if (typeof v !== 'string') return null;
    var s = v.replace(OWA_CTRL, ' ').replace(/\s+/g, ' ').trim();
    var cps = Array.from(s);
    if (cps.length > C.OUTLOOK_MAX_LABEL) s = cps.slice(0, C.OUTLOOK_MAX_LABEL).join('').trim();
    return s || null;
  };

  // Rows from the page (or a file) checked again: valid ref, a label, unread from the label, no repeats, at most 100.
  // Returns {rows, bad}: bad counts the rows that were refused.
  C.outlookRows = function (list) {
    var out = [], seen = Object.create(null), bad = 0;
    arr(list).forEach(function (r) {
      if (out.length >= C.OUTLOOK_MAX_ROWS) return;
      var label = isObj(r) ? C.outlookLabel(r.label) : null;
      if (!isObj(r) || !C.outlookRefOk(r.ref) || label === null) { bad++; return; }
      if (seen[r.ref]) return;
      seen[r.ref] = true;
      out.push({ ref: r.ref, label: label, unread: label.indexOf('Unread') === 0 });
    });
    return { rows: out, bad: bad };
  };

  C.outlookLink = function (host) {
    return C.OUTLOOK_HOSTS.indexOf(host) >= 0 ? 'https://' + host + '/mail/' : null;
  };

  function outlookBodyRefOk(v) {
    return typeof v === 'string' && v.indexOf('owab:') === 0 && v.length <= 300 && C.outlookRefOk(v.slice(5));
  }

  // Keep only the Outlook message link observed during the read, tied to the same inbox conversation.
  function outlookBodyLink(value, host, message) {
    var base = 'https://' + host;
    if (C.OUTLOOK_HOSTS.indexOf(host) < 0 || typeof value !== 'string' || value.indexOf(base + '/') !== 0) return null;
    var path = value.slice(base.length);
    var match = /^\/mail\/(?:\d+\/)?inbox\/id\/([A-Za-z0-9+_.=%:-]+)(?:\/sxs\/([A-Za-z0-9+_.=%:-]+))?\/?$/.exec(path);
    if (!match || match[0] !== path) return null;
    try {
      if (decodeURIComponent(match[1]) !== message.conversation_ref) return null;
      if (match[2] && decodeURIComponent(match[2]) !== message.ref.slice(5)) return null;
      return value;
    } catch (e) { return null; }
  }

  C.outlookWebBodies = function (list, rows, host) {
    var out = [], left = C.OUTLOOK_MAX_BODIES, seen = new Set();
    var refs = new Set(rows.map(function (r) { return r.ref; }));
    arr(list).forEach(function (m) {
      if (!isObj(m) || !refs.has(m.conversation_ref) || !outlookBodyRefOk(m.ref) || seen.has(m.ref)) return;
      if (out.length >= C.OUTLOOK_MAX_ROWS || left <= 0) return;
      var text = typeof m.body === 'string' ? m.body : '';
      var cap = Math.min(C.OUTLOOK_MAX_BODY, left);
      var body = C.olkText(text, cap);
      if (!body) return;
      var when = C.parseISO(m.received);
      var f = isObj(m.from) ? m.from : {};
      out.push({
        ref: m.ref,
        conversation_ref: m.conversation_ref,
        from: { name: C.olkText(f.name, C.OLK_MAX_NAME) || null, address: C.olkText(f.address, C.OLK_MAX_ADDRESS) || null },
        subject: C.olkText(m.subject, C.OLK_MAX_SUBJECT),
        received: when ? C.isoLocal(when) : null,
        received_label: C.olkText(m.received_label, 120) || null,
        unread: typeof m.unread === 'boolean' ? m.unread : null,
        body: body,
        truncated: m.truncated === true || C.olkLength(text) > cap,
        link: outlookBodyLink(m.link, host, m)
      });
      left -= C.olkLength(body);
      seen.add(m.ref);
    });
    return out;
  };

  // ----- app route (section 25) -----
  // A ref of the app route: "olk:" and Outlook's own record id of the message (a whole number).
  var OLK_REF = /^olk:[1-9][0-9]{0,14}$/;
  C.olkRefOk = function (v) { return typeof v === 'string' && OLK_REF.test(v); };

  // The first `max` characters (code points: an emoji or a pair is never split) of a string, without
  // turning a long body into an array first.
  function cutChars(s, max) {
    if (s.length <= max) return s;
    var i = 0, n = 0;
    while (i < s.length && n < max) {
      var c = s.charCodeAt(i), d = s.charCodeAt(i + 1);
      i += c >= 0xD800 && c <= 0xDBFF && d >= 0xDC00 && d <= 0xDFFF ? 2 : 1;
      n++;
    }
    return s.slice(0, i);
  }
  C.olkLength = function (s) { return Array.from(String(s)).length; };

  // Text from his mail app made into one line: control characters and line breaks become spaces, whitespace
  // runs become one space, at most `max` characters. Anything that is not a string gives "".
  C.olkText = function (v, max) {
    if (typeof v !== 'string' || !(max > 0)) return '';
    return cutChars(v.replace(OWA_CTRL, ' ').replace(/\s+/g, ' ').trim(), max).trim();
  };

  // Mails of the app route checked again: a valid ref, a received date and an unread flag, no repeats, at most 100;
  // subject, sender and body made one line and cut; all bodies together at most 200,000 characters (in list
  // order, so a later mail gets a shorter body or none, and is never dropped).
  C.olkMails = function (list) {
    var out = [], seen = Object.create(null), left = C.OLK_MAX_BODIES;
    arr(list).forEach(function (m) {
      if (out.length >= C.OLK_MAX_MAILS || !isObj(m) || !C.olkRefOk(m.ref) || seen[m.ref]) return;
      var when = C.parseISO(m.received);
      if (!when || typeof m.unread !== 'boolean') return;
      var f = isObj(m.from) ? m.from : {};
      var body = C.olkText(m.body, Math.min(C.OLK_MAX_BODY, left));
      left -= C.olkLength(body);
      seen[m.ref] = true;
      out.push({
        ref: m.ref,
        from: { name: C.olkText(f.name, C.OLK_MAX_NAME) || null, address: C.olkText(f.address, C.OLK_MAX_ADDRESS) || null },
        subject: C.olkText(m.subject, C.OLK_MAX_SUBJECT),
        received: C.isoLocal(when),
        unread: m.unread,
        body: body
      });
    });
    return out;
  };

  // work/outlook.json of this run, checked, or null when the reader did not run. `now` must equal its
  // read_at (refresh.sh passes the same NOW to the reader, prep.js and store.js), so a file left by
  // another run never counts. A file that does not parse, or an ok web one without a known host, reads as error.
  // An app file never has a browser or a host (there is no web address for a mail in the app).
  C.readOutlook = function (home, now) {
    var P = C.paths(home);
    if (!C.exists(P.outlook)) return null;
    var f = C.readJSON(P.outlook);
    if (!isObj(f) || typeof f.read_at !== 'string' || (now && f.read_at !== now)) return null;
    var route = f.route === 'app' ? 'app' : 'web';
    var state = C.OUTLOOK_STATES.indexOf(f.state) >= 0 ? f.state : 'error';
    var host = route === 'web' && C.OUTLOOK_HOSTS.indexOf(f.host) >= 0 ? f.host : null;
    var since = route === 'app' && C.parseISO(f.since) ? f.since : null;
    var out = {
      state: state,
      route: route,
      app_state: C.OLK_STATES.indexOf(f.app_state) >= 0 ? f.app_state : null,
      browser: route === 'web' && (f.browser === 'safari' || f.browser === 'chrome') ? f.browser : null,
      host: host,
      read_at: f.read_at,
      since: since,
      mails: []
    };
    if (state === 'ok') {
      if (route === 'app') out.mails = C.olkMails(f.mails);
      else if (!host) out.state = 'error';
      else out.mails = C.outlookRows(f.mails).rows;
    }
    if (route === 'web' && f.body_mode === 'full') {
      out.body_mode = 'full';
      out.messages = state === 'ok' ? C.outlookWebBodies(f.messages, out.mails, host) : [];
      var complete = new Set(out.messages.filter(function (m) { return !m.truncated; }).map(function (m) { return m.conversation_ref; }));
      out.messages.forEach(function (m) { if (m.truncated) complete.delete(m.conversation_ref); });
      out.body_covered = arr(f.body_covered).filter(function (ref) { return complete.has(ref); });
      var rowRefs = new Set(out.mails.map(function (m) { return m.ref; }));
      out.body_attempted = arr(f.body_attempted).filter(function (ref) { return rowRefs.has(ref); });
      out.body_complete = out.state === 'ok' && f.body_complete === true && out.messages.length === arr(f.messages).length &&
        !out.messages.some(function (m) { return m.truncated; }) && out.body_covered.length === arr(f.body_covered).length;
      out.body_reason = C.OUTLOOK_BODY_REASONS.indexOf(f.body_reason) >= 0 ? f.body_reason : null;
      out.focused_inbox = f.focused_inbox === true;
    }
    return out;
  };

  function hasOwn(o, k) { return Object.prototype.hasOwnProperty.call(o, k); }

  // data/outlook-seen.json as {ref: hash} (no prototype), or null when there is none yet (first read).
  // App and web refs, plus body:<conversation ref> and tried:<conversation ref>, share it.
  function bodyCoverageRef(ref) { return 'body:' + ref; }
  function bodyAttemptRef(ref) { return 'tried:' + ref; }

  C.readOutlookSeen = function (home) {
    var f = C.readJSON(C.paths(home).outlookSeen);
    if (!isObj(f)) return null;
    var out = Object.create(null);
    Object.keys(f).forEach(function (k) {
      var ref = k.replace(/^(body:|tried:|owab:)/, '');
      var refOk = C.outlookRefOk(ref) || C.olkRefOk(ref);
      if (refOk && typeof f[k] === 'string' && /^[0-9a-z]{1,13}$/.test(f[k])) out[k] = f[k];
    });
    return out;
  };

  C.outlookHash = function (label) { return C.hash36(label); };
  // What the seen list keeps for a row: the hash of its label (web), or of its ref (app: only the ref counts).
  function seenHash(m) { return C.outlookHash(typeof m.label === 'string' ? m.label : m.ref); }

  C.outlookNeedsBody = function (row, seen) {
    return !seen || seen[bodyCoverageRef(row.ref)] !== C.outlookHash(row.label);
  };

  C.outlookBodyAttempted = function (row, seen) {
    return !!seen && seen[bodyAttemptRef(row.ref)] === C.outlookHash(row.label);
  };

  C.outlookOfferedBodies = function (reader, seen) {
    return arr(reader.messages).filter(function (m) { return !seen || seen[m.ref] !== C.outlookHash(m.body); });
  };

  // What goes to the prompt. Web: new refs and refs whose label changed; first read, the first 100 only.
  // App (section 25): SINCE already chose the mail; a ref offered by an earlier applied run is not offered again.
  C.outlookOffered = function (reader, seen) {
    var rows = reader && reader.state === 'ok' ? arr(reader.mails) : [];
    if (reader && reader.route === 'app') return seen ? rows.filter(function (m) { return !hasOwn(seen, m.ref); }) : rows;
    var covered = new Set(arr(reader && reader.body_covered));
    rows = rows.filter(function (m) { return !covered.has(m.ref) && C.outlookNeedsBody(m, seen); });
    if (!seen) return rows.slice(0, C.OUTLOOK_FIRST_READ);
    return rows.filter(function (m) { return !hasOwn(seen, m.ref) || seen[m.ref] !== C.outlookHash(m.label); });
  };

  // The seen list after an applied run: the rows of this read last (newest), older entries before them,
  // at most 300 (oldest dropped).
  C.outlookSeenNext = function (reader, seen) {
    var cur = Object.create(null);
    var covered = new Set(arr(reader && reader.body_covered));
    var attempted = new Set(arr(reader && reader.body_attempted));
    arr(reader && reader.mails).forEach(function (m) {
      cur[m.ref] = seenHash(m);
      if (covered.has(m.ref) || (seen && !C.outlookNeedsBody(m, seen))) cur[bodyCoverageRef(m.ref)] = cur[m.ref];
      else if (attempted.has(m.ref) || C.outlookBodyAttempted(m, seen)) cur[bodyAttemptRef(m.ref)] = cur[m.ref];
    });
    arr(reader && reader.messages).forEach(function (m) {
      cur[m.ref] = C.outlookHash(m.body);
    });
    var order = seen ? Object.keys(seen).filter(function (k) { return !hasOwn(cur, k); }) : [];
    order = order.concat(Object.keys(cur));
    var out = {};
    var full = reader && reader.body_mode === 'full';
    // A conversation can need one preview/coverage key pair plus several independent message refs.
    order.slice(-(full || order.some(function (k) { return /^(body:|tried:|owab:)/.test(k); }) ?
      3 * C.OUTLOOK_MAX_SEEN : C.OUTLOOK_MAX_SEEN)).forEach(function (k) {
      Object.defineProperty(out, k, { value: hasOwn(cur, k) ? cur[k] : seen[k], enumerable: true, writable: true, configurable: true });
    });
    return out;
  };

  // ---------- status messages (section 7) ----------

  var MESSAGES = {
    claude_missing: ['error', "Claude Code can't be found on this Mac, so nothing was updated. Ask Islam to check the setup."],
    signed_out: ['error', 'Claude Code is signed out, so nothing was updated. Open Claude Code and sign in again.'],
    usage_high: ['info', 'Skipped an update to save your Claude allowance ({pct}% of the 5-hour limit used). Next try at {time}.'],
    timeout: ['error', 'The last update took too long and was stopped. Showing earlier data. Next try at {time}.'],
    invalid_run: ['error', "The last update didn't finish properly. Showing earlier data. Next try at {time}."],
    success: [null, null]
  };
  C.MESSAGE_CODES = Object.keys(MESSAGES);

  // {message, level} for a section 7 case, or null for an unknown code.
  C.messageFor = function (code, vars) {
    var m = MESSAGES[code];
    if (!m) return null;
    if (m[1] === null) return { message: null, level: null };
    vars = vars || {};
    var text = m[1].replace(/\{(\w+)\}/g, function (all, k) {
      return vars[k] === undefined || vars[k] === null ? all : String(vars[k]);
    });
    return { message: text, level: m[0] };
  };

  return C;
})();
