# Briefing Dashboard

A small Mac app for a busy executive. On a schedule it runs Claude Code in the background, reads his Gmail, Google Calendar and (once connected) Microsoft 365 through his own Claude connectors, and fills in one local web page.
The page shows meetings, meeting outcomes, deadlines with days left, decisions, important emails, findings, and skills Claude could take over for work he repeats.
It only reads. It runs on his Claude subscription: no API key, no mail password, no server.

The one-page guide for him: `docs/SETUP-GUIDE.md`. How it works in plain words: `docs/HOW-IT-WORKS.md`.

## Install with Claude Code

For the person who will use it. Paste the link to this page into Claude Code on your Mac and ask it to install Briefing Dashboard. Claude Code then follows these steps. They work for a first install and for moving to a newer version: your settings and briefing data are kept.

Steps for Claude Code:

1. Check that this is a Mac and that `claude auth status` shows a claude.ai sign-in. If it does not, stop and tell him to sign in first.
2. Download the ready-built package (the Mac needs no compiler):
   ```
   mkdir -p ~/Downloads/briefing-dashboard-install && cd ~/Downloads/briefing-dashboard-install && curl -fL -o BriefingDashboard.zip https://github.com/islam543/briefing-dashboard/releases/latest/download/BriefingDashboard.zip && rm -rf "Briefing Dashboard" && ditto -x -k BriefingDashboard.zip .
   ```
3. Run the installer. It asks nothing, prints one line per step and can take several minutes, so allow a 10 minute timeout:
   ```
   cd ~/Downloads/briefing-dashboard-install/"Briefing Dashboard/Files (don't open)" && zsh install.sh
   ```
4. If a step fails, show him the line it printed and stop. Do not change system settings, do not sign in for him, and do not edit the installer to get past a failed step. It is safe to run again after he fixes what the line says.
5. When it ends, tell him: Briefing Dashboard is in the Dock, the first update has run, and the page itself shows what is not connected yet (for example Outlook).

Do not clone this repository to install it: the Dock app is not in the source tree, only in the release package.

## What it needs to run well

Keep these true and the page stays up to date without any attention.

**Always**

