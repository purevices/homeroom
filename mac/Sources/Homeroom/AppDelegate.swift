import AppKit
import HomeroomCore

/// The automatic edition's coordinator: schedule ticker, menu-bar item, Teams
/// automation (or a plain hand-off without Accessibility access), and dashboard bridge. The manual edition reuses the same window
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
    private var joinInFlight = false
    private var missingLinkKey: String?
    private var manualStatus: String?

    // Teams automation: every call runs on teamsQueue, results come back on the main queue.
    private let teams = TeamsAutomation()
    private let teamsQueue = DispatchQueue(label: "homeroom.teams", qos: .userInitiated)
    private let tracker = MeetingTracker()
    private var tracking = false
    private var scanning = false
    private var scanAfter = Date.distantPast
    private var phaseChangedAt = Date.distantPast
    /// Bumped whenever the meeting changes, so late results are dropped.
    private var generation = 0
    private var joinCancel: CancelFlag?
    private var joinScheduled = false
    private var chatCancel: CancelFlag?
    private var chatDetail: String?
    private var lastJoinURL: String?
    private var mediaCancel: CancelFlag?
    private var mediaChecked = false
    private var mediaVerified = false
    private var sessionLocked = false
    private var lockedNoticeKey: String?
    private var handedOffKey: String?
    private var teamsAccess = TeamsAutomation.trusted()
    private var checkingAccess = false
    private var nextAccessCheck = Date.distantPast
    private var settingsErrorScope = "general"
    private var linkResult: [String: Any]?
    private lazy var chatSamples = MessageGenerator.samples(now: Date())

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        launchedAtLogin = Self.launchedAsLoginItem()
        didFinishLaunching = true

        if CommandLine.arguments.contains("--verify-desktop") {
            // No saved settings, schedule, notifications, or Teams requests during verification.
            preferences = Preferences()
            preferences.AutoJoin = false
            if let seedURL = AppIdentity.seedURL,
               let seed = try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: seedURL)) {
                preferences.Links = seed
            }
            dashboard = DashboardWindowController(host: self, manual: false)
            showDashboard()
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                print("Dashboard did not complete verification.")
                exit(1)
            }
            return
        }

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
        if !teamsAccess && !usesScopedAccess { _ = TeamsAutomation.trusted(prompt: true) }
        Log.info("Starting \(AppIdentity.name) (auto-join \(preferences.AutoJoin)).")
        startTimer()

        if !launchedAtLogin && !CommandLine.arguments.contains("--tray") {
            showDashboard()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        joinCancel?.cancel()
        mediaCancel?.cancel()
        chatCancel?.cancel()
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

    private func updateActivity(_ now: Date) {
        let needed = !sessionLocked && (joinInFlight || mediaCancel != nil || chatCancel != nil ||
            HostPolicy.shouldStayAwake(now: now, preferences: preferences))
        if needed, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled],
                reason: "Keep this Mac awake while Homeroom joins class."
            )
        } else if !needed, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    private func updateSession() {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return }
        let locked = (session["CGSSessionScreenIsLocked"] as? Bool == true) ||
                     (session[kCGSessionOnConsoleKey as String] as? Bool == false)
        guard locked != sessionLocked else { return }
        sessionLocked = locked
        if locked {
            joinCancel?.cancel()
            mediaCancel?.cancel()
            chatCancel?.cancel()
        } else {
            lockedNoticeKey = nil
            nextAccessCheck = .distantPast
        }
    }

    /// Query the actual Teams app off the main thread, including after permission
    /// changes. Do not repeatedly prompt on machines with per-application grants.
    private func refreshAccess(_ now: Date) {
        guard !checkingAccess, !joinInFlight, !sessionLocked, now >= nextAccessCheck else { return }
        checkingAccess = true
        nextAccessCheck = now.addingTimeInterval(15)
        teamsQueue.async { [weak self] in
            guard let self else { return }
            let allowed = self.teams.readAccess() ?? TeamsAutomation.trusted()
            DispatchQueue.main.async {
                self.checkingAccess = false
                if allowed != self.teamsAccess {
                    self.teamsAccess = allowed
                    if allowed { self.handedOffKey = nil }
                    self.dashboard?.refreshState()
                }
            }
        }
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

        updateSession()
        refreshAccess(now)
        updateActivity(now)
        if preferences.AutoJoin, !joinInFlight {
            let due = Schedule.due(
                now: now,
                catchUpMinutes: preferences.CatchUpMinutes,
                noClassDates: Set(preferences.NoClassDates),
                earlyDismissal: preferences.EarlyDismissal
            )
            if let due, let subject = due.subject {
                if let url = preferences.link(for: subject) {
                    if !preferences.Opened.contains(due.key), handedOffKey != due.key,
                       !(tracking && meetingPeriod?.key == due.key) {
                        if sessionLocked {
                            if lockedNoticeKey != due.key {
                                lockedNoticeKey = due.key
                                notify("Unlock your Mac to join class.", body: "Homeroom will retry after you unlock it during the catch-up window.")
                            }
                        } else if scheduler.shouldAttempt(due, now: now, opened: false) {
                            join(subject: subject, url: url, scheduled: true, period: due)
                        }
                    }
                } else if missingLinkKey != due.key {
                    missingLinkKey = due.key
                    Log.warn("\(subject) has no meeting link.")
                    notify("\(subject) has no meeting link.")
                }
            }
        }

        guard !sessionLocked else { return }
        if let joinCancel {
            if HostPolicy.shouldCancelJoinAtEnd(now: now, period: meetingPeriod, joiningScheduled: joinScheduled) { joinCancel.cancel() }
            return
        }
        if tracking || phase == .ended || (lastJoinURL != nil && phase == .needsAttention) {
            let over = meetingPeriod.map { now >= $0.end } ?? true
            let idle = phase == .ended || phase == .needsAttention
            if over && idle && now >= phaseChangedAt.addingTimeInterval(HostPolicy.meetingEndGrace) {
                clearMeeting()
            } else if tracking {
                pollMeeting(now)
            }
            return
        }

        if let period = meetingPeriod, now >= period.end.addingTimeInterval(120) {
            clearMeeting()
        }
    }

    private func join(subject: String?, url: String, scheduled: Bool, period: Period?) {
        guard !manual else {
            manualJoin(subject: subject, url: url)
            return
        }
        guard !joinInFlight, !sessionLocked else { return }
        let now = Date()
        let again = lastJoinURL == url && phase == .needsAttention && meetingPeriod?.key == period?.key
        clearMeeting()
        joinInFlight = true
        meetingPeriod = period
        browserURL = url
        lastJoinURL = url
        joinScheduled = scheduled
        let counts = period.map { $0.end > now } ?? false
        let attempt = counts ? scheduler.recordAttempt(period, now: now) : 0
        let label = subject ?? "Practice"
        setPhase(.opening)
        Log.info("Joining \(label) (\(scheduled ? "scheduled" : "manual"), attempt \(attempt)).")

        let cancel = CancelFlag()
        joinCancel = cancel
        let current = generation
        teamsQueue.async { [weak self] in
            guard let self else { return }
            var browser = false
            let result = self.teams.join(again: again, cancel: cancel, open: {
                DispatchQueue.main.sync {
                    guard !cancel.isCancelled else { return false }
                    if self.openInTeams(url) || self.openHTTPSInTeams(url) { return true }
                    browser = self.openInBrowser(url)
                    return false
                }
            }, fallback: {
                DispatchQueue.main.sync {
                    if !cancel.isCancelled { _ = self.openHTTPSInTeams(url) }
                }
            })
            let inBrowser = browser
            DispatchQueue.main.async {
                guard current == self.generation else { return }
                self.joined(label, result: result, cancelled: cancel.isCancelled, counts: counts, inBrowser: inBrowser)
            }
        }
        dashboard?.refreshState()
    }

    private func joined(_ label: String, result: JoinResult, cancelled: Bool, counts: Bool, inBrowser: Bool) {
        joinInFlight = false
        joinCancel = nil
        defer { dashboard?.refreshState() }
        guard !cancelled else { clearMeeting(); return }
        switch result {
        case .confirmed(let confirmed):
            teamsAccess = true
            tracking = true
            tracker.begin(Date())
            _ = tracker.observe(confirmed, now: Date())
            if counts { record(meetingPeriod) }
            if confirmed == .lobby {
                setPhase(.lobby)
                notify(statusText)
            } else {
                setPhase(.connecting)
                checkMedia()
            }
        case .noAccess:
            teamsAccess = false
            handedOffKey = meetingPeriod?.key
            setPhase(.needsAttention, detail: accessMessage)
        case .unconfirmed:
            if inBrowser { handedOffKey = meetingPeriod?.key }
            setPhase(.needsAttention, detail: inBrowser ? "Finish joining in your browser." : nil)
        }
    }

    /// Recheck once at admission, not during the call when the user may choose to speak.
    private func checkMedia() {
        guard mediaCancel == nil, !sessionLocked else { return }
        let current = generation
        let cancel = CancelFlag()
        mediaCancel = cancel
        teamsQueue.async { [weak self] in
            guard let self else { return }
            let verified = self.teams.verifyMeetingMedia(cancel: cancel)
            DispatchQueue.main.async {
                guard current == self.generation else { return }
                self.mediaCancel = nil
                guard !cancel.isCancelled else { return }
                self.mediaChecked = true
                self.mediaVerified = verified
                self.setPhase(.inMeeting)
                self.notify(self.statusText, body: verified ? "Mic and camera are off." : "Check your mic and camera in Teams. Chat is paused.")
                self.dashboard?.refreshState()
            }
        }
    }

    private func pollMeeting(_ now: Date) {
        guard !scanning, mediaCancel == nil, now >= scanAfter else { return }
        scanning = true
        let current = generation
        teamsQueue.async { [weak self] in
            guard let self else { return }
            let seen = self.teams.status()
            DispatchQueue.main.async {
                self.scanning = false
                guard current == self.generation, self.tracking, !self.sessionLocked else { return }
                self.scanAfter = Date().addingTimeInterval(2)
                if seen == .ended { self.tracking = false }
                if let next = self.tracker.observe(seen, now: Date()) {
                    if next == .inMeeting && !self.mediaChecked { self.checkMedia() }
                    else { self.setPhase(next) }
                }
                self.dashboard?.refreshState()
            }
        }
    }

    /// One line per class, once Teams shows we are in the meeting. Practice runs never post.
    private func startChat() {
        guard mediaVerified, !sessionLocked, let period = meetingPeriod, let subject = period.subject, period.start > .distantPast,
              preferences.chatMode != .off, chatCancel == nil, Date() < period.end else { return }
        do {
            guard try store.reserveChatAttempt(preferences, period) else { return }
        } catch {
            Log.error("Reserve chat attempt", error)
            chatDetail = "Couldn't save the chat attempt"
            return
        }
        let send = preferences.chatMode == .autoSend
        var message = preferences.message(for: subject)
        if preferences.MessageStyle != "Custom" {
            message = MessageGenerator.next(subject, now: Date(), recent: preferences.RecentMessages)
            preferences.RecentMessages = Array((preferences.RecentMessages + [message]).suffix(MessageGenerator.recentLimit))
            do { try store.save(preferences) } catch { Log.error("Save recent chat lines", error) }
        }
        let cancel = CancelFlag()
        chatCancel = cancel
        chatDetail = send ? "Posting to meeting chat" : "Preparing a draft"
        let current = generation
        teamsQueue.async { [weak self] in
            guard let self else { return }
            let result = self.teams.post(message, send: send, cancel: cancel)
            DispatchQueue.main.async {
                Log.info("Meeting chat result: \(result.rawValue).")
                guard current == self.generation else { return }
                self.chatCancel = nil
                self.chatDetail = result == .submitted ? "Message sent" : result == .drafted ? "Draft ready in Teams chat" : "Check Teams chat"
                self.notify(self.statusText)
                self.refreshStatusItem()
                self.dashboard?.refreshState()
            }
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
        lastJoinURL = nil
        mediaCancel?.cancel()
        mediaCancel = nil
        mediaChecked = false
        mediaVerified = false
        generation += 1
        tracking = false
        tracker.reset()
        scanAfter = .distantPast
        chatCancel?.cancel()
        chatCancel = nil
        chatDetail = nil
        refreshStatusItem()
        dashboard?.refreshState()
    }

    private func setPhase(_ state: JoinPhase, detail: String? = nil) {
        guard phase != state else { return }
        phase = state
        phaseChangedAt = Date()
        Log.info("Phase \(state.rawValue) for \(meetingPeriod?.subject ?? "Practice").")
        refreshStatusItem()
        if state == .inMeeting && tracking { startChat() }

        if state == .needsAttention {
            guard Date() >= attentionNoticeAt.addingTimeInterval(60) else { return }
            attentionNoticeAt = Date()
            notify(statusText, body: detail ?? "Open Teams or the meeting link to join.")
        }
    }

    private var statusText: String {
        let subject = meetingPeriod?.subject ?? "Practice"
        switch phase {
        case .opening: return "\(subject) · Opening Teams"
        case .connecting: return "\(subject) · Join requested"
        case .lobby: return "\(subject) · Waiting in the lobby"
        case .inMeeting:
            if !mediaVerified { return "\(subject) · In meeting · Check mic and camera" }
            return "\(subject) · In meeting" + (chatDetail.map { " · \($0)" } ?? "")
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

    /// Some short /meet/ links do not respond to the msteams scheme. Hand
    /// the original, case-sensitive HTTPS URL directly to the installed app.
    private func openHTTPSInTeams(_ url: String) -> Bool {
        guard TeamsLink.valid(url), let target = URL(string: url),
              let app = TeamsAutomation.bundles.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first
        else { return false }
        NSWorkspace.shared.open([target], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { Log.warn("Teams could not open the HTTPS meeting link.") }
        }
        return true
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
            "chatAvailable": !manual,
            "messageStyle": preferences.MessageStyle,
            "chatSamples": chatSamples,
            "linkHints": preferences.Links.compactMapValues { TeamsLink.valid($0) ? TeamsLink.hint($0) : nil },
            "catchUpMinutes": preferences.CatchUpMinutes,
            "linkResult": linkResult as Any? ?? NSNull(),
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
            if phase != nil {
                state["status"] = statusText
            } else {
                state["status"] = teamsAccess ? NSNull() as Any : accessMessage
            }
        }
        state["settingsErrorScope"] = settingsError == nil ? "general" : settingsErrorScope
        if let settingsError {
            if settingsError == startupApprovalMessage && LoginItem.isEnabled {
                self.settingsError = nil
                state["settingsError"] = NSNull()
            } else {
                state["settingsError"] = settingsError
            }
        } else if !manual && !teamsAccess {
            state["settingsError"] = accessMessage
        } else if !manual && LoginItem.requiresApproval {
            state["settingsError"] = startupApprovalMessage
        } else {
            state["settingsError"] = NSNull()
        }
        return state
    }

    private var usesScopedAccess: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    private var accessMessage: String {
        if usesScopedAccess {
            return "In Privacy & Security → System & App Protection Override, allow \(AppIdentity.name) to control Microsoft Teams only."
        }
        return "To let \(AppIdentity.name) press Join, turn it on in Privacy & Security → Accessibility."
    }

    private var startupApprovalMessage: String {
        "Allow \(AppIdentity.name) in System Settings > General > Login Items."
    }

    func setAutoJoin(_ enabled: Bool) {
        guard !manual, settingsAvailable, preferences.AutoJoin != enabled else { return }
        settingsErrorScope = "general"
        if !enabled && joinScheduled { joinCancel?.cancel() }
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
        settingsErrorScope = "general"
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
        let clears = !subject.isEmpty && message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard settingsAvailable, let choice = MeetingChatMode(rawValue: mode),
              subject.isEmpty || Schedule.subjects.contains(subject),
              clears || TeamsLink.validChatMessage(message) else {
            fail("chat", "Choose a chat mode and enter a single-line message of up to 160 characters.")
            return
        }
        let previousMode = preferences.chatMode
        let saved = savePreferences("chat", "Couldn't save your chat settings.") {
            $0.chatMode = choice
            if subject.isEmpty { $0.ChatMessage = message } else { $0.SubjectMessages[subject] = clears ? nil : message }
        }
        if saved && previousMode != choice { chatCancel?.cancel() }
    }

    func setMessageStyle(_ style: String) {
        guard settingsAvailable, ["Generated", "Custom"].contains(style) else { return }
        savePreferences("chat", "Couldn't save your message style.") { $0.MessageStyle = style }
    }

    func shuffleSamples() {
        chatSamples = MessageGenerator.samples(now: Date())
    }

    /// `id` comes back in the dashboard state with the outcome, so the page knows when to close its form.
    func saveLink(_ subject: String, url: String, id: String?) {
        let link = url.trimmingCharacters(in: .whitespacesAndNewlines)
        var saved = false
        if settingsAvailable, Schedule.subjects.contains(subject) {
            if TeamsLink.valid(link) {
                saved = savePreferences("links", "Couldn't save the \(subject) link.") { $0.Links[subject] = link }
            } else {
                fail("links", "That isn't a Teams meeting link.")
            }
        }
        if let id { linkResult = ["id": id, "ok": saved] }
    }

    func clearError() {
        settingsError = nil
    }

    /// The Mac app isn't notarized, so it can't replace itself: the new disk image downloads in the browser.
    func installUpdate(_ url: String) {
        guard url.hasPrefix("https://github.com/purevices/homeroom/releases/download/"), url.hasSuffix(".dmg"),
              let target = URL(string: url) else { return }
        NSWorkspace.shared.open(target)
    }

    private func fail(_ scope: String, _ message: String) {
        settingsErrorScope = scope
        settingsError = message
    }

    @discardableResult
    private func savePreferences(_ scope: String, _ failure: String, _ change: (Preferences) -> Void) -> Bool {
        let before = (preferences.chatMode, preferences.ChatMessage, preferences.SubjectMessages, preferences.MessageStyle, preferences.Links)
        change(preferences)
        do {
            try store.save(preferences)
            settingsError = nil
            return true
        } catch {
            Log.error("Save preferences", error)
            (preferences.chatMode, preferences.ChatMessage, preferences.SubjectMessages, preferences.MessageStyle, preferences.Links) = before
            fail(scope, failure)
            return false
        }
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

        if !teamsAccess {
            let access = NSMenuItem(title: "Allow Homeroom to press Join…", action: #selector(allowAccessAction), keyEquivalent: "")
            access.target = self
            menu.addItem(access)
        }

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

        let diagnostic = NSMenuItem(title: "Save Teams diagnostic…", action: #selector(saveDiagnosticAction), keyEquivalent: "")
        diagnostic.target = self
        menu.addItem(diagnostic)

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

    @objc private func saveDiagnosticAction() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Homeroom-Teams.txt"
        panel.message = "Saves versions, permission status and recognized controls. No names, links or chat text."
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        teamsQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.teams.diagnostic().write(to: destination, atomically: true, encoding: .utf8)
                DispatchQueue.main.async { self.notify("Teams diagnostic saved.") }
            } catch {
                DispatchQueue.main.async { self.notify("Couldn't save the Teams diagnostic.") }
            }
        }
    }

    @objc private func allowAccessAction() {
        _ = TeamsAutomation.trusted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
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
