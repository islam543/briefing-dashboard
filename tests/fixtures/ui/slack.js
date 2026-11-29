// Test fixture. Fake data for the dashboard: Slack connected and on, with a Slack access request (draft, Mail app, copy and Open in Slack), a Slack email-type item, a Slack deadline and one Gmail item for contrast. Fixed clock: ?now=2026-11-09T09:00:00+03:00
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
   },
   "slack": {
    "state": "ok",
    "detail": null,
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
  }
 ],
 "meeting_outcomes": [],
 "items": [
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
   "importance": "medium",
   "status": "open",
   "due_date": null,
   "due_time": null,
   "owner": null,
   "link": "https://mail.google.com/mail/u/0/#inbox/FAKEACC01",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-08T17:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": [],
   "send_to_name": "Omar Hassan",
   "send_to_email": "omar.hassan@example.com",
   "draft_subject": "Access request: SAP read access for Sara Ali",
   "draft_body": "Hi Omar,\nRana Idris asked for read access to SAP for Sara Ali, who joins Finance next week.\nPlease accept or decline by reply.\nThanks",
   "sent_at": null,
   "sent_ref": null,
   "answer": null,
   "answer_at": null,
   "answer_ref": null,
   "kind": "access_request",
   "id": "i_acc01",
   "title": "SAP read access for Sara Ali",
   "summary": "Rana asks you to pass on read access to SAP for Sara Ali, who joins Finance next week.",
   "from": "Rana Idris",
   "source": "gmail",
   "ref": "thracc01",
   "received_at": "2026-11-08T10:00:00+03:00"
  },
  {
   "id": "i_sl01",
   "kind": "access_request",
   "title": "Finance dashboard access for Omar Hassan",
   "summary": "Sara asks you to arrange access to the finance dashboard for Omar Hassan.",
   "importance": "medium",
   "status": "open",
   "due_date": null,
   "due_time": null,
   "owner": null,
   "from": "Sara Ali",
   "source": "slack",
   "ref": "1794201000.123456",
   "link": "https://example.slack.com/archives/C0123ABCDEF/p1794201000123456",
   "received_at": "2026-11-09T08:10:00+03:00",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-09T07:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": [],
   "send_to_name": "Omar Hassan",
   "send_to_email": "omar.hassan@example.com",
   "draft_subject": "Access request: finance dashboard for Omar Hassan",
   "draft_body": "Hi Omar,\nSara Ali asked for access to the finance dashboard for you.\nPlease accept or decline by reply.\nThanks",
   "sent_at": null,
   "sent_ref": null,
   "answer": null,
   "answer_at": null,
   "answer_ref": null
  },
  {
   "id": "i_sl02",
   "kind": "important_email",
   "title": "Vendor contract needs your decision before Thursday",
   "summary": "Laila is waiting for your yes or no on the renewal terms in #procurement.",
   "importance": "high",
   "status": "open",
   "due_date": null,
   "due_time": null,
   "owner": null,
   "from": "Laila Nasser",
   "source": "slack",
   "ref": "1794195000.000200",
   "link": "https://example.slack.com/archives/C0456GHIJKL/p1794195000000200",
   "received_at": "2026-11-09T06:30:00+03:00",
   "meeting_id": null,
   "needs_reply": true,
   "first_seen_at": "2026-11-09T07:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  },
  {
   "id": "i_sl03",
   "kind": "deadline",
   "title": "Send the Q4 headcount plan",
   "summary": "Yousef asked in #hr-planning for the plan by 12 November.",
   "importance": "medium",
   "status": "open",
   "due_date": "2026-11-12",
   "due_time": null,
   "owner": null,
   "from": "Yousef Karim",
   "source": "slack",
   "ref": "1794100000.000300",
   "link": "https://example.slack.com/archives/C0789MNOPQR/p1794100000000300",
   "received_at": "2026-11-08T04:00:00+03:00",
   "meeting_id": null,
   "needs_reply": false,
   "first_seen_at": "2026-11-09T07:00:00+03:00",
   "updated_at": "2026-11-09T07:02:00+03:00",
   "origin": "ai",
   "locked": []
  }
 ],
 "findings": [],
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
 "page_token": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
};
