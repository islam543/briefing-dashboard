-- Briefing Helper: handles briefingdash:// links from the Briefing Dashboard page.
-- Contract: docs/contract.md section 14. install.sh compiles this with osacompile into
-- BRIEFING_HOME/helper/Briefing Helper.app, so the Briefing home is two folders up.
--
-- Security rules (a web page can open these links):
-- * Every URL carries the page token first: briefingdash://<action>?t=<64 lowercase hex>&... and is
--   ignored without a word unless the token equals the one in data/page-token (contract section 16).
-- * Only briefingdash://accept|edit|dismiss?t=..&id=s_<lowercase letters and digits>,
--   briefingdash://source?t=..&name=<gmail|google_calendar|outlook_mail|outlook_calendar|slack>&on=<0|1>
--   (section 15), briefingdash://change?t=..&d=<percent-encoded JSON> (section 16),
--   and briefingdash://refresh?t=.. (section 14) are handled.
--   Anything else is ignored without a word.
-- * Changes ask first in a native dialog that names the skill, the source or the change.
-- * A saved draft_request (section 28) makes store.js print "draft:<item id>"; only then does this app start
--   bin/draft-reply.sh in the background, for an id that is exactly i_ or u_ plus lowercase letters and digits.
-- * Every path and value reaches the shell only through "quoted form of".

property kAppTitle : "Briefing Dashboard"
property kScheme : "briefingdash://"
property kMaxURLLength : 200
property kMaxChangeURLLength : 16000
property kTokenLength : 64
property kMaxIdLength : 64
property kMaxTitleLength : 120
property kSourceNames : {"gmail", "google_calendar", "outlook_mail", "outlook_calendar", "slack"}
property kSourceLabels : {"Gmail", "Google Calendar", "Outlook mail", "Outlook calendar", "Slack"}

on run
	activate
	display dialog "Briefing Helper works in the background. You review suggested skills on your Briefing Dashboard page, and this helper always asks you before it changes anything." buttons {"OK"} default button "OK" with title kAppTitle with icon note
end run

on open location theURL
	try
		set req to my parseRequest(theURL)
	on error
		return
	end try
	if req is missing value then return
	set theAction to item 1 of req
	set homeDir to my briefingHome()
	if not my tokenMatches(homeDir, item -1 of req) then return
	if theAction is "refresh" then
		my doRefresh(homeDir)
		return
	end if
	if theAction is "change" then
		if not my fileExists(homeDir & "/lib/store.js") then
			my showProblem("Briefing Dashboard isn't installed properly. Ask Islam to run the installer again.")
			return
		end if
		activate
		my doChange(homeDir, item 2 of req)
		return
	end if
	if theAction is "source" then
		if not my fileExists(homeDir & "/lib/store.js") then
			my showProblem("Briefing Dashboard isn't installed properly. Ask Islam to run the installer again.")
			return
		end if
		activate
		my doSource(homeDir, item 2 of req, item 3 of req)
		return
	end if
	set theId to item 2 of req
	if not my fileExists(homeDir & "/lib/skills.js") then
		my showProblem("Briefing Dashboard isn't installed properly. Ask Islam to run the installer again.")
		return
	end if
	set theTitle to my skillTitle(homeDir, theId)
	if theTitle is missing value then
		my showProblem("This suggestion isn't available any more. Reload the dashboard page.")
		return
	end if
	activate
	if theAction is "accept" then
		my doAccept(homeDir, theId, theTitle)
	else if theAction is "edit" then
		my doEdit(homeDir, theId, theTitle)
	else if theAction is "dismiss" then
		my doDismiss(homeDir, theId, theTitle)
	end if
end open location

-- ---------- actions ----------

on doRefresh(homeDir)
	try
		if not my fileExists(homeDir & "/bin/refresh.sh") then error "Refresh script is missing."
		do shell script my refreshCommand(homeDir)
	on error
		activate
		my showProblem("Couldn't start the update. Ask Islam to check the Briefing Dashboard installation.")
	end try
end doRefresh

on doAccept(homeDir, theId, theTitle)
	try
		display dialog "Add the skill \"" & theTitle & "\" to Claude?" buttons {"Cancel", "Add skill"} default button "Cancel" cancel button "Cancel" with title kAppTitle
	on error
		return
	end try
	try
		do shell script my skillsCommand(homeDir, "accept", theId)
	on error
		my showProblem("Couldn't add \"" & theTitle & "\". Reload the dashboard page and try again.")
		return
	end try
	display notification "Claude Code can use it now." with title "Skill added" subtitle theTitle
