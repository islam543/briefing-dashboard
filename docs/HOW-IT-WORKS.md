# Briefing Dashboard: how it works (plain version)

Written 11 November 2026, updated 12 November 2026 (the Dock app, Outlook in the browser and new versions as one file). It describes the app as it is installed today.

## What it does

A few times a day, a small job on his Mac asks Claude to read his new mail, his calendar and the Slack messages that mention him. Claude turns that into one page on his Mac:

- **Needs you**: every action that is his, from every source, most urgent first. Replies people are waiting for, his deadlines and to-dos, and access requests he still has to pass on (with the person to send it to and a ready message).
- **Below it, smaller**: things he is waiting on from others, access requests already sent, other important messages, what came out of recent meetings, decisions, and patterns Claude noticed.
- **Suggested skills**: once a day Claude looks for work he repeats and offers to learn it. Nothing is added without his yes.

He can edit, add or remove anything on the page, switch each source on or off, and change the update times in Settings.

## What it reads, and how

The app has no passwords and never signs in to his mail itself. It uses **Claude Code** (the Claude program on his Mac, signed in with his own Claude account) and **connectors** (sign-in links between his Claude account and each app, set up once inside Claude under Connectors).

| App                            | What is read                                                                                                                                                     | How it gets in                     | Limits per update                                                                                                                   |
| ------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| **Gmail**                      | New mail since the last update. Not sent mail, drafts, spam, promotions, social or forums.                                                                       | Claude's Gmail connector           | Looks at sender, subject and first lines of up to about 150 threads; opens at most 15 in full (he can change this in Settings)      |
| **Gmail sent mail**            | Only two things: whether an access request was passed on and answered, and once a day the last 14 days, to spot repeated work                                    | Same connector                     | One search per open access request, at most 8                                                                                       |
| **Google Calendar**            | Events from 3 days back to 7 days ahead, to find what came out of meetings that have ended                                                                       | Claude's Google Calendar connector | Outcomes for at most 5 meetings                                                                                                     |
| **Outlook mail**               | New inbox mail since the last update                                                                                                                             | Claude's Microsoft 365 connector   | Up to 150 messages                                                                                                                  |
| **Outlook calendar and Teams** | Events, and a meeting recap if Teams has one                                                                                                                     | Same Microsoft 365 connector       | Same as Google Calendar                                                                                                             |
| **Slack**                      | Messages that @mention him in public channels, private channels and group chats, and the thread around a mention that asks him something. Never direct messages. | Claude's Slack connector           | Up to 40 mentions looked at, 8 threads opened, 5 profile lookups (to find the email address of a person named in an access request) |

The dashboard can also read full messages from Outlook Web in Chrome. Once this is set up, it uses the reading pane in his signed-in inbox. It flags incomplete coverage at the top of the dashboard. See the setup guide for the Outlook settings that preserve unread status and prevent read receipts.

### How one update works

1. At an update time (every 2 hours from 07:00 to 21:00 unless he changes it), the job starts Claude Code in the background.
2. Claude is given a short list of tools it may use: only the ones that search and read. Everything that sends, replies, deletes or changes is blocked.
3. Claude reads the new mail, the calendar and the Slack mentions, and writes down what needs him.
4. The app checks Claude's answer. Every item must point to a real message that Claude was shown in that update. Anything it cannot match is thrown away.
5. The page is rewritten. If an update fails, the page keeps the last good version and says so.

## What he needs

- **A Mac** that is switched on and awake at update times. If it was asleep, it catches up once when he opens it.
- **Claude Code** installed and signed in with his Claude account (a Pro or Max plan). No API key.
- **Connectors switched on in Claude**: Gmail and Google Calendar. Slack and Microsoft 365 (Outlook) are optional.
- **Nothing extra to open the page.** It is an app in his Dock, **Briefing Dashboard**, that shows the page in its own window. Links to emails and meetings open in his usual browser.
- **For Outlook without the Microsoft 365 connector**: Outlook open in Safari or Chrome, and one browser setting switched on (below).

## Does he need to install anything?

Yes, once. After that, new versions come as one file (see "New versions" below).

1. Unzip `Briefing Dashboard.zip`.
2. Double-click **Install Briefing Dashboard**. It asks nothing and takes a few minutes.
3. The first time, macOS may say it cannot verify the file. Open System Settings, Privacy & Security, and click Open Anyway.
4. At the end **Briefing Dashboard** opens in its own window, and its icon (a white square with a B) stays in his Dock. From then on he opens it from the Dock. He never needs Terminal, Finder or a browser for it.
5. For Outlook in the browser, once: open Outlook in Safari or Chrome, sign in, and leave the tab open on the inbox. Then switch on "Allow JavaScript from Apple Events":
   - Safari: Safari, Settings, Advanced, tick "Show features for web developers". Then the Developer tab, tick "Allow JavaScript from Apple Events".
   - Chrome: View, Developer, "Allow JavaScript from Apple Events".

