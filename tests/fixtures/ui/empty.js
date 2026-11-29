// Test fixture. Healthy update, nothing found: every section shows its empty line. Fixed clock: ?now=2026-11-09T09:00:00+03:00
window.BRIEFING = {
 "schema_version": 1,
 "generated_at": "2026-11-09T07:03:00+03:00",
 "timezone": "Asia/Qatar",
 "status": {
  "last_run_at": "2026-11-09T07:00:00+03:00",
  "last_run_kind": "refresh",
  "last_run_ok": true,
  "last_success_at": "2026-11-09T07:00:00+03:00",
  "message": null,
  "message_level": null,
  "sources": {
   "gmail": {
    "state": "ok",
    "detail": null,
    "checked_at": "2026-11-09T07:02:00+03:00"
   },
   "google_calendar": {
    "state": "ok",
    "detail": null,
    "checked_at": "2026-11-09T07:02:00+03:00"
   },
   "outlook_mail": {
    "state": "not_connected",
    "detail": "Microsoft 365 is not connected in Claude",
    "checked_at": "2026-11-09T07:02:00+03:00"
   },
   "outlook_calendar": {
    "state": "not_connected",
    "detail": "Microsoft 365 is not connected in Claude",
    "checked_at": "2026-11-09T07:02:00+03:00"
   }
  },
  "schedule": {
   "hours": [
    7,
    9,
    11,
    13,
    15,
    17,
    19,
    21
   ],
   "stale_after_hours": 3
  },
  "usage": {
   "five_hour": 0.41,
   "seven_day": 0.22,
   "five_hour_resets_at": "2026-11-09T11:00:00+03:00"
  },
  "runs": [
   {
    "at": "2026-11-09T07:00:00+03:00",
    "kind": "refresh",
    "ok": true,
    "secs": 96,
    "model": "claude-sonnet-5-5",
    "turns": 24,
    "tool_calls": 21,
    "threads_seen": 38,
    "threads_read": 12,
    "items_in": 15,
    "items_kept": 14,
    "dropped_unverified": 1,
    "out_tokens": 6120,
    "note": null
   },
   {
    "at": "2026-11-08T21:00:00+03:00",
    "kind": "refresh",
    "ok": true,
    "secs": 71,
    "model": "claude-sonnet-5-5",
    "turns": 18,
    "tool_calls": 15,
    "threads_seen": 22,
    "threads_read": 8,
    "items_in": 9,
    "items_kept": 9,
    "dropped_unverified": 0,
    "out_tokens": 4410,
    "note": null
   }
  ]
 },
 "meetings": [],
 "meeting_outcomes": [],
 "items": [],
 "findings": [],
 "skills": {
  "last_learn_at": "2026-11-08T13:05:00+03:00",
  "last_learn_ok": true,
  "proposals": []
 }
};