end doAccept

on doEdit(homeDir, theId, theTitle)
	try
		set reply to display dialog "What should Claude change in \"" & theTitle & "\"?" default answer "" buttons {"Cancel", "Send to Claude"} default button "Cancel" cancel button "Cancel" with title kAppTitle
	on error
		return
	end try
	set theText to my trimText(text returned of reply)
	if theText is "" then return
	set fbFile to missing value
	try
		set fbFile to do shell script "umask 077; /usr/bin/mktemp " & quoted form of (homeDir & "/data/.feedback.XXXXXX")
		my writeUtf8(fbFile, theText)
		do shell script my reviseCommand(homeDir, theId, fbFile)
	on error
		if fbFile is not missing value then
			try
				do shell script "/bin/rm -f " & quoted form of fbFile
			end try
		end if
		my showProblem("Couldn't send your change to Claude. Try again in a minute.")
		return
	end try
	display notification "Claude is updating the skill. The page will show it in about a minute." with title kAppTitle subtitle theTitle
end doEdit

on doDismiss(homeDir, theId, theTitle)
	try
		display dialog "Hide \"" & theTitle & "\"? Claude won't suggest it again." buttons {"Cancel", "Hide"} default button "Cancel" cancel button "Cancel" with title kAppTitle
	on error
		return
	end try
	try
		do shell script my skillsCommand(homeDir, "dismiss", theId)
	on error
		my showProblem("Couldn't hide \"" & theTitle & "\". Reload the dashboard page and try again.")
	end try
end doDismiss

-- theName is one of kSourceNames and theOn is "0" or "1" (checked by parseSource).
on doSource(homeDir, theName, theOn)
	set theLabel to my sourceLabel(theName)
	if theOn is "1" then
		set askText to "Start reading " & theLabel & " again?"
		set okButton to "Start"
		set stateWord to "on"
		set doneText to theLabel & " is on again. The next update reads it."
	else
		set askText to "Stop reading " & theLabel & " for your briefing?"
		set okButton to "Stop reading"
		set stateWord to "off"
		set doneText to theLabel & " is off. The next update skips it."
	end if
	try
		display dialog askText buttons {"Cancel", okButton} default button "Cancel" cancel button "Cancel" with title kAppTitle
	on error
		return
	end try
	try
		do shell script my sourceCommand(homeDir, theName, stateWord)
	on error
		my showProblem("Couldn't change " & theLabel & ". Reload the dashboard page and try again.")
		return
	end try
	display notification doneText with title kAppTitle
end doSource

-- theEncoded is the percent-encoded JSON of one edit (contract section 16), exactly as in the URL.
-- store.js checks it strictly; this handler only shows what it would do and asks first.
on doChange(homeDir, theEncoded)
	set changeFile to missing value
	try
		set changeFile to do shell script "umask 077; /usr/bin/mktemp " & quoted form of (homeDir & "/data/.change.XXXXXX")
		my writeUtf8(changeFile, theEncoded)
	on error
		my removeFile(changeFile)
		my showProblem("Couldn't read your change. Reload the dashboard page and try again.")
		return
	end try
	set summaryText to ""
	try
		set summaryText to do shell script my changeCommand(homeDir, "change-preview", changeFile)
	on error errMsg
		my removeFile(changeFile)
		my showProblem(my changeProblem(errMsg))
		return
	end try
	try
		display dialog summaryText buttons {"Cancel", "Save"} default button "Cancel" cancel button "Cancel" with title kAppTitle
	on error
		my removeFile(changeFile)
		return
	end try
	set saveOut to ""
	try
		set saveOut to do shell script my changeCommand(homeDir, "change", changeFile)
	on error errMsg
		my removeFile(changeFile)
		my showProblem(my changeProblem(errMsg))
		return
	end try
	my removeFile(changeFile)
	set draftId to my draftMarker(saveOut)
	if draftId is not missing value then
		my startDraft(homeDir, draftId)
		return
	end if
	display notification "Saved. Your page updates in a few seconds." with title kAppTitle
end doChange

-- A reply draft was requested and saved (state "drafting"): Claude writes it in the background (section 28).
-- theId is an item id that draftMarker has checked.
on startDraft(homeDir, theId)
	try
		if not my fileExists(homeDir & "/bin/draft-reply.sh") then error "Draft script is missing."
		do shell script my draftCommand(homeDir, theId)
	on error
		my showProblem("Couldn't start the reply. Try again in a minute.")
		return
	end try
	display notification "Claude is writing the reply. The page will show it in about a minute." with title kAppTitle