He does not need Python, Node, Homebrew or a terminal, and he does not run any command each day. The updates run by themselves, whether the app window is open or not.

## New versions

When Islam changes the app, he sends one file, for example "Briefing Dashboard Update 1.2.0.bdupdate", by AirDrop or email.

1. He double-clicks it, or drags it onto the Briefing Dashboard icon in the Dock.
2. The app checks the file. A window asks "Install Briefing Dashboard update 1.2.0?". He clicks **Install** (pressing Return cancels, on purpose).
3. Briefing Dashboard closes and opens again by itself, usually within a minute.

What stays: his page and its data, his edits, his settings and the update times. What changes: the app's own files and the Dock app.

Why it is safe to double-click:

- **Only Islam can make one.** Each file carries a digital signature: a code made with a secret key that stays on Islam's computer. The app has the matching public key, installed with it. It checks the signature before it opens or runs anything inside the file. A changed or made-up file is refused with "This file is not a Briefing Dashboard update from Islam."
- **He decides.** Nothing is installed until he clicks Install.
- **No going back by accident.** A file older than the installed version is refused. The same version again is allowed.
- **A failed update changes nothing.** If the install stops halfway, the app puts the files it had back and says "The update could not be installed. Tell Islam." the next time it opens.
- One line per update goes into `logs/update.log`: the time, the version and whether it worked. No mail text.

The first install of this version still needs the installer once. An older copy without this feature cannot read update files.

## When it stops, and what to do

| What he sees | Why | What to do |
|---|---|---|
| "Last updated 5 hours ago. Is the Mac asleep, or is Claude signed out?" | The Mac was asleep or off | Open the Mac. It updates by itself within the hour |
| "Claude Code is signed out, so nothing was updated." | His Claude sign-in expired, or the plan ended | Open Terminal, type `claude`, press Return and sign in. Then type `/exit` |
| "Claude Code can't be found on this Mac" | Claude Code was removed | Install Claude Code again, then double-click Install Briefing Dashboard again |
| "Skipped an update to save your Claude allowance" | He has used most of his Claude plan for now | Nothing. It starts again by itself |
| A source at the top says **Not connected** | That app is not linked to Claude, or the link expired | In Claude, open Connectors and connect it again. For Outlook, ask IT first |
| A source says **Error**, with a line "could not be read in the last update" | That app did not answer this time | Usually fixes itself at the next update. If it stays, reconnect it in Claude |
| A source says **Off** | He switched it off on the page | Click it to switch it back on |
| "The last update took too long" or "didn't finish properly. Showing earlier data." | One update failed | Nothing. The next one tries again. If it happens three times in a row, tell Islam |
| "Claude's answer was not in the expected format" or "Claude Code updated ... and the last update failed" | Claude Code changed in a way the app does not expect | Tell Islam |
| A button on the page does nothing | Briefing Helper is missing or not linked to the page | Run Install Briefing Dashboard again |
| The window says "Briefing Dashboard is not installed yet" | The app is there but the page is not | Double-click Install Briefing Dashboard again |
| Outlook shows **Error**: "Outlook can't be read until Allow JavaScript from Apple Events is on" | The browser setting is off | Switch it on (steps above) |
| Outlook shows **Not connected**: "Open Outlook in Safari or Chrome and leave the tab open" | No Outlook tab was open at the update | Open Outlook in the browser and leave the tab open |
| "This file is not a Briefing Dashboard update from Islam." | The file was changed, or it is not from Islam | Don't use it. Tell Islam |
| "This update is older than the version you have." | He already has a newer version | Nothing |
| "This update file is damaged." | The file arrived broken | Ask Islam to send it again |
| "An update is already being installed. Wait a minute, then try again." | He opened a second file while one was installing | Wait a minute |
| "The update could not be installed. Tell Islam." | The install stopped halfway. The version he had keeps working | Tell Islam. The details are in `updates/last-install.log` |

It stops for good only if his Claude plan ends, the app is uninstalled, or he moves to a new Mac (install it again there).

## What it never does

It never sends, replies to, changes or deletes any email, event or Slack message. For an access request it only prepares the message; he opens the draft and presses Send himself.

## Where his data goes

- The page and its data stay on his Mac, in `~/Library/Application Support/BriefingDashboard`. The Dock app is in `~/Applications` and holds no data.
- To write the summaries, Claude reads the mail text, the same as when he asks Claude about his mail in a normal chat.
- The app keeps the last 5 update logs on his Mac. They contain email text.
- `logs/update.log` lists each new version installed (time, version, result). It contains no email text.

## The Slack message version (a separate test, paused)

Islam is also testing a version with nothing to install: a scheduled task that runs at Anthropic and posts a "Needs you" list to his own Slack direct message three times a day. It is on Islam's account only and is paused.

How it differs from the Mac app:

- Nothing to install, and he sees the list in Slack.
- It must be allowed to send Slack messages, so it is not read-only.
- Nothing checks that each item is real, and there are no buttons to edit or to open a draft.
