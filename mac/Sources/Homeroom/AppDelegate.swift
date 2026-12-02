import AppKit
import HomeroomCore

/// The automatic edition's coordinator: schedule ticker, menu-bar item, Teams
/// hand-off, and dashboard bridge. The manual edition reuses the same window
/// and bridge but keeps the app in the Dock and quits when its window closes.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, DashboardHost {
    private let manual = AppIdentity.isManual
    private let scheduler = JoinScheduler()

    private var store: Store!
    private var preferences: Preferences!
    private var settingsAvailable = true
    private var settingsError: String?

    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var reopenObserver: NSObjectProtocol?
    private var statusItem: NSStatusItem?
    private var dashboard: DashboardWindowController?
    private var didFinishLaunching = false
    private var launchedAtLogin = false

    private var browserURL: String?
    private var meetingPeriod: Period?
    private var phase: JoinPhase?
    private var attentionNoticeAt = Date.distantPast
    private var meetingClearAt: Date?
    private var joinInFlight = false
    private var missingLinkKey: String?
    private var manualStatus: String?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        launchedAtLogin = Self.launchedAsLoginItem()
        didFinishLaunching = true

        Log.folder = AppIdentity.logsURL
        AppIdentity.prepareApplicationSupport()

        store = Store(
            url: AppIdentity.preferencesURL,
            fallbackCalendarURL: AppIdentity.calendarFallbackURL
        )
        preferences = store.load(seedURL: AppIdentity.seedURL)
        Log.info(
            "Preferences loaded (auto-join \(preferences.AutoJoin), " +
            "catch-up \(preferences.CatchUpMinutes) minutes)."
        )

        if manual {
            settingsAvailable = false
        }

        buildMainMenu()
        dashboard = DashboardWindowController(host: self, manual: manual)
        observeReopenRequests()

        if manual {
            showDashboard()
            return
        }

        configureStatusItem()
        refreshStatusItem()
        Notifier.shared.requestAuthorization()
        Log.info("Starting \(AppIdentity.name) (auto-join \(preferences.AutoJoin)).")
        startTimer()
        startActivity()

        if !launchedAtLogin && !CommandLine.arguments.contains("--tray") {
            showDashboard()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        if let reopenObserver {
            DistributedNotificationCenter.default().removeObserver(reopenObserver)
            self.reopenObserver = nil
        }
        Log.info("Stopped \(AppIdentity.name).")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        manual
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showDashboard()
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    private func startTimer() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    private func startActivity() {
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled],
            reason: "Join Homeroom classes on time."
        )
    }

    private func observeReopenRequests() {
        reopenObserver = DistributedNotificationCenter.default().addObserver(
            forName: AppIdentity.showDashboardNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.showDashboard()
        }
    }

    private static func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == AEEventID(kAEOpenApplication) &&
            event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue ==
            OSType(keyAELaunchedAsLogInItem)
    }

    // MARK: - Schedule

    private func tick() {
        guard didFinishLaunching, !manual, preferences != nil else { return }
        let now = Date()

        if preferences.AutoJoin, !joinInFlight {
            let due = Schedule.due(
                now: now,
                catchUpMinutes: preferences.CatchUpMinutes,
                noClassDates: Set(preferences.NoClassDates),
                earlyDismissal: preferences.EarlyDismissal
            )
            if let due, let subject = due.subject {
                if let url = preferences.link(for: subject) {
                    if scheduler.shouldAttempt(due, now: now, opened: preferences.Opened.contains(due.key)) {
                        join(subject: subject, url: url, scheduled: true, period: due)
                    }
                } else if missingLinkKey != due.key {
                    missingLinkKey = due.key
                    Log.warn("\(subject) has no meeting link.")
                    notify("\(subject) has no meeting link.")
                }
            }
        }

        if let meetingClearAt {
            if now >= meetingClearAt { clearMeeting() }
        } else if let period = meetingPeriod, now >= period.end.addingTimeInterval(120) {
            clearMeeting()
        }
    }

    private func join(subject: String?, url: String, scheduled: Bool, period: Period?) {
        guard !manual else {
            manualJoin(subject: subject, url: url)
            return
        }
        guard !joinInFlight else { return }

        let now = Date()
        joinInFlight = true
        defer {
            joinInFlight = false
            dashboard?.refreshState()
        }

        clearMeeting()
        meetingPeriod = period
        browserURL = url

        let countsForClass = period.map { $0.end > now } ?? false
        var attemptNumber = 0
        if countsForClass {
            attemptNumber = scheduler.recordAttempt(period, now: now)
        }
        let label = subject ?? "Practice"
        setPhase(.opening)
        Log.info(
            "Joining \(label) (\(scheduled ? "scheduled" : "manual"), " +
            "attempt \(attemptNumber)) \(Log.redact(url) ?? "")"
        )

        let openedInTeams = openInTeams(url)
        let openedInBrowser = openedInTeams ? false : openInBrowser(url)

        if !scheduled || period == nil || (period.map { $0.start > now } ?? false) {
            meetingClearAt = now.addingTimeInterval(120)
        }

        if openedInTeams || openedInBrowser {
            setPhase(.connecting)
            if countsForClass {
                record(period)
            }
            if openedInTeams {
                Log.info("Teams join requested for \(label).")
                notify("\(label) · Join requested", body: "Check Teams for the meeting.")
            } else {
                Log.warn("Teams could not be opened; the meeting was opened in the browser for \(label).")
                notify("\(label) · Check Teams", body: "The meeting opened in your browser.")
            }
        } else {
            setPhase(.needsAttention)
            Log.warn("Teams join was not requested for \(label).")
            notify(
                "\(label) · Check Teams",
                body: "Teams didn't open. Homeroom will try again shortly."
            )
        }
    }

    private func manualJoin(subject: String?, url: String) {
        guard !joinInFlight else { return }
        joinInFlight = true
        defer {
            joinInFlight = false
            dashboard?.refreshState()
        }
        let label = subject ?? "Practice"
        browserURL = url
        manualStatus = "\(label) · Opening Teams"
        Log.info("Joining \(label) (manual) \(Log.redact(url) ?? "")")

        if openInTeams(url) {
            manualStatus = "\(label) · Join requested in Teams"
            Log.info("Teams join requested for \(label).")
        } else if openInBrowser(url) {
            manualStatus = "\(label) · Opened in browser · Join in Teams"
            Log.warn("Teams could not be opened; the meeting was opened in the browser for \(label).")
        } else {
            manualStatus = "\(label) · Couldn't open Teams"
            Log.warn("Teams join was not requested for \(label).")
        }
    }

    private func record(_ period: Period?) {
        guard let period else { return }
        do {
            try store.record(preferences, period)
        } catch {
            Log.error("Save launch history", error)
            notify("Couldn't save the class launch history.")
        }
    }

    private func clearMeeting() {
        browserURL = nil
        meetingPeriod = nil
        phase = nil
        meetingClearAt = nil
        refreshStatusItem()
        dashboard?.refreshState()
    }

    private func setPhase(_ state: JoinPhase) {
        guard phase != state else { return }
        phase = state
        Log.info("Phase \(state.rawValue) for \(meetingPeriod?.subject ?? "Practice").")
        refreshStatusItem()

        if state == .needsAttention {
            guard Date() >= attentionNoticeAt.addingTimeInterval(60) else { return }
            attentionNoticeAt = Date()
            notify(statusText, body: "Open Teams or the meeting link to join.")
        }
    }

    private var statusText: String {
        let subject = meetingPeriod?.subject ?? "Practice"
        switch phase {
        case .opening: return "\(subject) · Opening Teams"
        case .connecting: return "\(subject) · Join requested"
        case .lobby: return "\(subject) · Waiting in the lobby"
        case .inMeeting: return "\(subject) · In meeting"
        case .needsAttention: return "\(subject) · Check Teams"
        case .ended: return "\(subject) · Meeting ended"
        default: return "No active meeting"
        }
    }

    private func notify(_ title: String, body: String? = nil) {
        let text = body ?? title
        Log.info("Notice: \(title)\(body == nil ? "" : " — \(text)")")
        guard !manual else { return }
        Notifier.shared.notify(title: title, body: text)
    }

    // MARK: - Teams

    private func openInTeams(_ url: String) -> Bool {
        guard let link = TeamsLink.desktopLink(url), let target = URL(string: link) else { return false }
        return NSWorkspace.shared.open(target)
    }

    private func openInBrowser(_ url: String) -> Bool {
        guard let target = URL(string: url) else { return false }
        return NSWorkspace.shared.open(target)
    }

    private func focusMeeting() {
        guard let browserURL else { return }
        if openInTeams(browserURL) { return }
        if !openInBrowser(browserURL) {
            Log.warn("macOS couldn't open the Teams meeting link.")
            notify("macOS couldn't open the Teams meeting link.")
        }
    }

    private func practiceFromClipboard() {
        guard let raw = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            TeamsLink.valid(raw) else {
            Log.warn("Clipboard did not contain a valid Teams meeting link.")
            notify("Copy a valid Microsoft Teams meeting link first.")
            return
        }
        join(subject: nil, url: raw, scheduled: false, period: nil)
    }

    // MARK: - DashboardHost

    func dashboardState() -> [String: Any] {
        guard preferences != nil else {
            return [
                "platform": "macos",
                "autoJoin": false,
                "startup": false,
                "chatAvailable": false,
                "chatMode": "Off",
                "chatMessage": "",
                "subjectMessages": [String: String](),
                "subjects": Schedule.subjects,
                "settingsError": "Homeroom is still starting.",
                "settingsAvailable": false,
                "status": "No active meeting",
                "linkedSubjects": [String](),
                "joining": false
            ]
        }

        var state: [String: Any] = [
            "platform": "macos",
            "autoJoin": manual ? false : preferences.AutoJoin,
            "startup": manual ? false : startupEnabled,
            "chatAvailable": false,
            "chatMode": preferences.chatMode.rawValue,
            "chatMessage": preferences.ChatMessage,
            "subjectMessages": preferences.SubjectMessages,
            "subjects": Schedule.subjects,
            "settingsAvailable": manual ? false : settingsAvailable,
            "linkedSubjects": Schedule.subjects.filter { preferences.link(for: $0) != nil },
            "joining": joinInFlight
        ]

        if manual {
            if let manualStatus {
                state["status"] = manualStatus
            } else {
                state["status"] = NSNull()
            }
        } else {
            state["status"] = phase != nil ? statusText : NSNull()
        }
        if let settingsError {
            if settingsError == startupApprovalMessage && LoginItem.isEnabled {
                self.settingsError = nil
                state["settingsError"] = NSNull()
            } else {
                state["settingsError"] = settingsError
            }
        } else if !manual && LoginItem.requiresApproval {
            state["settingsError"] = startupApprovalMessage
        } else {
            state["settingsError"] = NSNull()
        }
        return state
    }

    private var startupApprovalMessage: String {
        "Allow \(AppIdentity.name) in System Settings > General > Login Items."
    }

    func setAutoJoin(_ enabled: Bool) {
        guard !manual, settingsAvailable, preferences.AutoJoin != enabled else { return }
        preferences.AutoJoin = enabled
        do {
            try store.save(preferences)
        } catch {
            preferences.AutoJoin = !enabled
            Log.error("Save auto-join setting", error)
            settingsError = "Couldn't save the auto-join setting."
            notify(settingsError!)
            dashboard?.refreshState()
            return
        }
        settingsError = nil
        Log.info("Auto-join \(enabled ? "resumed" : "paused").")
        notify(enabled ? "Auto-join resumed." : "Auto-join paused.")
        refreshStatusItem()
        dashboard?.refreshState()
        if enabled { tick() }
    }

    private var startupEnabled: Bool {
        LoginItem.available && (LoginItem.isEnabled || LoginItem.requiresApproval)
    }

    private func toggleStartup() {
        setStartup(!startupEnabled)
    }

    func setStartup(_ enabled: Bool) {
        guard !manual, settingsAvailable else { return }
        if enabled && !AppIdentity.isInApplications {
            settingsError = "Move \(AppIdentity.name) to Applications before turning on Start at login."
            notify(
                "Move \(AppIdentity.name) to Applications",
                body: "Start at login works from the Applications folder."
            )
            dashboard?.refreshState()
            return
        }
        do {
            try LoginItem.set(enabled)
            settingsError = nil
            Log.info("Start at login changed to \(enabled).")
            if enabled && LoginItem.requiresApproval {
                settingsError = startupApprovalMessage
                notify(
                    "Approve \(AppIdentity.name) in Login Items",
                    body: "macOS needs your approval before Homeroom can open at login."
                )
                LoginItem.openSystemSettings()
            } else {
                notify(enabled ? "\(AppIdentity.name) will start at login." : "Start at login is off.")
            }
        } catch {
            Log.error("Change start at login", error)
            settingsError = "Couldn't change the login item. Open System Settings > General > Login Items."
            notify(settingsError!)
        }
        refreshStatusItem()
        dashboard?.refreshState()
    }

    func saveChat(mode: String, message: String, subject: String) {
        // The macOS edition does not automate Teams chat yet; the dashboard
        // hides these controls when `chatAvailable` is false.
        settingsError = "Meeting chat automation is available in the Windows edition only."
        dashboard?.refreshState()
    }

    func joinClass(_ subject: String) {
        guard Schedule.subjects.contains(subject),
              let url = preferences.link(for: subject) else {
            notify("\(subject) has no meeting link.")
            return
        }
        let now = Date()
        let current = Schedule.on(now).first { period in
            period.subject == subject &&
                now >= period.start.addingTimeInterval(-5 * 60) &&
                now < period.end
        }
        join(
            subject: subject,
            url: url,
            scheduled: false,
            period: current ?? Period(subject: subject, start: .distantPast, end: .distantPast)
        )
    }

    func practice(_ url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TeamsLink.valid(trimmed) else {
            settingsError = "The practice link isn't a valid Microsoft Teams meeting link."
            dashboard?.refreshState()
            return
        }
        settingsError = nil
        join(subject: nil, url: trimmed, scheduled: false, period: nil)
    }

    func requestQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - Window and menu bar

    private func showDashboard() {
        if dashboard == nil {
            dashboard = DashboardWindowController(host: self, manual: manual)
        }
        dashboard?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.setAccessibilityLabel("\(AppIdentity.name) status")
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
    }

    private func refreshStatusItem() {
        guard let button = statusItem?.button else { return }
        button.toolTip = "\(AppIdentity.name) · \(statusText)"
        let name = phase == .needsAttention ? "bell.badge.fill" : "bell.fill"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: AppIdentity.name)
        image?.isTemplate = true
        button.image = image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard preferences != nil else { return }
        menu.removeAllItems()

        let open = NSMenuItem(title: "Open \(AppIdentity.name)", action: #selector(openDashboardAction), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        let status = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        menu.addItem(.separator())

        let pause = NSMenuItem(
            title: preferences.AutoJoin ? "Pause auto-join" : "Resume auto-join",
            action: #selector(toggleAutoJoinAction),
            keyEquivalent: ""
        )
        pause.target = self
        pause.isEnabled = settingsAvailable
        menu.addItem(pause)

        let startup = NSMenuItem(title: "Start at login", action: #selector(toggleStartupAction), keyEquivalent: "")
        startup.target = self
        startup.state = startupEnabled ? .on : .off
        startup.isEnabled = settingsAvailable
        menu.addItem(startup)

        let joinRoot = NSMenuItem(title: "Join a class", action: nil, keyEquivalent: "")
        let joinMenu = NSMenu()
        for subject in Schedule.subjects where preferences.link(for: subject) != nil {
            let item = NSMenuItem(title: subject, action: #selector(joinFromMenu), keyEquivalent: "")
            item.target = self
            item.representedObject = subject
            joinMenu.addItem(item)
        }
        joinRoot.submenu = joinMenu
        joinRoot.isEnabled = !joinMenu.items.isEmpty
        menu.addItem(joinRoot)

        let practice = NSMenuItem(
            title: "Test Teams link from clipboard",
            action: #selector(practiceFromClipboardAction),
            keyEquivalent: ""
        )
        practice.target = self
        menu.addItem(practice)

        let openTeams = NSMenuItem(title: "Open Teams", action: #selector(openTeamsAction), keyEquivalent: "")
        openTeams.target = self
        openTeams.isEnabled = browserURL != nil
        menu.addItem(openTeams)

        let openBrowser = NSMenuItem(
            title: "Open meeting in browser",
            action: #selector(openBrowserAction),
            keyEquivalent: ""
        )
        openBrowser.target = self
        openBrowser.isEnabled = browserURL != nil
        menu.addItem(openBrowser)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Exit \(AppIdentity.name)", action: #selector(quitAction), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func openDashboardAction() {
        showDashboard()
    }

    @objc private func toggleAutoJoinAction() {
        setAutoJoin(!preferences.AutoJoin)
    }

    @objc private func toggleStartupAction() {
        toggleStartup()
    }

    @objc private func joinFromMenu(_ sender: NSMenuItem) {
        guard let subject = sender.representedObject as? String else { return }
        joinClass(subject)
    }

    @objc private func practiceFromClipboardAction() {
        practiceFromClipboard()
    }

    @objc private func openTeamsAction() {
        focusMeeting()
    }

    @objc private func openBrowserAction() {
        guard let browserURL else { return }
        if !openInBrowser(browserURL) {
            Log.warn("macOS couldn't open the meeting link in the browser.")
        }
    }

    @objc private func quitAction() {
        requestQuit()
    }

    @objc private func hideWindowAction() {
        if manual {
            NSApp.hide(nil)
        } else {
            dashboard?.window?.orderOut(nil)
        }
    }

    @objc private func showSettingsAction() {
        showDashboard()
        dashboard?.openSettings()
    }

    private func buildMainMenu() {
        let main = NSMenu()

        let appRoot = NSMenuItem(title: AppIdentity.name, action: nil, keyEquivalent: "")
        main.addItem(appRoot)
        let appMenu = NSMenu()
        appRoot.submenu = appMenu
        appMenu.addItem(withTitle: "About \(AppIdentity.name)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(showSettingsAction), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide \(AppIdentity.name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        appMenu.items.last?.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit \(AppIdentity.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let editRoot = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        main.addItem(editRoot)
        let editMenu = NSMenu(title: "Edit")
        editRoot.submenu = editMenu
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let windowRoot = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        main.addItem(windowRoot)
        let windowMenu = NSMenu(title: "Window")
        windowRoot.submenu = windowMenu
        let hide = NSMenuItem(
            title: manual ? "Hide" : "Hide Window",
            action: #selector(hideWindowAction),
            keyEquivalent: "m"
        )
        hide.target = self
        windowMenu.addItem(hide)
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }
}
