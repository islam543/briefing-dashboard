# Your Briefing page

One page on your Mac that shows what needs you today: meetings, deadlines, decisions and the emails that matter. Claude reads your mail and calendar every 2 hours, from 7:00 to 21:00, and updates the page. You don't have to open Claude for it.

## Before you start

- Claude Code is on your Mac and you are signed in with your Claude account.
- In Claude, open Settings, then Connectors, and connect **Gmail** and **Google Calendar**. For Outlook and Teams, connect **Microsoft 365**. Each one is a normal Google or Microsoft sign-in page. If Outlook is a work account, your IT team may need to approve Claude once. In the meantime the page reads Outlook from your browser (see "Outlook in your browser" below).
- Optional: connect **Slack** there too. Claude then reads the Slack messages that mention you in channels and group chats you are in (never direct messages) and lists them like mail. It can only read Slack: every Slack tool that writes is blocked. The page has a Slack switch to turn it off.

## Installing

Islam does this with you. It takes about 10 minutes and asks you nothing. You may see a Google or Microsoft sign-in page.

At the end **Briefing Dashboard** opens in its own window. Its icon, a white square with a B, stays in your Dock.

## Opening it

Click **Briefing Dashboard** in your Dock. You don't need Terminal, Finder or a browser for it.

- Closing the window keeps it in the Dock. Click the icon to bring it back. **Command-Q** quits it.
- The page updates by itself, whether the window is open or not.
- Links to an email, a meeting or a Slack message open in your browser.

## New versions

You install it only once. After that, Islam sends you one file when there is a new version, for example "Briefing Dashboard Update 1.2.0.bdupdate".

1. Double-click the file, or drag it onto the **Briefing Dashboard** icon in your Dock.
2. A window asks "Install Briefing Dashboard update 1.2.0?". Click **Install**. Pressing Return cancels, on purpose.
3. Briefing Dashboard closes and opens again by itself. Your page, your changes and your settings stay.

You don't need Terminal for it. The app only installs files that Islam made: each one carries his digital signature (a code that only his computer can make), and the app checks it before anything else. If you see a message instead:

- "This file is not a Briefing Dashboard update from Islam.": don't use that file. Tell Islam.
- "This update is older than the version you have.": nothing to do. You already have a newer one.
- "This update file is damaged.": ask Islam to send it again.
- "An update is already being installed. Wait a minute, then try again.": one is still running. Wait a minute.
- "The update could not be installed. Tell Islam.": the version you had keeps working. Send Islam a screenshot.

## Outlook in your browser

1. In Chrome’s Mac menu bar, choose **View → Developer → Allow JavaScript from Apple Events**. [Chromium instructions](https://www.chromium.org/developers/applescript/)
2. Sign in to Outlook Web and open **Settings → Mail → Message handling**. Under **Mark as read**, choose **Don’t automatically mark items as read**. Under **Read receipts**, choose **Never send a response** and save. [Microsoft’s mail settings](https://support.microsoft.com/en-us/outlook/mail-settings)
3. If Outlook shows **Focused** and **Other**, turn off **Focused Inbox** so the dashboard can see all inbox messages. Leave the inbox open in Chrome with the reading pane on. You can leave an inbox message selected. [Microsoft’s Focused Inbox instructions](https://support.microsoft.com/en-us/outlook/mail/focused-inbox-for-outlook)
4. In Briefing Dashboard, open **Settings**, turn on **Read full messages from Outlook Web in Chrome**, and save. Keep the Chrome window with Outlook at least partly visible on screen (not minimised, not fully covered, not on another desktop) while another app is in front. When Chrome is fully hidden, the update reads previews only.

The dashboard uses message text for summaries, action items, and deadlines. It reports partial coverage when it reaches the reading limit or a body is unavailable.

For previews in Safari, open **Safari → Settings → Advanced**, select **Show features for web developers**, then enable **Allow JavaScript from Apple Events** in the **Developer** tab.

## Using the page

- **The line at the top**: when the page was last updated, when the next update is, and whether Gmail, Calendar, Outlook and Slack were read.
- **Refresh now** starts an update and shows the result when it’s ready. For Outlook Web, keep the Chrome inbox open and unminimized while the dashboard is in front.
- **Needs you**: the main card. Everything that is yours to do, from Gmail, Outlook, Teams, Slack and what you added yourself, most urgent first: overdue, due today or tomorrow, access requests to send and messages waiting for your reply, then the rest. Each row starts with what to do (Reply, Deadline, To do or Access request) and why it is in that place: the due date, when it arrived, when you were asked, or "No date". Red means overdue or due within 2 days. The first 7 show; **Show N more** shows the rest. **Add** adds a deadline, a to do or an access request.
- **Access requests**: emails asking you to arrange access for someone. Until you send one, it is in Needs you. Each one names the person it should go to, taken from the email, and has a ready message. **Open draft** opens it as a draft in Gmail or Outlook on the web, and you press Send yourself. Under **Message** you can read it first, open it **In Mail app** instead, or **Copy message**. Claude never sends or drafts anything. At the next update it checks your sent mail and marks the request as sent; it then moves to **Access requests sent**, where you see the answer. You can also tick Sent or set the answer in Edit.
- **Waiting on others**: the ones someone else owns, soonest first.
- **Other emails and messages**: important ones that don't need your reply.
- **Meeting outcomes**: what came out of recent meetings, the decisions, and who does what by when.
- **Decisions**: what was decided, by whom and when.
- **Findings**: up to 5 things that are building up across your mail.
- **Settings**: the button at the top opens a window for the update times, how many emails Claude reads in full, the people and topics that matter to you, senders to ignore, and your own instructions to Claude. Save asks you to confirm in the Briefing Helper window, like every other change you make on the page. Your instructions can't make Claude send, reply, change or delete anything.

A card with nothing in it is left out. The page stays white even when your Mac is in dark mode.

Every item has a link to the original email or event, so you can check it in one click. Claude writes the summaries and can get one wrong.

## Suggested skills

Sometimes Claude notices work you do again and again, like a weekly update you write by hand. It suggests a "skill": written steps Claude can follow for you next time. Each suggestion shows what Claude noticed, what it learned from your emails, and what it would do.

- **Add this skill**: your Mac asks you to confirm. After that, when you ask Claude for that task, it follows the steps.
- **Ask Claude to change it**: type what should be different. Claude rewrites the suggestion in about a minute.
- **Not now**: hides the suggestion. Claude won't suggest it again.

Nothing is added without your OK. These buttons work through a small app called Briefing Helper, which asks you to confirm each one. Your Mac may ask to allow notifications from Briefing Helper: choose Allow.

## What it never does

It never sends, deletes, replies to or changes any email or meeting. It only reads your mail and calendar. The only things it ever adds to your Mac are a skill you said yes to and a new version you chose to install.

## When something looks wrong

The line at the top of the page says why, for example that Claude is signed out or that an update was skipped. Take a screenshot (Command-Shift-3) and send it to Islam.

If the window says "Briefing Dashboard is not installed yet", double-click Install Briefing Dashboard again.

The page only updates while your Mac is on. If it was asleep, it catches up when you open the lid.