end startDraft

-- ---------- request parsing (pure, tested by tests/test-install.sh) ----------

-- Every URL is briefingdash://<action>?t=<64 lowercase hex>&<rest>. Returns the action's values and
-- the token last, else missing value:
--   {"accept"|"edit"|"dismiss", id, token} for rest id=s_<[a-z0-9]+>
--   {"source", name, "0"|"1", token} for rest name=<name>&on=<0|1>
--   {"change", encodedJson, token} for rest d=<text> (store.js checks the text strictly)
--   {"refresh", token} for exactly t=<64 lowercase hex>
on parseRequest(theURL)
	try
		set u to theURL as text
	on error
		return missing value
	end try
	set n to length of u
	set p to length of kScheme
	if n > kMaxChangeURLLength or n ≤ p then return missing value
	if not my sameText(text 1 thru p of u, kScheme) then return missing value
	set afterScheme to text (p + 1) thru n of u
	set q to offset of "?" in afterScheme
	if q < 2 or q = (length of afterScheme) then return missing value
	set theAction to text 1 thru (q - 1) of afterScheme
	set theQuery to text (q + 1) thru -1 of afterScheme
	if theAction ends with "/" and (length of theAction) > 1 then set theAction to text 1 thru -2 of theAction
	set isChange to my sameText(theAction, "change")
	if n > kMaxURLLength and not isChange then return missing value
	if my sameText(theAction, "refresh") then
		if (length of theQuery) is not (2 + kTokenLength) then return missing value
		if not my sameText(text 1 thru 2 of theQuery, "t=") then return missing value
		set theToken to text 3 thru -1 of theQuery
		if not my validToken(theToken) then return missing value
		return {"refresh", theToken}
	end if
	set parts to my splitToken(theQuery)
	if parts is missing value then return missing value
	set theToken to item 1 of parts
	set theRest to item 2 of parts
	if isChange then
		if (length of theRest) < 3 then return missing value
		if not my sameText(text 1 thru 2 of theRest, "d=") then return missing value
		return {"change", text 3 thru -1 of theRest, theToken}
	end if
	if my sameText(theAction, "source") then
		set r to my parseSource(theRest)
		if r is missing value then return missing value
		return r & {theToken}
	end if
	if my sameText(theAction, "accept") then
		set theAction to "accept"
	else if my sameText(theAction, "edit") then
		set theAction to "edit"
	else if my sameText(theAction, "dismiss") then
		set theAction to "dismiss"
	else
		return missing value
	end if
	if (length of theRest) < 6 then return missing value
	if not my sameText(text 1 thru 3 of theRest, "id=") then return missing value
	set theId to text 4 thru -1 of theRest
	if not my validId(theId) then return missing value
	return {theAction, theId, theToken}
end parseRequest

-- The id in the line "draft:<item id>" that store.js change prints after a saved draft_request, else missing value.
-- Other output (warnings, anything else) never starts a draft.
on draftMarker(theOutput)
	try
		set lns to paragraphs of (theOutput as text)
	on error
		return missing value
	end try
	repeat with ln in lns
		set t to my trimText(contents of ln)
		if (length of t) > 6 then
			if my sameText(text 1 thru 6 of t, "draft:") then
				set theId to text 7 thru -1 of t
				if my validItemId(theId) then return theId
			end if
		end if
	end repeat
	return missing value
end draftMarker

-- i_ or u_ followed by 1 to 40 lowercase ASCII letters or digits, checked by code point (an item of the page).
on validItemId(theId)
	set n to length of theId
	if n < 3 or n > 42 then return false
	if not (my sameText(text 1 thru 2 of theId, "i_") or my sameText(text 1 thru 2 of theId, "u_")) then return false
	repeat with i from 3 to n
		set cp to id of (character i of theId)
		if class of cp is not integer then return false
		if not ((cp ≥ 97 and cp ≤ 122) or (cp ≥ 48 and cp ≤ 57)) then return false
	end repeat
	return true
end validItemId

-- "t=" + 64 lowercase hex + "&" + at least one more character. Returns {token, rest} or missing value.
on splitToken(theQuery)
	set lead to 2 + kTokenLength
	if (length of theQuery) < (lead + 2) then return missing value
	if not my sameText(text 1 thru 2 of theQuery, "t=") then return missing value
	set tok to text 3 thru lead of theQuery
	if not my validToken(tok) then return missing value
	if (id of (character (lead + 1) of theQuery)) is not 38 then return missing value
	return {tok, text (lead + 2) thru -1 of theQuery}
