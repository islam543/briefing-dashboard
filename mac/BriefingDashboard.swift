// Briefing Dashboard: the Dock app (docs/contract.md sections 23, 24 and 30).
// One window that shows BRIEFING_HOME/dashboard/index.html from disk in WebKit, with read access to
// BRIEFING_HOME only. Only files inside BRIEFING_HOME load in the window; web, mail and briefingdash://
// links open in the app that owns them (browser, mail app, Briefing Helper); anything else is ignored.
// It starts nothing in the background: the scheduled updates never depend on it.
// Update files (.bdupdate) arrive by double-click, by a drop on the Dock icon or by a drop on the window.
// The app copies the file to BRIEFING_HOME/updates/incoming.bdupdate and lets bin/apply-update.sh check it
// (the signature against the installed public key). Only then it asks, and only on Install it starts
// bin/apply-update.sh install, detached: the installer stops this app and opens the new one.
// When he comes back to the window (app active, window visible again, Space change, wake) the page is
// reloaded if dashboard/data.js changed since the page was loaded (contract section 30): macOS slows the
// page's own reload timer while the window is on another desktop, hidden or minimised. The app starts no
// timer and no polling for this; it looks at one file when one of those four things happens.
// Built on the dev Mac by tools/build-app.sh (AppKit and WebKit only).
// Test modes (no window): BriefingDashboard --check-url URL... prints load, open or ignore for each URL;
// BriefingDashboard --check-update FILE prints the check result for one file (ok <version>,
// refused <reason> or ignore) and deletes the copy; BriefingDashboard --check-reload LOADED CURRENT DIALOG
// SECONDS prints the reload decision (reload, no-data, unchanged, dialog or too-soon); BriefingDashboard
// --check-stamp FILE prints the change stamp of one file (or none). All exit at once.
import AppKit
import WebKit

let appName = "Briefing Dashboard"
let notInstalledText = "Briefing Dashboard is not installed yet. Double-click Install Briefing Dashboard."

// Update files (section 24). Most reasons he reads come from apply-update.sh; these are the app's own.
let updateExtension = "bdupdate"
let maxUpdateBytes = 50 * 1024 * 1024
let notFromIslamText = "This file is not a Briefing Dashboard update from Islam."
let damagedText = "This update file is damaged."
let busyText = "An update is already being installed. Wait a minute, then try again."
let failedText = "The update could not be installed. Tell Islam."
let installingText = "Installing the update. Briefing Dashboard closes and opens again by itself."

