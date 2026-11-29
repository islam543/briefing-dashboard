// Test fixture. Fake data for the dashboard with a fake page token and saved settings (contract section 17): changed update times, a 3-day due-soon window, people, topics, an ignore list and his own instructions.
// Fixed clock: ?now=2026-11-09T09:00:00+03:00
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
   "hours": [8, 12, 16],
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
 "meetings": [
  {
   "id": "m_a1",
   "source": "google_calendar",
   "ref": "evta1",
   "title": "Weekly leadership sync",
   "start": "2026-11-05T10:00:00+03:00",
   "end": "2026-11-05T11:00:00+03:00",
   "all_day": false,
   "online": true,
   "location": null,
   "organizer": "You",
   "attendee_count": 7,
   "my_response": "organizer",
   "link": "https://www.google.com/calendar/event?eid=FAKEa1"
  },
  {
   "id": "m_a2",
   "source": "google_calendar",
   "ref": "evta2",
   "title": "Vendor review: cloud contract",
   "start": "2026-11-08T13:00:00+03:00",
   "end": "2026-11-08T14:00:00+03:00",
   "all_day": false,
   "online": false,
   "location": "Board room 2",
   "organizer": null,
   "attendee_count": 5,
   "my_response": "accepted",
   "link": "https://www.google.com/calendar/event?eid=FAKEa2"
  },
  {
   "id": "m_b1",
   "source": "google_calendar",
   "ref": "evtb1",
   "title": "Daily stand-up",
   "start": "2026-11-09T08:00:00+03:00",
   "end": "2026-11-09T08:30:00+03:00",
   "all_day": false,
   "online": true,
   "location": null,
   "organizer": null,
   "attendee_count": 9,
   "my_response": "accepted",
   "link": "https://www.google.com/calendar/event?eid=FAKEb1"
  },
  {
   "id": "m_b2",
   "source": "google_calendar",
   "ref": "evtb2",
   "title": "Budget review with Finance",
   "start": "2026-11-09T10:00:00+03:00",
   "end": "2026-11-09T11:00:00+03:00",
   "all_day": false,
   "online": true,
   "location": null,
   "organizer": "Sara (Finance)",
   "attendee_count": 4,
   "my_response": "accepted",
   "link": "https://www.google.com/calendar/event?eid=FAKEb2"
  },
  {
   "id": "m_b3",
   "source": "google_calendar",
   "ref": "evtb3",
   "title": "Interview: Senior Product Designer",
   "start": "2026-11-09T14:00:00+03:00",
   "end": "2026-11-09T15:00:00+03:00",
   "all_day": false,
   "online": false,
   "location": "Meeting room 4",
   "organizer": null,
   "attendee_count": 3,
   "my_response": "needs_action",
   "link": "https://www.google.com/calendar/event?eid=FAKEb3"
  },
  {
   "id": "m_c1",
   "source": "google_calendar",
   "ref": "evtc1",
   "title": "Quarterly planning workshop",
   "start": "2026-11-10T09:00:00+03:00",
   "end": "2026-11-10T12:00:00+03:00",
   "all_day": false,
   "online": false,
   "location": "Main hall",
   "organizer": "Strategy office",
   "attendee_count": 18,
   "my_response": "accepted",
   "link": "https://www.google.com/calendar/event?eid=FAKEc1"
  },
  {
   "id": "m_d1",
   "source": "google_calendar",
   "ref": "evtd1",
   "title": "1:1 with Omar",
   "start": "2026-11-12T15:00:00+03:00",
   "end": "2026-11-12T15:30:00+03:00",
   "all_day": false,
   "online": true,
   "location": null,
   "organizer": null,
   "attendee_count": 2,
   "my_response": "accepted",
   "link": "https://www.google.com/calendar/event?eid=FAKEd1"
  },
  {
   "id": "m_d2",
   "source": "google_calendar",
   "ref": "evtd2",
   "title": "National Day (office closed)",
   "start": "2026-11-18T00:00:00+03:00",
   "end": "2026-11-19T00:00:00+03:00",
   "all_day": true,
   "online": false,
   "location": null,
   "organizer": null,
   "attendee_count": null,
   "my_response": null,
   "link": "https://www.google.com/calendar/event?eid=FAKEd2"
  }
 ],
 "meeting_outcomes": [
  {
   "id": "o_m_a2",
   "meeting_id": "m_a2",
   "meeting_title": "Vendor review: cloud contract",
   "meeting_start": "2026-11-08T13:00:00+03:00",
   "summary": "The team agreed to renew the cloud contract for one year only, pending a lower price for storage.",
   "decisions": [
    "Renew for 12 months, not 36",
    "Ask the vendor for a revised storage price by Thursday"
   ],
   "action_items": [
    {
     "task": "Send the revised price request to the vendor",
     "owner": "Omar Haddad",
     "due_date": "2026-11-12"
    },
    {
     "task": "Confirm budget line with Finance",
     "owner": "You",
     "due_date": null
    }
   ],
   "evidence": [
    {
     "source": "gmail",
     "ref": "thr11",
     "link": "https://mail.google.com/mail/u/0/#inbox/FAKE11",
     "label": "Re: Cloud contract review: next steps"
    }
   ],
   "updated_at": "2026-11-08T21:02:00+03:00"
  },
  {
   "id": "o_m_a1",
   "meeting_id": "m_a1",
   "meeting_title": "Weekly leadership sync",
   "meeting_start": "2026-11-05T10:00:00+03:00",
   "summary": "Hiring freeze stays until January. Two open roles move forward as exceptions.",
   "decisions": [
    "Keep the hiring freeze until January",
    "Approve 2 exceptions: data engineer and product designer"
   ],
   "action_items": [],
   "evidence": [
    {
     "source": "gmail",
     "ref": "thr12",
     "link": "https://mail.google.com/mail/u/0/#inbox/FAKE12",
     "label": "Minutes: leadership sync 5 Nov"
    }
   ],
   "updated_at": "2026-11-06T09:02:00+03:00"
  }
 ],
 "items": [
  {
   "id": "i_21",
   "kind": "deadline",
   "title": "Submit Q4 budget revisions to Finance",
   "summary": "Sara needs your revised Q4 numbers to close the budget pack. It was due Friday.",
   "importance": "high",
   "status": "open",
   "due_date": "2026-11-07",
   "due_time": null,
   "owner": "You",
   "from": "Sara (Finance)",
   "source": "gmail",
   "ref": "thr21",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE21",
   "received_at": "2026-11-05T16:20:00+03:00",
   "meeting_id": null,
   "needs_reply": true,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "i_22",
   "kind": "deadline",
   "title": "Approve the vendor shortlist",
   "summary": "Procurement can only issue the tender once you approve the shortlist of 3 vendors.",
   "importance": "high",
   "status": "open",
   "due_date": "2026-11-09",
   "due_time": "17:00",
   "owner": "You",
   "from": "Procurement",
   "source": "gmail",
   "ref": "thr22",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE22",
   "received_at": "2026-11-08T18:05:00+03:00",
   "meeting_id": null,
   "needs_reply": true,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "i_23",
   "kind": "deadline",
   "title": "Board pack slides to the board office",
   "summary": "Your section of the board pack (strategy update, 4 slides) is due tomorrow at noon.",
   "importance": "medium",
   "status": "open",
   "due_date": "2026-11-10",
   "due_time": "12:00",
   "owner": "Sara",
   "from": "Board office",
   "source": "gmail",
   "ref": "thr23",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE23",
   "received_at": "2026-11-04T11:00:00+03:00",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": [
    "due_date",
    "owner"
   ]
  },
  {
   "id": "i_24",
   "kind": "deadline",
   "title": "Send the revised storage price request",
   "summary": "Agreed at the vendor review. Omar owns it.",
   "importance": "medium",
   "status": "open",
   "due_date": "2026-11-12",
   "due_time": null,
   "owner": "Omar Haddad",
   "from": "Omar Haddad",
   "source": "gmail",
   "ref": "thr24",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE24",
   "received_at": "2026-11-08T15:40:00+03:00",
   "meeting_id": "m_a2",
   "needs_reply": false,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "i_25",
   "kind": "deadline",
   "title": "Annual compliance training",
   "summary": "All managers must finish the online course this month.",
   "importance": "low",
   "status": "open",
   "due_date": "2026-11-21",
   "due_time": null,
   "owner": "You",
   "from": "HR",
   "source": "gmail",
   "ref": "thr25",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE25",
   "received_at": "2026-11-03T09:00:00+03:00",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "i_26",
   "kind": "action_item",
   "title": "Confirm the budget line for the cloud renewal",
   "summary": "Finance asked which cost center the renewal should sit under.",
   "importance": "medium",
   "status": "removed",
   "due_date": null,
   "due_time": null,
   "owner": "You",
   "from": "Sara (Finance)",
   "source": "gmail",
   "ref": "thr26",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE26",
   "received_at": "2026-11-08T17:30:00+03:00",
   "meeting_id": "m_a2",
   "needs_reply": false,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": [
    "status"
   ]
  },
  {
   "id": "i_31",
   "kind": "decision",
   "title": "Cloud contract renewed for 12 months, not 36",
   "summary": "Decided by you and Omar at the vendor review, pending a better storage price.",
   "importance": "medium",
   "status": "open",
   "due_date": null,
   "due_time": null,
   "owner": null,
   "from": "Omar Haddad",
   "source": "gmail",
   "ref": "thr31",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE31",
   "received_at": "2026-11-08T15:40:00+03:00",
   "meeting_id": "m_a2",
   "needs_reply": false,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "i_32",
   "kind": "decision",
   "title": "اعتماد خطة التدريب للربع الأول",
   "summary": "HR approved the Q1 training plan (title in Arabic as sent). Rollout starts in January.",
   "importance": "low",
   "status": "open",
   "due_date": null,
   "due_time": null,
   "owner": null,
   "from": "HR",
   "source": "gmail",
   "ref": "thr32",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE32",
   "received_at": "2026-11-07T10:00:00+03:00",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "i_33",
   "kind": "decision",
   "title": "Hiring freeze stays until January, with 2 exceptions",
   "summary": "Decided at the leadership sync on 5 November.",
   "importance": "high",
   "status": "open",
   "due_date": null,
   "due_time": null,
   "owner": null,
   "from": "CEO office",
   "source": "gmail",
   "ref": "thr33",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE33",
   "received_at": "2026-11-06T09:00:00+03:00",
   "meeting_id": "m_a1",
   "needs_reply": false,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "i_41",
   "kind": "important_email",
   "title": "Client escalation: delayed delivery for Al Noor account",
   "summary": "The client says the delivery slipped twice and asks for a call today. Rami is waiting for your go-ahead to offer a discount.",
   "importance": "high",
   "status": "open",
   "due_date": null,
   "due_time": null,
   "owner": null,
   "from": "Rami Saleh",
   "source": "gmail",
   "ref": "thr41",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE41",
   "received_at": "2026-11-09T06:45:00+03:00",
   "meeting_id": null,
   "needs_reply": true,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "i_42",
   "kind": "important_email",
   "title": "<img src=x onerror=alert(1)> Security test: this must show as plain text",
   "summary": "Fixture check: the title above must render as text, never as HTML.",
   "importance": "medium",
   "status": "open",
   "due_date": null,
   "due_time": null,
   "owner": null,
   "from": "Test fixture",
   "source": "gmail",
   "ref": "thr42",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE42",
   "received_at": "2026-11-08T20:00:00+03:00",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "i_43",
   "kind": "important_email",
   "title": "A very long subject line that goes on and on to check that the layout wraps cleanly without overflowing the card or pushing the days-left badge off the edge",
   "summary": "Layout check for long titles.",
   "importance": "low",
   "status": "open",
   "due_date": null,
   "due_time": null,
   "owner": null,
   "from": "Newsletter test",
   "source": "gmail",
   "ref": "thr43",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE43",
   "received_at": "2026-11-08T12:00:00+03:00",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "i_44",
   "kind": "important_email",
   "title": "Offer letter ready for your signature",
   "summary": "HR prepared the offer for the data engineer role and needs your signature in DocuSign.",
   "importance": "medium",
   "status": "open",
   "due_date": null,
   "due_time": null,
   "owner": null,
   "from": "HR",
   "source": "gmail",
   "ref": "thr44",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE44",
   "received_at": "2026-11-08T16:00:00+03:00",
   "meeting_id": null,
   "needs_reply": true,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": [
    "importance"
   ]
  },
  {
   "id": "i_51",
   "kind": "deadline",
   "title": "Old task that is already done",
   "summary": "Must not show on the page.",
   "importance": "high",
   "status": "done",
   "due_date": "2026-11-08",
   "due_time": null,
   "owner": "You",
   "from": "Someone",
   "source": "gmail",
   "ref": "thr51",
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKE51",
   "received_at": "2026-11-07T09:00:00+03:00",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "u_k3m9x2a7q1zb",
   "kind": "action_item",
   "title": "Call the printer about the new banners",
   "due_date": "2026-11-11",
   "summary": "",
   "importance": "medium",
   "status": "open",
   "due_time": null,
   "owner": "You",
   "from": null,
   "source": "manual",
   "ref": null,
   "link": null,
   "received_at": "2026-11-08T15:00:00+03:00",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-08T15:00:00+03:00",
   "updated_at": "2026-11-08T15:00:00+03:00",
   "origin": "user",
   "locked": []
  },
  {
   "id": "u_p8w2n5c4d6ye",
   "kind": "decision",
   "title": "Offsite will be in Doha, not Dubai",
   "due_date": null,
   "summary": "",
   "importance": "medium",
   "status": "open",
   "due_time": null,
   "owner": null,
   "from": null,
   "source": "manual",
   "ref": null,
   "link": null,
   "received_at": "2026-11-08T15:00:00+03:00",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-08T15:00:00+03:00",
   "updated_at": "2026-11-08T15:00:00+03:00",
   "origin": "user",
   "locked": []
  },
  {
   "id": "u_t5r1h7v3b9ka",
   "kind": "deadline",
   "title": "Renew the building access passes",
   "due_date": "2026-11-16",
   "importance": "medium",
   "summary": "",
   "status": "open",
   "due_time": null,
   "owner": null,
   "from": null,
   "source": "manual",
   "ref": null,
   "link": null,
   "received_at": "2026-11-08T15:00:00+03:00",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-08T15:00:00+03:00",
   "updated_at": "2026-11-08T15:00:00+03:00",
   "origin": "user",
   "locked": []
  }
 ],
 "findings": [
  {
   "id": "f_1",
   "title": "Three people are waiting on you about the cloud renewal",
   "detail": "Finance, Procurement and Omar each asked you for a decision in the last two days. One answer would unblock all three.",
   "importance": "high",
   "evidence": [
    {
     "source": "gmail",
     "ref": "thr22",
     "link": "https://mail.google.com/mail/u/0/#inbox/FAKE22",
     "label": "Vendor shortlist approval"
    },
    {
     "source": "gmail",
     "ref": "thr26",
     "link": "https://mail.google.com/mail/u/0/#inbox/FAKE26",
     "label": "Budget line for the renewal"
    },
    {
     "source": "gmail",
     "ref": "thr24",
     "link": "https://mail.google.com/mail/u/0/#inbox/FAKE24",
     "label": "Revised storage price"
    }
   ],
   "updated_at": "2026-11-09T07:02:00+03:00"
  },
  {
   "id": "f_2",
   "title": "The board pack deadline clashes with the planning workshop",
   "detail": "Your slides are due tomorrow at 12:00, and you are in the planning workshop from 09:00 to 12:00.",
   "importance": "medium",
   "evidence": [
    {
     "source": "gmail",
     "ref": "thr23",
     "link": "https://mail.google.com/mail/u/0/#inbox/FAKE23",
     "label": "Board pack slides"
    },
    {
     "source": "google_calendar",
     "ref": "evtc1",
     "link": "https://www.google.com/calendar/event?eid=FAKEc1",
     "label": "Quarterly planning workshop"
    }
   ],
   "updated_at": "2026-11-09T07:02:00+03:00"
  }
 ],
 "skills": {
  "last_learn_at": "2026-11-08T13:05:00+03:00",
  "last_learn_ok": true,
  "proposals": [
   {
    "id": "s_wbu",
    "name": "weekly-board-update",
    "title": "Weekly board update",
    "noticed": "Every Sunday morning you email the board office a short update with highlights, risks and next steps.",
    "frequency": "Every Sunday morning (2 times in 2 weeks)",
    "occurrences": 2,
    "learned": [
     "Three sections in this order: Highlights, Risks, Next week",
     "5 to 8 bullets in total, no attachments",
     "Sent to the board office, with the CEO office in copy",
     "Highlights come from decisions and closed deadlines of the week",
     "Formal but short; ends with: Happy to discuss on Tuesday."
    ],
    "steps": [
     "Collect the week's decisions, closed deadlines and open risks from your mail and meetings",
     "Draft the update in your usual three sections",
     "Show you the draft to edit; it never sends anything"
    ],
    "needs_from_you": [
     "Anything off the record to leave out"
    ],
    "skill_description": "Use when he asks to draft his weekly update to the board office.",
    "skill_body": "## When to use\nWhen he asks for his weekly board update.\n\n## What to gather\n- Decisions and closed deadlines from the last 7 days\n- Open risks raised in email\n\n## Structure\nHighlights, Risks, Next week. 5 to 8 bullets.\n\n## Tone and style\nFormal, short.\n\n## Steps\n1. Gather.\n2. Draft.\n3. Show him the draft.\n\n## Before finishing\nShow him the draft and never send it.",
    "evidence": [
     {
      "source": "gmail",
      "ref": "thr61",
      "link": "https://mail.google.com/mail/u/0/#inbox/FAKE61",
      "label": "Weekly update: 2 Nov"
     },
     {
      "source": "gmail",
      "ref": "thr62",
      "link": "https://mail.google.com/mail/u/0/#inbox/FAKE62",
      "label": "Weekly update: 26 Oct"
     }
    ],
    "state": "pending",
    "version": 1,
    "feedback": [],
    "message": null,
    "proposed_at": "2026-11-08T13:05:00+03:00",
    "updated_at": "2026-11-08T13:05:00+03:00",
    "accepted_at": null,
    "installed_path": null
   },
   {
    "id": "s_iar",
    "name": "interview-feedback-summary",
    "title": "Interview feedback summary",
    "noticed": "After each interview you send HR a short summary with a hire or no-hire call.",
    "frequency": "After each interview (4 times in 2 weeks)",
    "occurrences": 4,
    "learned": [
     "Opens with the decision",
     "Strengths, concerns, and a final line on level"
    ],
    "steps": [
     "Read the interview invite and your notes",
     "Draft the summary for HR"
    ],
    "needs_from_you": [
     "Your notes from the interview"
    ],
    "skill_description": "Use when he asks to write interview feedback for HR.",
    "skill_body": "## When to use\nAfter an interview.\n",
    "evidence": [
     {
      "source": "gmail",
      "ref": "thr63",
      "link": "https://mail.google.com/mail/u/0/#inbox/FAKE63",
      "label": "Feedback: candidate A"
     },
     {
      "source": "gmail",
      "ref": "thr64",
      "link": "https://mail.google.com/mail/u/0/#inbox/FAKE64",
      "label": "Feedback: candidate B"
     }
    ],
    "state": "revising",
    "version": 1,
    "feedback": [
     {
      "at": "2026-11-09T06:50:00+03:00",
      "text": "Make it shorter and add a salary band line",
      "change_summary": null
     }
    ],
    "message": null,
    "proposed_at": "2026-11-07T13:04:00+03:00",
    "updated_at": "2026-11-09T06:50:00+03:00",
    "accepted_at": null,
    "installed_path": null
   },
   {
    "id": "s_inv",
    "name": "invoice-forwarding",
    "title": "Forward invoices to Finance",
    "noticed": "You forward supplier invoices to Finance with the same note.",
    "frequency": "About 3 times a week",
    "occurrences": 6,
    "learned": [
     "Same one-line note"
    ],
    "steps": [
     "Draft the forward"
    ],
    "needs_from_you": [],
    "skill_description": "Use when he asks to forward an invoice to Finance.",
    "skill_body": "## When to use\n...",
    "evidence": [
     {
      "source": "gmail",
      "ref": "thr65",
      "link": "https://mail.google.com/mail/u/0/#inbox/FAKE65",
      "label": "Invoice 1"
     },
     {
      "source": "gmail",
      "ref": "thr66",
      "link": "https://mail.google.com/mail/u/0/#inbox/FAKE66",
      "label": "Invoice 2"
     }
    ],
    "state": "accepted",
    "version": 2,
    "feedback": [
     {
      "at": "2026-11-06T14:00:00+03:00",
      "text": "Add the PO number line",
      "change_summary": "I added a line for the PO number."
     }
    ],
    "message": null,
    "proposed_at": "2026-11-05T13:00:00+03:00",
    "updated_at": "2026-11-06T14:05:00+03:00",
    "accepted_at": "2026-11-06T14:06:00+03:00",
    "installed_path": "/Users/head/.claude/skills/invoice-forwarding"
   },
   {
    "id": "s_dis",
    "name": "newsletter-digest",
    "title": "Newsletter digest",
    "noticed": "Dismissed fixture.",
    "frequency": "Daily",
    "occurrences": 9,
    "learned": [
     "x"
    ],
    "steps": [
     "x"
    ],
    "needs_from_you": [],
    "skill_description": "x",
    "skill_body": "x",
    "evidence": [
     {
      "source": "gmail",
      "ref": "thr67",
      "link": "https://mail.google.com/mail/u/0/#inbox/FAKE67",
      "label": "x"
     },
     {
      "source": "gmail",
      "ref": "thr68",
      "link": "https://mail.google.com/mail/u/0/#inbox/FAKE68",
      "label": "y"
     }
    ],
    "state": "dismissed",
    "version": 1,
    "feedback": [],
    "message": null,
    "proposed_at": "2026-11-04T13:00:00+03:00",
    "updated_at": "2026-11-04T15:00:00+03:00",
    "accepted_at": null,
    "installed_path": null
   }
  ]
 },
 "user_meetings": [
  {
   "id": "um_a1b2c3d4e5f6",
   "source": "manual",
   "ref": null,
   "title": "Lunch with the vendor",
   "start": "2026-11-09T12:30:00+03:00",
   "end": "2026-11-09T13:30:00+03:00",
   "all_day": false,
   "online": false,
   "location": "Cafe Najd",
   "organizer": null,
   "attendee_count": null,
   "my_response": null,
   "link": null,
   "notes": "Ask about the renewal terms"
  },
  {
   "id": "um_g7h8i9j0k1l2",
   "source": "manual",
   "ref": null,
   "title": "Call with the auditor",
   "start": "2026-11-11T11:00:00+03:00",
   "end": "2026-11-11T11:00:00+03:00",
   "all_day": false,
   "online": false,
   "location": null,
   "organizer": null,
   "attendee_count": null,
   "my_response": null,
   "link": null,
   "notes": null
  }
 ],
 "hidden_meetings": [
  "m_b1",
  "m_d1"
 ],
 "removed_findings": [],
 "edit_seq": 3,
 "edited_at": "2026-11-09T08:41:00+03:00",
 "settings": {
  "prefs": {
   "refresh_hours": [
    8,
    12,
    16
   ],
   "meetings_days_ahead": 10,
   "due_soon_days": 3,
   "max_full_reads": 20,
   "important_people": [
    "Sara Ali",
    "ceo@example.com"
   ],
   "flag_topics": [
    "board pack",
    "audit"
   ],
   "ignore_senders": [
    "news@example.com",
    "example.org"
   ],
   "own_instructions": "Mail from the audit team always matters.\nIgnore anything about parking."
  },
  "defaults": {
   "refresh_hours": [
    7,
    9,
    11,
    13,
    15,
    17,
    19,
    21
   ],
   "meetings_days_ahead": 7,
   "due_soon_days": 7,
   "max_full_reads": 15,
   "important_people": [],
   "flag_topics": [],
   "ignore_senders": [],
   "own_instructions": ""
  }
 },
 "page_token": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
};