end splitToken

-- Exactly 64 characters, each 0-9 or a-f (lowercase), checked by code point.
on validToken(tok)
	if (length of tok) is not kTokenLength then return false
	repeat with i from 1 to kTokenLength
		set cp to id of (character i of tok)
		if class of cp is not integer then return false
		if not ((cp ≥ 97 and cp ≤ 102) or (cp ≥ 48 and cp ≤ 57)) then return false
	end repeat
	return true
end validToken

-- Exactly "name=<one of kSourceNames>&on=<0 or 1>", in that order, nothing else.
on parseSource(theQuery)
	set n to length of theQuery
	set amp to offset of "&" in theQuery
	if amp < 7 or amp ≥ n then return missing value
	if (id of (character amp of theQuery)) is not 38 then return missing value
	set namePart to text 1 thru (amp - 1) of theQuery
	set onPart to text (amp + 1) thru n of theQuery
	if not my sameText(text 1 thru 5 of namePart, "name=") then return missing value
	set theName to text 6 thru -1 of namePart
	set found to missing value
	repeat with s in kSourceNames
		if my sameText(theName, contents of s) then set found to contents of s
	end repeat
	if found is missing value then return missing value
	if my sameText(onPart, "on=0") then return {"source", found, "0"}
	if my sameText(onPart, "on=1") then return {"source", found, "1"}
	return missing value
end parseSource

-- True only when theToken equals the 64 hex characters in data/page-token (exact, case-sensitive).
on tokenMatches(homeDir, theToken)
	set stored to ""
	try
		set stored to do shell script "/bin/cat " & quoted form of (homeDir & "/data/page-token")
	on error
		return false
	end try
	if not my validToken(stored) then return false
	return my sameText(stored, theToken)
end tokenMatches

on sourceLabel(theName)
	repeat with i from 1 to count of kSourceNames
		if (item i of kSourceNames) is theName then return item i of kSourceLabels
	end repeat
	return theName
end sourceLabel

-- s_ followed by 1 or more lowercase ASCII letters or digits, checked by code point.
on validId(theId)
	set n to length of theId
	if n < 3 or n > kMaxIdLength then return false
	if not my sameText(text 1 thru 2 of theId, "s_") then return false
	repeat with i from 3 to n
		set cp to id of (character i of theId)
		if class of cp is not integer then return false
		if not ((cp ≥ 97 and cp ≤ 122) or (cp ≥ 48 and cp ≤ 57)) then return false
	end repeat
	return true
end validId