/// BRIEFING_HOME from the environment, else the normal install folder.
func briefingHome(_ env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
    if let h = env["BRIEFING_HOME"], !h.isEmpty {
        return URL(fileURLWithPath: (h as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
    }
    return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        .appendingPathComponent("Library/Application Support/BriefingDashboard", isDirectory: true)
}

enum Decision: String {
    case load    // show it in the window
    case open    // hand it to the app that owns it
    case ignore  // do nothing
}

/// Absolute path with "." and ".." resolved, no trailing slash. Text only: it never looks at the disk.
func canonicalPath(_ path: String) -> String {
    var p = URL(fileURLWithPath: path).standardizedFileURL.path
    while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
    return p
}

/// The navigation rule. Pure: the same URL and home always give the same answer.
func decide(_ url: URL?, home: URL) -> Decision {
    guard let url = url, let scheme = url.scheme?.lowercased() else { return .ignore }
    switch scheme {
    case "file":
        if let host = url.host, !host.isEmpty, host.lowercased() != "localhost" { return .ignore }
        let path = url.path
        guard path.hasPrefix("/"), !path.contains("\u{0}") else { return .ignore }
        let root = canonicalPath(home.path)
        guard root != "/" else { return .ignore }
        return canonicalPath(path).hasPrefix(root + "/") ? .load : .ignore
    case "http", "https":
        guard let host = url.host, !host.isEmpty else { return .ignore }
        return .open
    case "mailto", "briefingdash":
        return .open
    default:
        return .ignore
    }
}

// MARK: fresh page on return (section 30)

/// Never reload twice within this many seconds.
let reloadCoolDown: TimeInterval = 2

enum ReloadDecision: String {
    case reload
    case noData = "no-data"      // data.js is not there (or not a file): keep what he sees
    case unchanged               // data.js is the one the page was loaded with
    case dialog                  // a dialog is open (on the page, or the app's own): never under his typing
    case tooSoon = "too-soon"    // the page was loaded less than reloadCoolDown seconds ago
}

/// A text that changes whenever data.js is rewritten or replaced (time to the nanosecond, size, file number),
/// nil when it is not a regular file. Reads the file's entry only, never its content.
func dataStamp(_ file: URL) -> String? {
    var st = stat()
    guard stat(file.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
    return "\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)-\(st.st_size)-\(st.st_ino)"
}

/// When the app reloads the page. Pure: the same inputs always give the same answer.
/// loaded: data.js's stamp when the page was loaded (nil: it was missing); current: its stamp now;
/// secondsSinceLoad: nil when no page was loaded yet. A clock that went backwards is not "too soon".
func reloadDecision(loaded: String?, current: String?, dialogOpen: Bool, secondsSinceLoad: TimeInterval?) -> ReloadDecision {
    guard let current = current else { return .noData }
    if loaded == current { return .unchanged }
    if dialogOpen { return .dialog }
    if let s = secondsSinceLoad, s >= 0, s < reloadCoolDown { return .tooSoon }
    return .reload
}

/// Read-only: asks the page whether a dialog is open. It changes nothing on the page.
let openDialogScript = "document.querySelector('dialog[open]') !== null"

// MARK: update files (section 24)

enum UpdateCheck: Equatable {
    case ok(String)       // the version, named in the question
    case refused(String)  // a reason he can read
    case ignore           // not an update file: nothing happens
}

/// Only the extension decides whether a file is taken as an update; apply-update.sh checks what is in it.
func isUpdateFile(_ url: URL) -> Bool { url.isFileURL && url.pathExtension.lowercased() == updateExtension }

func isVersion(_ s: String) -> Bool {
    s.range(of: #"^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$"#, options: .regularExpression) != nil
}

/// The environment for bin/apply-update.sh: this app's own, with BRIEFING_HOME set and a PATH.
func scriptEnvironment(_ home: URL) -> [String: String] {
    var env = ProcessInfo.processInfo.environment
    env["BRIEFING_HOME"] = home.path
    if (env["PATH"] ?? "").isEmpty { env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin" }
    return env
}

/// apply-update.sh's one line -> the result. Anything unexpected counts as a damaged file.
func parseCheck(_ output: String) -> UpdateCheck {
    let line = output.components(separatedBy: "\n").first ?? ""
    if line.hasPrefix("ok "), isVersion(String(line.dropFirst(3))) { return .ok(String(line.dropFirst(3))) }
    if line.hasPrefix("refused ") {
        let reason = String(line.dropFirst(8))
        if !reason.isEmpty, reason.count <= 300,
           !reason.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return .refused(reason)
        }
    }
    return .refused(damagedText)
}

/// Copies the file (at most 50 MB) to BRIEFING_HOME/updates/incoming.bdupdate (folder 700, file 600) and runs
/// bin/apply-update.sh check on the copy. It can take a moment: the window calls it off the main thread.
/// Returns the result and, on ok only, the copy (deleted in every other case).
func checkUpdate(_ url: URL, home: URL) -> (UpdateCheck, URL?) {
    guard isUpdateFile(url) else { return (.ignore, nil) }
    let fm = FileManager.default
    let script = home.appendingPathComponent("bin/apply-update.sh")
    guard fm.fileExists(atPath: script.path) else { return (.refused(notInstalledText), nil) }
    let source = url.resolvingSymlinksInPath()
    guard let values = try? source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
          values.isRegularFile == true, let size = values.fileSize else { return (.refused(damagedText), nil) }
    guard size <= maxUpdateBytes else { return (.refused(notFromIslamText), nil) }

    let folder = home.appendingPathComponent("updates", isDirectory: true)
    let copy = folder.appendingPathComponent("incoming.bdupdate")
    do {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        if canonicalPath(source.path) != canonicalPath(copy.path) {
            if fm.fileExists(atPath: copy.path) { try fm.removeItem(at: copy) }
            try fm.copyItem(at: source, to: copy)
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
    } catch {
        try? fm.removeItem(at: copy)
        return (.refused(damagedText), nil)
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = [script.path, "check", copy.path]
    process.environment = scriptEnvironment(home)
    process.standardInput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    let output = Pipe()
    process.standardOutput = output
    var result = UpdateCheck.refused(damagedText)
    if (try? process.run()) != nil {
        DispatchQueue.global().asyncAfter(deadline: .now() + 120) { if process.isRunning { process.terminate() } }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        result = parseCheck(String(decoding: data, as: UTF8.self))
    }
    if case .ok = result { return (result, copy) }
    try? fm.removeItem(at: copy)
    return (result, nil)
}

/// Starts bin/apply-update.sh install FILE detached from this app (its own process, nothing shared with the
/// app), so it keeps running when the installer stops the app. Paths go in as arguments, never as text.
func startInstall(_ copy: URL, home: URL) -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = ["-c", "/bin/zsh \"$1\" install \"$2\" </dev/null >/dev/null 2>&1 &!", "briefing-update",
                         home.appendingPathComponent("bin/apply-update.sh").path, copy.path]
    process.environment = scriptEnvironment(home)
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return false }
    process.waitUntilExit()
    return process.terminationStatus == 0
}

/// The file URLs in a drag; none for a drag without files (text from the page).
func draggedFiles(_ info: NSDraggingInfo) -> [URL] {
    let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
}

/// The page. A file dragged onto it never opens in the window: an update file goes to onUpdateFile, any
/// other file is refused. Drags without files go to the page as before.
final class PageView: WKWebView {
    var onUpdateFile: ((URL) -> Void)?

    /// nil for a drag without files (WebKit handles it), else what to do with the files.
    func fileOperation(_ sender: NSDraggingInfo) -> NSDragOperation? {
        let files = draggedFiles(sender)
        if files.isEmpty { return nil }
        return files.contains(where: isUpdateFile) ? .copy : []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileOperation(sender) ?? super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileOperation(sender) ?? super.draggingUpdated(sender)
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let sender = sender, fileOperation(sender) != nil { return }
        super.draggingExited(sender)
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let op = fileOperation(sender) { return op == .copy }
        return super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if fileOperation(sender) == nil { return super.performDragOperation(sender) }
        guard let url = draggedFiles(sender).first(where: isUpdateFile) else { return false }
        DispatchQueue.main.async { self.onUpdateFile?(url) }
        return true
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if let sender = sender, fileOperation(sender) != nil { return }
        super.concludeDragOperation(sender)
    }
}

/// The window's background, seen while the page is hidden: it takes update files the same way.
final class DropView: NSView {
    var onUpdateFile: ((URL) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggedFiles(sender).contains(where: isUpdateFile) ? .copy : []
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = draggedFiles(sender).first(where: isUpdateFile) else { return false }
        DispatchQueue.main.async { self.onUpdateFile?(url) }
        return true
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate {
    let home = briefingHome()
    var window: NSWindow!
    var webView: PageView!
    var message: NSTextField!
    var pendingUpdate: URL?   // a file opened before the window was ready
    var updating = false      // one update file at a time, from the drop until Install or Cancel
    var loadedStamp: String?  // data.js's stamp when the page's latest load began (section 30)
    var loadedAt: Date?       // when that load began
    var askingPage = false    // one "is a dialog open?" question to the page at a time

    var pageURL: URL { home.appendingPathComponent("dashboard/index.html") }
    var pageExists: Bool { FileManager.default.fileExists(atPath: pageURL.path) }
    var dataFile: URL { home.appendingPathComponent("dashboard/data.js") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The page is white even in dark mode (contract section 21): the window around it matches.
        NSApp.appearance = NSAppearance(named: .aqua)
        buildMenu()

        let config = WKWebViewConfiguration()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let content = DropView(frame: NSRect(x: 0, y: 0, width: 1180, height: 840))
        content.onUpdateFile = { [weak self] url in self?.openUpdate(url) }
        webView = PageView(frame: content.bounds, configuration: config)
        webView.onUpdateFile = { [weak self] url in self?.openUpdate(url) }
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        content.addSubview(webView)

        message = NSTextField(wrappingLabelWithString: notInstalledText)
        message.font = .systemFont(ofSize: 17)
        message.alignment = .center
        message.preferredMaxLayoutWidth = 520
        message.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, constant: -48),
        ])

        window = NSWindow(contentRect: content.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = appName
        window.isReleasedWhenClosed = false  // closing only hides it; a Dock click brings it back
        window.contentView = content
        window.minSize = NSSize(width: 420, height: 480)
        window.center()
        window.setFrameAutosaveName("BriefingDashboardWindow")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        watchForReturn()
        showPage()

        // After the window is up: the result of the last update, then a file that started the app.
        DispatchQueue.main.async {
            self.showLastUpdateResult()
            if let url = self.pendingUpdate {
                self.pendingUpdate = nil
                self.openUpdate(url)
            }
        }
    }

    /// The page, or the plain "not installed" text when there is no page yet.
    func showPage() {
        let installed = pageExists
        message.stringValue = notInstalledText
        webView.isHidden = !installed
        message.isHidden = installed
        if installed { webView.loadFileURL(pageURL, allowingReadAccessTo: home) }
    }

    func showWindow() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: fresh page on return (section 30)

    /// Two of the four moments he comes back: the window visible again, the active Space changed, the Mac woke.
    /// (The fourth, the app becoming active, is applicationDidBecomeActive.) Nothing runs in between.
    func watchForReturn() {
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window,
                                               queue: .main) { [weak self] _ in
            if self?.window.occlusionState.contains(.visible) == true { self?.reloadIfStale() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.reloadIfStale() }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { reloadIfStale() }

    /// The app's own dialogs: the update question and alerts (a modal runs), or an update being checked.
    var appDialogShowing: Bool { updating || NSApp.modalWindow != nil }

    func reloadDecisionNow(dialogOpen: Bool) -> ReloadDecision {
        reloadDecision(loaded: loadedStamp, current: dataStamp(dataFile), dialogOpen: dialogOpen,
                       secondsSinceLoad: loadedAt.map { Date().timeIntervalSince($0) })
    }

    /// Reloads the page when data.js changed since the page was loaded, unless a dialog is open or the page
    /// was loaded less than 2 seconds ago. Called on every return; most calls end at the first look.
    func reloadIfStale() {
        guard let webView = webView, !askingPage, !webView.isHidden, webView.url != nil, pageExists,
              loadedAt != nil else { return }
        // First look: only what the app knows itself, so an unchanged file never costs a question to the page.
        guard reloadDecisionNow(dialogOpen: appDialogShowing) == .reload else { return }
        askingPage = true
        webView.evaluateJavaScript(openDialogScript) { [weak self] result, _ in
            guard let self = self else { return }
            self.askingPage = false
            // No answer (the page is gone or loading): do nothing; the next return asks again.
            guard let pageDialog = result as? Bool else { return }
            guard self.reloadDecisionNow(dialogOpen: pageDialog || self.appDialogShowing) == .reload else { return }
            // Counted as loaded now, so a second trigger in the same moment sees a fresh page.
            self.loadedStamp = dataStamp(self.dataFile)
            self.loadedAt = Date()
            self.webView.reloadFromOrigin()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // A click on the Dock icon brings the window back (and looks for the page again if it was missing or the
    // "installing" text is up). apply-update.sh opening the app after an update lands here too.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        if webView.isHidden { showPage() }
        showLastUpdateResult()
        return true
    }

    // MARK: update files (section 24)

    // Double-click on a .bdupdate file, or a drop on the Dock icon. Any other file is ignored.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: isUpdateFile) else { return }
        if window == nil { pendingUpdate = url; return }
        openUpdate(url)
    }

    func openUpdate(_ url: URL) {
        guard isUpdateFile(url) else { return }
        showWindow()
        if updating { tell(busyText); return }
        updating = true
        let home = self.home
        DispatchQueue.global(qos: .userInitiated).async {
            let (result, copy) = checkUpdate(url, home: home)
            DispatchQueue.main.async { self.finishCheck(result, copy) }
        }
    }

    func finishCheck(_ result: UpdateCheck, _ copy: URL?) {
        switch result {
        case .ignore:
            updating = false
        case .refused(let reason):
            updating = false
            tell(reason)
        case .ok(let version):
            guard let copy = copy else { updating = false; return }
            guard askInstall(version) else {
                try? FileManager.default.removeItem(at: copy)
                updating = false
                return
            }
            if startInstall(copy, home: home) {
                // The installer stops this app and opens the new one; until then, say so.
                webView.isHidden = true
                message.stringValue = installingText
                message.isHidden = false
            } else {
                try? FileManager.default.removeItem(at: copy)
                tell(failedText)
            }
            updating = false
        }
    }

    /// "Install Briefing Dashboard update <version>?" [Cancel] [Install], Cancel the default: Return cancels, and
    /// Cancel also has the keyboard focus, so a stray key never installs. Only a click on Install does.
    func askInstall(_ version: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Install Briefing Dashboard update \(version)?"
        alert.informativeText = "Briefing Dashboard closes and opens again by itself. Your page, your changes and your settings stay."
        let install = alert.addButton(withTitle: "Install")
        let cancel = alert.addButton(withTitle: "Cancel")
        install.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        alert.window.initialFirstResponder = cancel
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    func tell(_ text: String) {
        let alert = NSAlert()
        alert.messageText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    /// updates/last-result, written by apply-update.sh install: "installed <version>" or "failed <version>".
    /// Shown once (a failure only), then removed.
    func showLastUpdateResult() {
        let file = home.appendingPathComponent("updates/last-result")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(at: file)
        if text.hasPrefix("failed") { tell(failedText) }
    }

    // MARK: navigation (section 23)

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        switch decide(url, home: home) {
        case .load:
            decisionHandler(.allow)
        case .open:
            // A frame inside the page never opens another app on its own.
            if navigationAction.targetFrame?.isMainFrame ?? true, let url = url { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel)
        case .ignore:
            decisionHandler(.cancel)
        }
    }

    // target="_blank" and window.open follow the same rule; nothing opens a second window.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        switch decide(url, home: home) {
        case .load: webView.loadFileURL(url, allowingReadAccessTo: home)
        case .open: NSWorkspace.shared.open(url)
        case .ignore: break
        }
        return nil
    }

    // Every load of the page (the page's own timer reload and Cmd+R included) notes which data.js it starts with.
    // Taken when the load starts, before the page reads data.js: a change after that counts as a change.
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadedStamp = dataStamp(dataFile)
        loadedAt = Date()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if !pageExists { showPage() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        showPage()
    }

    // MARK: menu

    @objc func reloadPage(_ sender: Any?) {
        if webView.isHidden || webView.url == nil || !pageExists { showPage() } else { webView.reload() }
    }
    @objc func zoomIn(_ sender: Any?) { webView.pageZoom = min(webView.pageZoom + 0.1, 3) }
    @objc func zoomOut(_ sender: Any?) { webView.pageZoom = max(webView.pageZoom - 0.1, 0.5) }
    @objc func actualSize(_ sender: Any?) { webView.pageZoom = 1 }

    func buildMenu() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            main.addItem(item)
            let menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }
        @discardableResult
        func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                 _ mask: NSEvent.ModifierFlags = .command, mine: Bool = false) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = mask
            if mine { item.target = self }
            menu.addItem(item)
            return item
        }

        let app = submenu(appName)
        add(app, "About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        add(app, "Hide \(appName)", #selector(NSApplication.hide(_:)), "h")
        add(app, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(app, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        add(app, "Quit \(appName)", #selector(NSApplication.terminate(_:)), "q")

        let edit = submenu("Edit")
        add(edit, "Undo", Selector(("undo:")), "z")
        add(edit, "Redo", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Cut", #selector(NSText.cut(_:)), "x")
        add(edit, "Copy", #selector(NSText.copy(_:)), "c")
        add(edit, "Paste", #selector(NSText.paste(_:)), "v")
        add(edit, "Select All", #selector(NSText.selectAll(_:)), "a")

        let view = submenu("View")
        add(view, "Reload", #selector(reloadPage(_:)), "r", mine: true)
        view.addItem(.separator())
        add(view, "Actual Size", #selector(actualSize(_:)), "0", mine: true)
        add(view, "Zoom In", #selector(zoomIn(_:)), "+", mine: true)
        let zoomInEquals = add(view, "Zoom In", #selector(zoomIn(_:)), "=", mine: true)
        zoomInEquals.isHidden = true
        zoomInEquals.allowsKeyEquivalentWhenHidden = true
        add(view, "Zoom Out", #selector(zoomOut(_:)), "-", mine: true)
        view.addItem(.separator())
        add(view, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        let win = submenu("Window")
        add(win, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(win, "Zoom", #selector(NSWindow.performZoom(_:)))
        add(win, "Close", #selector(NSWindow.performClose(_:)), "w")
        win.addItem(.separator())
        add(win, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        NSApp.windowsMenu = win

        NSApp.mainMenu = main
    }
}

// MARK: start

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--check-url" {
    let home = briefingHome()
    for text in arguments.dropFirst() { print(decide(URL(string: text), home: home).rawValue) }
    exit(arguments.count > 1 ? 0 : 2)
}
if arguments.first == "--check-update" {
    guard arguments.count == 2 else { exit(2) }
    let (result, copy) = checkUpdate(URL(fileURLWithPath: arguments[1]), home: briefingHome())
    if let copy = copy { try? FileManager.default.removeItem(at: copy) }
    switch result {
    case .ok(let version): print("ok \(version)"); exit(0)
    case .refused(let reason): print("refused \(reason)"); exit(1)
    case .ignore: print("ignore"); exit(1)
    }
}

// --check-reload LOADED CURRENT DIALOG SECONDS: the reload decision for one situation (section 30).
// LOADED and CURRENT are data.js's stamp when the page was loaded and now ("none": the file is missing or the
// page was loaded without it; any other text, equal text means the same file); DIALOG is yes or no; SECONDS is
// the time since the page was loaded, or "none" for no page yet. Prints the decision; exit 0 only for reload.
if arguments.first == "--check-reload" {
    guard arguments.count == 5, arguments[3] == "yes" || arguments[3] == "no" else { exit(2) }
    var seconds: TimeInterval? = nil
    if arguments[4] != "none" {
        guard let s = TimeInterval(arguments[4]), s.isFinite else { exit(2) }
        seconds = s
    }
    func stamp(_ text: String) -> String? { text == "none" ? nil : text }
    let d = reloadDecision(loaded: stamp(arguments[1]), current: stamp(arguments[2]), dialogOpen: arguments[3] == "yes",
                           secondsSinceLoad: seconds)
    print(d.rawValue)
    exit(d == .reload ? 0 : 1)
}
// --check-stamp FILE: the change stamp of one file, or "none" (exit 1) when it is missing or not a regular file.
if arguments.first == "--check-stamp" {
    guard arguments.count == 2 else { exit(2) }
    guard let s = dataStamp(URL(fileURLWithPath: arguments[1])) else { print("none"); exit(1) }
    print(s)
    exit(0)
}

let delegate = AppDelegate()
let application = NSApplication.shared
application.setActivationPolicy(.regular)
application.delegate = delegate
application.run()