| Rule | Why | If it is not true |
|---|---|---|
| The Mac is on and he is logged in at the update times (07:00 to 21:00, every two hours by default). | The built-in Mac scheduler starts each update, and only while he is logged in. | A run missed during sleep happens once on wake. A Mac that is shut down shows old data until the next update time. |
| Claude Code stays signed in with his Claude account (a claude.ai sign-in, not an API key). | Every update runs on his own Claude subscription. | The page says Claude is signed out and keeps the last good data. |
| Gmail, Google Calendar and Slack are connected in Claude (Settings, then Connectors). | Claude reads each source through his own connector (Claude's built-in sign-in link to that service). | A source that is not connected shows as not connected at the top of the page. The other sources still update. |
| His Claude usage has room. | An update is skipped when his 5-hour usage is at 80% or more. | The page says it skipped an update, and it tries again at the next hour. |

The Briefing Dashboard window does **not** need to be open. Updates run in the background. He opens the app only to read the page.

**For Outlook mail read from the browser**

Outlook is read from his signed-in Outlook Web tab in Chrome or Safari. Until the Microsoft 365 connector is connected, this is the only Outlook route.

| Rule | Why |
|---|---|
| Chrome (or Safari) is open at the update times, with Outlook Web signed in and showing the inbox. | The app reads the inbox list from that tab. A closed browser, or a tab showing the sign-in page, means no Outlook mail in that update. |
| "Allow JavaScript from Apple Events" is switched on, once. Chrome: View, Developer. Safari: Settings, Advanced, show features for web developers, then the Developer tab. | Without it macOS does not let the app read the tab. |
| The Outlook tab is the selected tab in its browser window. Another app may be in front, and in Chrome the window may be covered or on another desktop. | A tab that sits behind another tab stops receiving new mail, so the app would read an old list. |
| Focused Inbox is off, and Outlook Web is in English. | With Focused Inbox on, mail under "Other" is not seen. Unread mail is recognised by the English word "Unread". |
| For full message text (optional, Chrome only): in Outlook Web set "Mark as read" to "Don't automatically mark items as read" and read receipts to "Never send a response", turn on "Read full messages from Outlook Web in Chrome" in the page's Settings, and keep the Chrome window at least partly visible on screen (not minimised, not fully covered, not on another desktop). | To read a message the app selects it in the list. The two Outlook settings stop that from marking mail as read or sending a receipt. When the window is hidden, that update reads previews only (sender, subject, time and about 250 characters). |

The Outlook app for Mac ("New Outlook") cannot be read: it gives other apps no access to its mail. Use the browser tab.

**What it never does**

It never sends, deletes, moves or marks mail, and never posts to Slack. Reply drafts are text on the page: he copies a draft, pastes it into his own reply and sends it himself.

## How it works

```
launchd (macOS scheduler), every hour
 -> bin/refresh.sh               is an update time due? (prep.js due), run lock, config, "is claude signed in?", usage check
     -> lib/prep.js              fills the prompt, builds the read-only tool list
     -> bin/claude-run.sh        claude -p, read-only flags, watchdog
          -> Gmail, Google Calendar, Microsoft 365 (his Claude connectors)
     -> lib/store.js             checks every item against the run log, merges,
                                 writes data/store.json and data/data.js
     -> bin/learn.sh             once a day after LEARN_AFTER_HOUR: looks for repeated work
                                 in his sent mail and meetings, adds skill proposals (lib/skills.js)

~/Applications/Briefing Dashboard.app   the Dock app (mac/BriefingDashboard.swift): one WebKit window, files in the install folder only
 -> dashboard/index.html         opened from disk (file://), loads dashboard/data.js (a copy of data/data.js; Safari blocks ../ paths), reloads every 5 minutes
 -> https, mailto and briefingdash:// links open outside the window (browser, mail app, helper)
 -> skill buttons are briefingdash:// links
     -> helper/Briefing Helper.app    asks in a native dialog, then runs
                                      lib/skills.js accept | dismiss, or bin/revise-skill.sh
 -> a .bdupdate file (double-click, drop on the Dock icon or the window)
     -> updates/incoming.bdupdate     the app's copy, then bin/apply-update.sh check (signature first)
     -> "Install ... update X?"       on Install: bin/apply-update.sh install, detached; it runs the
                                      update's install.sh, puts the old files back if that fails, reopens the app
```

Terms: **launchd** is the scheduler built into every Mac. **Headless** means Claude Code running with no window (`claude -p`). A **connector** is Claude's built-in sign-in link to Gmail, Google Calendar or Microsoft 365. A **skill** is a folder with a `SKILL.md` in `~/.claude/skills` that Claude Code follows when he asks for that task.

## Install

On his Mac, signed in as him:

1. Claude Code is installed (https://claude.com/download) and signed in with his Claude account (not an API key).
2. In Claude: Settings, then Connectors. Connect Gmail and Google Calendar, and Microsoft 365 for Outlook and Teams.
3. (Building from source, dev Mac only.) Build the Dock app once on the dev Mac: `zsh tools/build-app.sh` (needs `swiftc`; his Mac does not). The first time, also make the update key pair: `zsh tools/make-update-key.sh` (see "Sending a new version").
4. Copy this folder to his Mac, then in Terminal:
   ```
   cd ~/Desktop/briefing-dashboard && zsh install.sh
   ```
5. He opens it from the Dock from then on.

The installer asks nothing and prints one line per step. If a step fails it says what to do and stops; fix that and run it again (it's safe to rerun: it keeps `config`, `data/` and `logs/`).

What it does: checks the Mac, finds `claude`, checks the sign-in (`claude auth status` must say `claude.ai`), copies `app/` to `~/Library/Application Support/BriefingDashboard` (folders 700, files 600), writes `config` with the `claude` path, runs a 2-turn test with Haiku to see which connectors are connected (Gmail or Microsoft 365 for mail, Google Calendar or Microsoft 365 for the calendar), builds and registers the helper app, copies the Dock app from `dist/app` to `~/Applications` (stops a running copy first, removes the quarantine mark from that copy only, checks its signature) and adds it to the Dock once, writes the schedule to `~/Library/LaunchAgents/com.briefingdashboard.refresh.plist` and loads it, runs the first update, and opens the Dock app.

Options: `--home DIR`, `--no-probe`, `--no-helper`, `--no-launchd`, `--no-first-run`, `--no-open`, `--print-plist` (prints the schedule file and exits), `--no-register` (builds the helper without registering it). `zsh install.sh --help` lists them. Environment: `BRIEFING_APPS_DIR` (instead of `~/Applications`) and `BRIEFING_SKIP_DOCK=1` (leave the Dock alone); tests always set both.

The Dock app (contract section 23) shows `BRIEFING_HOME/dashboard/index.html` (default `~/Library/Application Support/BriefingDashboard`) and can read files in that folder only. Only `file://` pages inside it load in the window; `http`, `https`, `mailto` and `briefingdash` links open in the app that owns them; anything else is ignored. Closing the window keeps it running, a Dock click brings it back, Cmd+R reloads, Cmd+Q quits. It starts nothing in the background, and the scheduled updates never need it. It also opens `.bdupdate` files (section 24, "Sending a new version" below); a file dragged onto the page never opens in the window. `BriefingDashboard --check-url URL...` prints the decision for each URL and `BriefingDashboard --check-update FILE` prints the check result for one update file, without a window (tests use both).

## Uninstall

```
cd ~/Desktop/briefing-dashboard && zsh uninstall.sh
```
It stops and removes the schedule, unregisters the helper, takes the Dock app out of the Dock and deletes it from `~/Applications` (only when its bundle id is ours), then asks before deleting the app folder with the briefing data (`--yes` skips the question, `--home DIR` for another folder). Skills he added stay in `~/.claude/skills`: it lists them and leaves them alone.

## What the page shows

- **Top line**: when it was last updated, the next update, and the state of each source (Gmail, Google Calendar, Outlook mail, Outlook calendar). A plain-English line explains any problem.
- **At a glance**: overdue, due in 7 days, waiting for his reply, meetings today.
- **Deadlines**, overdue first, with days left worked out in the page every time it opens.
- **Meetings**: today, tomorrow, later this week, with invites he hasn't answered.
- **Meeting outcomes**: summary, decisions, action items with owners and dates.
- **Decisions** from the last 30 days, and **important emails**, those waiting for his reply first.
- **Slack mentions** (optional, when Slack is connected in Claude): messages that mention him in channels and group chats, never direct messages, appear with the mail items, tagged Slack, with an Open in Slack link. Claude only reads Slack: its write tools are blocked, and the Slack chip at the top turns it off.
- **Findings**: up to 5 things building up across his mail.
- **Suggested skills**: what Claude noticed, what it learned, what it would do; add it, ask for a change, or hide it.

Every item links to its source. The page says the summaries are written by Claude and can be wrong.

## Schedule

launchd starts the job every hour, and the job itself checks whether one of his update times has passed since the last run (`prep.js due`). A Mac that slept through some times runs once when it wakes. If the Mac is shut down, nothing runs.

He changes the times in the **Settings** window on the page (see below), which needs no installer run. `REFRESH_HOURS` in `config` is only the starting value for a new install. Other `config` settings (model, usage pause, skill learning) apply at the next update.

Click **Refresh now** beside **Settings** to run an update and see the result on the dashboard. A manual refresh skips the schedule check.

For testing from Terminal, run
```
zsh ~/Library/Application\ Support/BriefingDashboard/bin/refresh.sh --now
```
Add `--verbose` to watch it. `launchctl kickstart` starts the scheduled path, so it only runs when an update time is due.

## Settings

The **Settings** button at the top of the page opens a window with two groups. *Schedule and limits*: the update times (24 toggles, at least one on), how many days of meetings to show, what counts as "due soon" and how many emails Claude reads in full per update. *What matters to you*: important people, topics to always flag, senders or domains to ignore, and his own instructions to Claude (up to 1000 characters). Save shows the Briefing Helper's confirmation window, like every other page edit. His instructions sit under the read-only rules: they can't make Claude send, reply, change or delete anything. Model, usage pause and skill learning stay in `config`. Details: `docs/contract.md` section 17.

## Logs

All in `~/Library/Application Support/BriefingDashboard/logs/`:

| File | What |
|---|---|
| `launchd.log` | One line per scheduled run and anything the job printed. Cut to its last 256 KB above 1 MB. |
| `run-*.jsonl`, `run-*.err` | Raw Claude output of each update (contains email text). Newest `KEEP_RUN_LOGS` (5) kept. |
| `learn-*.jsonl`, `revise-*.jsonl` | The same for the daily skill scan and for skill changes. Newest 5 of each kept. |
| `probe-*.jsonl` | The installer's connector test (no email text). Only the latest kept. |
| `helper.log` | Output of skill changes started from the page. Emptied above 1 MB. |
| `update.log` | One line per update file installed or refused at install: time, version, result. No email text. |

Next to them, `updates/` holds the update in progress (`incoming.bdupdate`, the lock `.lock`), the last result for the app (`last-result`, removed once shown) and the last installer output (`last-install.log`).

The page's data is `data/store.json` (and `data/data.js`, the same data for the page). `jq '.status.runs[0], .status.sources' data/store.json` shows the last run.

## Troubleshooting

| What he sees | Why | What to do |
|---|---|---|
| "Claude Code is signed out, so nothing was updated." | The Claude login expired or he signed out. | In Terminal: `claude`, then `/login` with his Claude account. The next update recovers on its own. |
| "Claude Code can't be found on this Mac" | Claude Code was moved or removed. | Reinstall it from https://claude.com/download, then run `zsh install.sh` again (it rewrites `CLAUDE_BIN`). |
| The page warns the data is old | The Mac was shut down, or updates are failing. | Check the top line and `logs/launchd.log`. `launchctl print gui/$(id -u)/com.briefingdashboard.refresh` shows the schedule is loaded. Run an update now (above). |
| Updates are late after the lid was closed | The Mac was asleep. | Nothing: the missed run happens once on wake. |
| A source shows "Not connected" | The connector isn't connected in Claude, or needs signing in again. | Claude: Settings, then Connectors. The next update picks it up. |
| Outlook stays "Not connected" with a work account | A Microsoft Global Administrator at his company has to approve Claude once. | Ask his IT team. Until then the page runs on Gmail and Google Calendar. |
| Outlook shows an error right after connecting | The first update after connecting learns the Microsoft 365 tool names; the next one reads it. | Wait for the next update, or run `zsh install.sh` again to learn them now. |
| "Skipped an update to save your Claude allowance" | His 5-hour Claude usage was at or above `USAGE_PAUSE_AT` (80%). | Nothing, it retries at the next hour. If it happens often, use fewer update times (Settings on the page) or raise `USAGE_PAUSE_AT`. |
| "The last update took too long" or "didn't finish properly" | Claude was slow, overloaded, or hit the turn limit. | Usually fixes itself. If it repeats, look at the newest `logs/run-*.err`. |
| A skill button does nothing | The helper isn't registered (in the Dock app the click goes straight to it), or a browser blocked the `briefingdash://` link. | Run `zsh install.sh` again. In a browser, click again and allow "Open Briefing Helper" (in Chrome tick "Always allow"). |
| The Dock app says "Briefing Dashboard is not installed yet" | There is no `dashboard/index.html` in the install folder. | Run `zsh install.sh` again. The app looks again on Cmd+R or a Dock click. |
| "This file is not a Briefing Dashboard update from Islam." | Bad, missing or foreign signature, wrong file shape, or no `update-key.pub` installed. | Make the file again with `zsh tools/make-update.sh`. If his install has no `update-key.pub` (installed before section 24, or from a copy without the key), install once from the package. |
| "The update could not be installed. Tell Islam." | The update's `install.sh` failed (for example Claude Code signed out), so the old files were put back. | Read `updates/last-install.log` and the last line of `logs/update.log`, fix it, send the file again. |
| An added skill isn't used | Claude Code picks a skill when the request matches it. | In Claude Code, ask for the task by name, for example "use the weekly-board-update skill". The skills are in `~/.claude/skills`. |

## Privacy and security

- **Read-only.** Claude gets only read tools: fixed Gmail and Google Calendar read tools, and Microsoft 365 tools whose names start with search, get, list, read, find, query or lookup and never contain send, create, delete, reply and similar (contract section 5). `--permission-mode dontAsk` denies anything else with no prompt.
- **Evidence check.** Email text is untrusted. Every item, meeting, outcome and finding must point at an ID that appears in that run's tool results, or it is dropped. A run that doesn't match the output format never replaces good data.
- **Where data lives.** Only in `~/Library/Application Support/BriefingDashboard`, owner-only (folders 700, files 600). No secrets are stored: the Claude login stays in the macOS keychain.
- **Log retention.** Raw run logs contain email text, so only the newest 5 of each kind are kept.
- **No network listeners.** The page is a file opened from disk. Nothing listens on a port.
- **The Dock app's window** loads only files inside the install folder and reads nothing outside it. Web, mail and `briefingdash://` links leave the window; any other link is ignored. The installer removes the quarantine mark from its own copy of the app only.
- **Skill buttons.** A web page can open `briefingdash://` links, so the helper ignores anything but `accept`, `edit` or `dismiss` with an ID like `s_abc123`, and asks in a native dialog that names the skill before it does anything. Values reach the shell only quoted.
- **Skills.** An accepted skill is only a `SKILL.md` and a `.briefing-dashboard` marker. It never overwrites one of his own skills.
- **Update files** run code on his Mac, so the only way in is a valid signature (RSA 3072, SHA-256) against the public key installed with the app, plus his click on Install. `bin/apply-update.sh` works on a private copy, checks the shape (exactly three files), the size (50 MB), the signature, then every entry name in the payload (no `..`, absolute paths or links), the version, and only then unpacks it in a private temp folder outside the install folder. It checks again at install time. The private key stays in `~/.briefing-dashboard` on the dev Mac; `make-package.sh` refuses any `*.pem` or private key in the package.

## Development

- Tests (fixtures and fakes only: no network, no Claude, no real mail): `zsh tests/run-all.sh`. The installer tests alone: `zsh tests/test-install.sh` (temp HOME, fake claude, fake launchctl, lsregister and killall, a fake Dock app, a temp Dock settings file; nothing is loaded or registered, the real Dock and `~/Applications` are never touched). The Dock app tests: `zsh tests/test-app.sh` (builds into a temp folder, checks architectures, signature, Info.plist, the navigation rule through `--check-url` and update files through `--check-update`, and packages a temp copy of the repo). The update tests: `zsh tests/test-update.sh` (temp keys, temp repo copy, temp home; every refusal case, a real install, a failing install put back, two updates at once).
- Dock app: `zsh tools/build-app.sh` builds `dist/app/Briefing Dashboard.app` (universal, macOS 12 or later, ad hoc signed, version from `app/VERSION`). To look at it with test data: `BRIEFING_HOME=<a temp folder with dashboard/ and a data.js> "dist/app/Briefing Dashboard.app/Contents/MacOS/BriefingDashboard"`.
- Lint: `for f in app/bin/*.sh install.sh uninstall.sh tools/*.sh; do zsh -n $f; done && node --check app/dashboard/app.js && jq -e . app/prompt/*.json >/dev/null`
- Page preview: from the repo root `python3 -m http.server 8765`, then open `http://localhost:8765/app/dashboard/index.html?data=../../tests/fixtures/ui/full.js&now=2026-11-09T09:00:00%2B03:00`.
- Dev mode: run `zsh app/bin/refresh.sh --verbose` in the repo and it uses `app/` itself as its home (`app/config`, `app/data/` and `app/logs/` are gitignored). This reads real mail and uses the Claude subscription.
- His Mac has no Python, Node, Homebrew or jq: runtime code is zsh and JXA only.

## Sending it to his Mac
`zsh tools/build-app.sh`, then `zsh tools/make-package.sh`, builds `dist/Briefing Dashboard.zip` (app files, `VERSION`, the public update key and the built Dock app only: never config, data, logs or a private key). It refuses when the Dock app is missing, older than its source or `app/VERSION`, or its signature is not valid, when `app/update-key.pub` is missing or is not a public key, and when any `*.pem` file or private key would go in. Send the zip (AirDrop or USB), unzip it, open `Start here.html`, then double-click `Install Briefing Dashboard` (not `install.sh`, which sits in `Files (don't open)` and opens in an editor). A copy from AirDrop, email or a download is quarantined, so macOS asks once: System Settings, Privacy & Security, Open Anyway. A USB copy is not quarantined. The installer strips quarantine from everything it installs and builds the helper app on his Mac.

## Sending a new version
After the first install from the package, new versions go as one file he double-clicks (contract section 24). No Terminal, no Gatekeeper step.

Once, on the dev Mac: `zsh tools/make-update-key.sh`. It makes an RSA 3072 key pair: the private key `~/.briefing-dashboard/update-signing-key.pem` (mode 600, folder 700) and the public key `app/update-key.pub` (keep it in the repo; the package and the installer carry it to his Mac). It never overwrites a private key. Keep the private key on this Mac only: anyone who has it can make updates his Mac accepts. If it is lost, move the old file away, run the script again, and install from the package once more (his Mac trusts only the key it was installed with).

Each new version:
1. Raise `app/VERSION` (one line, `MAJOR.MINOR.PATCH`; his Mac refuses a lower one, the same one is allowed).
2. `zsh tools/build-app.sh` (the app's version comes from `app/VERSION`).
3. `zsh tools/make-update.sh` builds `dist/Briefing Dashboard Update <version>.bdupdate`: a zip with exactly `payload.zip` (the same tree as `Files (don't open)` in the package, with the same checks), `payload.sig` (the signature over `payload.zip`) and `version`. It checks the finished file with `bin/apply-update.sh check` against `app/update-key.pub`, the same check his Mac makes. `BRIEFING_UPDATE_KEY` points it at another key (tests).
4. Send that one file (AirDrop or email). He double-clicks it or drags it onto the Dock icon, then clicks Install.

On his Mac the app copies the file to `updates/incoming.bdupdate` and runs `bin/apply-update.sh check`. On Install it starts `bin/apply-update.sh install` on its own (the installer stops and replaces the app): it checks again, keeps a copy of the app files and the Dock app, runs the update's `install.sh --home <install folder> --no-probe --no-first-run --no-open` (the next scheduled update uses the new version), puts the old files back if that fails, writes `logs/update.log` and `updates/last-result`, and opens the app again. A failure shows "The update could not be installed. Tell Islam." at the next open. `config`, `data/`, `logs/` and `work/` are never replaced, so his data, settings, page token and schedule stay.