-- Exact comparison by code points (AppleScript's own text comparison ignores case).
on sameText(a, b)
	if (length of a) is not (length of b) then return false
	repeat with i from 1 to length of a
		if (id of (character i of a)) is not (id of (character i of b)) then return false
	end repeat
	return true
end sameText

-- ---------- shell commands (every value through quoted form of) ----------

on refreshCommand(homeDir)
	return "BRIEFING_HOME=" & quoted form of homeDir & " /usr/bin/nohup /bin/zsh " & quoted form of (homeDir & "/bin/refresh.sh") & " --now --verbose </dev/null >/dev/null 2>&1 &"
end refreshCommand

on skillsCommand(homeDir, verb, theId)
	return "/usr/bin/osascript -l JavaScript " & quoted form of (homeDir & "/lib/skills.js") & " " & quoted form of verb & " " & quoted form of homeDir & " " & quoted form of theId
end skillsCommand

on reviseCommand(homeDir, theId, fbFile)
	set logFile to homeDir & "/logs/helper.log"
	set cmd to "umask 077; f=" & quoted form of logFile & "; "
	set cmd to cmd & "if [ -f \"$f\" ] && [ \"$(/usr/bin/stat -f %z \"$f\")\" -gt 1048576 ]; then : > \"$f\"; fi; "
	set cmd to cmd & "BRIEFING_HOME=" & quoted form of homeDir & " /usr/bin/nohup /bin/zsh " & quoted form of (homeDir & "/bin/revise-skill.sh") & " " & quoted form of theId & " " & quoted form of fbFile
	set cmd to cmd & " </dev/null >>\"$f\" 2>&1 &"
	return cmd
end reviseCommand

-- bin/draft-reply.sh HOME ITEM_ID in the background, output to logs/helper.log (as the skill revision).
on draftCommand(homeDir, theId)
	set logFile to homeDir & "/logs/helper.log"
	set cmd to "umask 077; f=" & quoted form of logFile & "; "
	set cmd to cmd & "if [ -f \"$f\" ] && [ \"$(/usr/bin/stat -f %z \"$f\")\" -gt 1048576 ]; then : > \"$f\"; fi; "
	set cmd to cmd & "BRIEFING_HOME=" & quoted form of homeDir & " /usr/bin/nohup /bin/zsh " & quoted form of (homeDir & "/bin/draft-reply.sh") & " " & quoted form of homeDir & " " & quoted form of theId
	set cmd to cmd & " </dev/null >>\"$f\" 2>&1 &"
	return cmd
end draftCommand

-- store.js set-source HOME SOURCE on|off NOW, with NOW as local ISO time (+03:00, not +0300).
on sourceCommand(homeDir, theName, stateWord)
	set cmd to "now=$(/bin/date +%Y-%m-%dT%H:%M:%S%z | /usr/bin/sed -E 's/([0-9]{2})$/:\\1/') && "
	set cmd to cmd & "/usr/bin/osascript -l JavaScript " & quoted form of (homeDir & "/lib/store.js") & " " & quoted form of "set-source" & " " & quoted form of homeDir & " " & quoted form of theName & " " & quoted form of stateWord & " \"$now\""
	return cmd
end sourceCommand

-- store.js change-preview|change HOME FILE NOW. Output and errors both come back as text.
on changeCommand(homeDir, theVerb, theFile)
	set cmd to "now=$(/bin/date +%Y-%m-%dT%H:%M:%S%z | /usr/bin/sed -E 's/([0-9]{2})$/:\\1/') && "
	set cmd to cmd & "/usr/bin/osascript -l JavaScript " & quoted form of (homeDir & "/lib/store.js") & " " & quoted form of theVerb & " " & quoted form of homeDir & " " & quoted form of theFile & " \"$now\" 2>&1"
	return cmd
end changeCommand

-- A plain reason from store.js is shown as is; anything technical becomes a short generic line.
on changeProblem(errMsg)
	set t to my trimText(errMsg)
	if t is "" or (length of t) > 600 or t starts with "store.js" or t contains "execution error" then
		return "Couldn't save your change. Reload the dashboard page and try again."
	end if
	return t
end changeProblem

-- ---------- small helpers ----------

on removeFile(p)
	if p is missing value then return
	try
		do shell script "/bin/rm -f " & quoted form of p
	end try
end removeFile


on briefingHome()
	set appPath to POSIX path of (path to me)
	if appPath ends with "/" then set appPath to text 1 thru -2 of appPath
	set oldDelims to AppleScript's text item delimiters
	set AppleScript's text item delimiters to "/"
	set parts to text items of appPath
	set homeDir to (items 1 thru -3 of parts) as text
	set AppleScript's text item delimiters to oldDelims
	return homeDir
end briefingHome

on skillTitle(homeDir, theId)
	try
		set t to do shell script my skillsCommand(homeDir, "title", theId)
	on error
		return missing value
	end try
	set t to my trimText(t)
	if t is "" then return missing value
	if (length of t) > kMaxTitleLength then set t to (text 1 thru (kMaxTitleLength - 3) of t) & "..."
	return t
end skillTitle

on fileExists(p)
	try
		do shell script "/bin/test -f " & quoted form of p
		return true
	on error
		return false
	end try
end fileExists

on writeUtf8(p, theText)
	set fh to open for access (POSIX file p) with write permission
	try
		set eof of fh to 0
		write theText to fh as «class utf8»
		close access fh
	on error errMsg number errNum
		try
			close access fh
		end try
		error errMsg number errNum
	end try
end writeUtf8

-- Strips spaces, tabs, line feeds and returns from both ends.
on trimText(t)
	set s to t as text
	repeat while s is not "" and my isBlank(id of (character 1 of s))
		if (length of s) = 1 then return ""
		set s to text 2 thru -1 of s
	end repeat
	repeat while s is not "" and my isBlank(id of (character -1 of s))
		if (length of s) = 1 then return ""
		set s to text 1 thru -2 of s
	end repeat
	return s
end trimText

on isBlank(cp)
	return cp = 32 or cp = 9 or cp = 10 or cp = 13
end isBlank

on showProblem(msg)
	try
		activate
		display dialog msg buttons {"OK"} default button "OK" with title kAppTitle with icon caution
	end try
end showProblem
