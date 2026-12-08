import AppKit
import SwiftUI
import ApplicationServices
import ServiceManagement

private func symbol(_ name: String) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)
}

private final class SearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// The results' scroll view offers every scroll event to `sideways` first, which takes those of a sideways swipe.
/// Overriding scrollWheel also turns off responsive scrolling, which would otherwise hand the rest of a gesture to
/// the scroll view after its first event, out of the palette's sight.
private final class ResultsScrollView: NSScrollView {
    var sideways: ((NSEvent) -> Bool)?

    override func scrollWheel(with event: NSEvent) {
        if sideways?(event) == true { return }
        super.scrollWheel(with: event)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    private let preview = CommandLine.arguments.contains("--preview")
    private var bridges: [Browser: BrowserBridge] = [:]
    private var stores: [Browser: TabStore] = [:]
    /// Each browser's latest tabs while the palette is open, merged into `tabs`.
    private var snapshots: [Browser: TabSnapshot] = [:]
    /// Browsers asked for their tabs whose answer has not arrived yet.
    private var waiting: Set<Browser> = []
    private var browserErrors: [Browser: Error] = [:]
    private lazy var favicons = FaviconStore()
    private lazy var browserHistory = BrowserHistory()
    private lazy var historyStore = HistoryStore(safariReader: { url, date in
        AppDelegate.excludedProfiles.contains(HistoryProfile.safariID) ? .empty : try HistoryStore.readSafari(at: url, now: date)
    }, profileReader: { [weak self, browserHistory] date in
        let found = browserHistory.read(excluding: AppDelegate.excludedProfiles, now: date)
        DispatchQueue.main.async { self?.didImport(found) }
        return found.snapshot
    })
    /// Every browser profile the last history import found, for the History Profiles menu.
    private var historyProfiles: [HistoryProfile] = []
    private var unreadableProfiles: Set<String> = []
    private lazy var learning = LearningStore(directory: preview ? nil : LearningStore.defaultDirectory)
    private lazy var wordNeighbors = WordNeighbors()
    private var similarWords: [BrowserTab: String] = [:]
    private var pageText = PageTextIndex()
    private var pageTextQueue: [BrowserTab] = []
    private var pageTextReading = false
    private var mentions: [BrowserTab: String] = [:]
    private var pageTextEnabled: Bool { UserDefaults.standard.bool(forKey: "PageTextEnabled") }
    private let assistant = TabAssistant()
    private var assistantQuestion: String?
    private var assistantPicks: [BrowserTab] = []
    private var assistantStatus: String?
    private var assistantWork: DispatchWorkItem?
    private let chromeLink = ChromeExtensionLink()
    private let firefoxLink = FirefoxLink()
    /// The browsers reached through Tab Scout's extension whose extension is connected now. Only they are asked
    /// for tabs, and only over them does Cmd+T open the palette; in the others it stays the browser's own.
    private var connectedExtensions: Set<Browser> = []
    private let grouper = TabGrouper()
    private let chromeProfiles = ChromeProfiles()
    private let zenSpaces = ZenSpaces()
    /// The profiles of the browser the palette opened over, while it has more than one.
    private var profileState: ProfileState?
    private var profileSwipe = ProfileSwipe(count: 0, index: 0)
    /// Which places the palette swipes between, their colors and patterns, and how swiping feels.
    private var placeSettings = PlaceSettings(defaults: .standard)
    /// Every place last read, before the hidden ones are left out, for the settings window.
    private var knownPlaces: [BrowserProfile] = []
    private var settingsWindow: NSWindow?
    private let settingsModel = SettingsModel()
    /// The place the palette is in, Safari or a Chrome profile, or is being switched to.
    private var spaceIndex = 0
    private var profileTimer: Timer?
    private var profileSwitch: DispatchWorkItem?
    private var profileSwitching = false
    /// While Chrome brings a profile's window forward, the palette takes keyboard focus back instead of closing.
    private var keepPanelUntil: Date?
    /// After a profile switch, no browser is read again until the palette closes, so the listed tabs change once,
    /// to the new profile's, and never reorder under the pointer.
    private var listFrozen = false
    /// After a profile switch, the tab Chrome reports on screen, which the listed tabs follow instead of the one read
    /// with them.
    private var activeOverride: BrowserTab?
    /// From a profile switch until its tabs are listed; Enter pressed meanwhile waits for them.
    private var awaitingProfileTabs = false
    /// Counts place switches, so the answer to an earlier one cannot undo a later one.
    private var switchSerial = 0
    /// Whether the swipe under way takes the tab on screen along, as holding Option makes it.
    private var carrying = false
    /// The tabs each command closed, the latest last, for `undo`. Kept until Tab Scout quits.
    private var closedBatches: [[BrowserTab]] = []
    /// What the last command did, shown in the footer until something is typed.
    private var notice: String?
    /// Whether the footer is saying where an Option swipe would take the tab.
    private var carryHint = false
    /// How many profiles Chrome had when last read. With more than one, the palette over Chrome lists only the profile
    /// in front.
    private var chromeProfileCount = 0
    /// Which extension connection, and so which Chrome profile, sees each Chrome window. A window belongs to one profile
    /// for good, so answers are kept while the same extensions stay connected.
    private var windowOwners: [Int: Int] = [:]
    private var ownerConnections: Set<Int> = []
    private var learningOwners = false
    /// Whether the palette is over a Chrome profile whose windows cannot be told from other profiles', for lack of
    /// Tab Scout's extension.
    private var profilesUnseparated = false
    private var lastSeen: [PageTextIndex.Key: Date] = [:]
    private var shownFeatures: [BrowserTab: RankingFeatures] = [:]
    private var rankingItem: NSMenuItem?
    private var training = false
    private lazy var googleSuggestions = GoogleSuggestionsService()
    private let historyQueue = DispatchQueue(label: "local.tabscout.history-index", qos: .userInitiated)
    private var historyIndex = HistorySearchIndex(.empty)
    private var indexedHistory: HistorySnapshot?
    private var openTabs = OpenTabLookup([])
    private var remoteSuggestions: [String] = []
    private var historyRequestID = 0
    private var historyError: Error?
    private var historyLoaded = false
    private lazy var relativeDate: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()
    private var googleEnabled: Bool { UserDefaults.standard.bool(forKey: "GoogleSuggestionsEnabled") }
    private var safariHistoryEnabled: Bool { UserDefaults.standard.bool(forKey: "SafariHistoryEnabled") }
    /// Read by the history worker too; UserDefaults is safe to read from any thread.
    private static var excludedProfiles: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "ExcludedHistoryProfiles") ?? [])
    }
    private var searchIndex = TabSearchIndex([])
    private var windowNumbers: [Browser: [Int: Int]] = [:]
    private var statusItem: NSStatusItem!
    private var pauseItem: NSMenuItem!
    private var eventTap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var capturedT = false
    /// The browser in front, nil while another app is.
    private var frontBrowser: Browser?
    /// The browser most recently in front: new tabs open there, and the palette centers on its window.
    private var lastBrowser: Browser = .safari
    /// Whether Cmd+T in a browser opens the palette; kept across launches.
    private var enabled = UserDefaults.standard.object(forKey: "CaptureEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "CaptureEnabled") }
    }
    /// Whether the palette and Settings are dressed for Christmas; kept across launches.
    private var christmas = UserDefaults.standard.bool(forKey: "ChristmasTheme") {
        didSet { if !preview { UserDefaults.standard.set(christmas, forKey: "ChristmasTheme") } }
    }
    /// The Christmas theme's snow, lights, drift and hat on the palette, hidden while the theme is off.
    private var ornaments: [ChristmasOrnament] = []
    private var workspaceObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var permissionTimer: Timer?
    private let dragGuide = SettingsDragGuide()
    private var cacheTimer: Timer?
    private var panel: SearchPanel!
    private var searchField: NSTextField!
    private var table: NSTableView!
    private var results: NSScrollView!
    /// What `sweep` opens in place of the results: a dial for how long a tab may go unseen, and the tabs that go.
    private var sweepPanel: SweepPanelView!
    private var sweeping: Bool { sweepPanel?.isHidden == false }
    /// The time `sweep` last closed tabs after, which Enter, Enter sweeps with again.
    private var sweepHours: Int {
        get { (UserDefaults.standard.object(forKey: "SweepHours") as? Int).map { min(max($0, SweepAge.range.lowerBound), SweepAge.range.upperBound) } ?? SweepAge.standard }
        set { if !preview { UserDefaults.standard.set(newValue, forKey: "SweepHours") } }
    }
    /// What `history` opens in place of the results: every browser's history as one list of days.
    private var historyPanel: HistoryPanelView!
    private var browsingHistory: Bool { historyPanel?.isHidden == false }
    /// Reads every browser's history for the panel, apart from the queue that reads it for ranking.
    private let timelineQueue = DispatchQueue(label: "local.tabscout.history-timeline", qos: .userInitiated)
    /// Counts readings, so one that returns after the panel closed or opened again is dropped.
    private var timelineRequest = 0
    /// Remembers the pages read for the history panel between its openings. Only `timelineQueue` uses it.
    private lazy var timelineReader = HistoryTimelineReader(history: browserHistory)
    /// When history was last read, or set off to be, for the panel.
    private var timelineRead = Date.distantPast
    /// Lets go of the remembered pages when macOS runs short of memory; the next opening reads them again.
    private var memoryPressure: DispatchSourceMemoryPressure?
    /// The magnifier beside the search field, a clock while history is searched.
    private var searchGlyph: NSImageView!
    /// When each preview tab was last seen, so a preview can show the sweep panel.
    private var previewSeen: [BrowserTab: Date] = [:]
    /// Each browser's pinned tabs as last read, which `sweep` leaves open.
    private var pinnedTabs: [Browser: PinnedTabs] = [:]
    private var readingPinned: Set<Browser> = []
    private var profileAura: ProfileAuraView!
    private var profilePill: ProfilePillView!
    private var profileDots: ProfileDotsView!
    /// Keeps the footer's text clear of the profile dots while they show.
    private var footerBeforeDots: NSLayoutConstraint!
    private var footer: NSTextField!
    private var emptyLabel: NSTextField!
    private var retryButton: NSButton!
    private var tabs: [BrowserTab] = []
    private var focusHistory = TabFocusHistory()
    private var focusTracker = FocusTracker()
    private var focusObservers: [Browser: BrowserFocusObserver] = [:]
    private var activeReadInFlight = false
    private var activeReadAgain = false
    private var launchObserver: NSObjectProtocol?
    private var tabDwell: [BrowserTab: Double] = [:]
    private var relatedTabs: [BrowserTab: (strength: Double, shared: TabEntity)] = [:]
    private var tabTransition: [BrowserTab: Double] = [:]
    private var tabTimeOfDay: [BrowserTab: Double] = [:]
    private var activeTab: BrowserTab?
    private var previousTab: BrowserTab?
    private var focusOrder: [BrowserTab] = []
    private var rows: [SearchRow] = []
    private var requestID = 0
    private var loading = false
    private var acting = false
    private var ready = false
    private var pendingActivation: Bool?
    /// While Shift is held, the typed text opening in a new tab is listed first, as Shift+Enter does.
    private var newTabFirst = false
    private var returnApp: NSRunningApplication?
    /// Why the last attempt to reach a browser failed, shown on the Setup page until the next attempt.
    private var setupProblem: (text: String, help: String?)?
    /// Browsers whose Automation access the setup window is asking for.
    private var requestingAccess: Set<Browser> = []
    /// How many Chrome profiles had the extension connected when Add to Chrome was clicked; the setup window shows
    /// how to add it until one more connects.
    private var chromeProfilesBeforeAdding: Int?
    /// Whether Tab Scout's extension has connected from a Chrome profile, so it counts as added while Chrome is closed.
    private var chromeExtensionAdded: Bool {
        get { UserDefaults.standard.bool(forKey: "ChromeExtensionAdded") }
        set { UserDefaults.standard.set(newValue, forKey: "ChromeExtensionAdded") }
    }
    /// The browser whose extension the Setup page is waiting for, after its Add button was clicked.
    private var addingExtension: Browser?
    private var allowedBrowsers: Set<Browser> = []
    private var deniedBrowsers: Set<Browser> = []
    /// Browsers whose page text could not be read; Chrome needs Allow JavaScript from Apple Events.
    private var pageTextUnavailable: Set<Browser> = []
    private var versionText: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "Version \(info["CFBundleShortVersionString"] as? String ?? "unknown")"
        return (info["TabScoutBuild"] as? String).map { "\(version) (\($0))" } ?? version
    }
    private var controlPermissionName: String {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? "Device Control and Data Access" : "Accessibility"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !preview, let existing = NSRunningApplication.runningApplications(withBundleIdentifier: "local.tabscout.app").first(where: { $0.processIdentifier != getpid() }) {
            existing.activate(options: [.activateAllWindows])
            NSApp.terminate(nil)
            return
        }
        NSApp.setActivationPolicy(.accessory)
        let scripts = ["SafariBridge", "ChromeBridge"].compactMap { Bundle.main.url(forResource: $0, withExtension: "scpt") }
        guard scripts.count == 2 else {
            let alert = NSAlert()
            alert.messageText = "Tab Scout could not start"
            alert.informativeText = "SafariBridge.scpt or ChromeBridge.scpt is missing. Rebuild the app using build.sh."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        // Not in a preview, which reads no history: making the reader would empty the folder the installed
        // Tab Scout copies browsers' databases into, perhaps while it reads one.
        if !preview {
            let reader = timelineReader
            let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: timelineQueue)
            pressure.setEventHandler { reader.forget() }
            pressure.resume()
            memoryPressure = pressure
        }
        bridges = [.safari: BrowserBridge(scriptURL: scripts[0]),
                   // Chrome may be launching or asking for permission; Safari's tabs never wait for it anyway.
                   .chrome: BrowserBridge(browser: .chrome, scriptURL: scripts[1],
                                          executor: { try ScriptProcess.execute(scriptURL: $0, arguments: $1, timeout: 20) })]
        for browser in Browser.allCases where browser.usesExtension {
            bridges[browser] = BrowserBridge(browser: browser, transport: { [weak self, firefoxLink] arguments in
                let data = try firefoxLink.run(arguments, in: browser)
                // The extension raises the tab's window; the browser itself comes forward here when another app is in front.
                if ["switch", "url", "search", "new-tab"].contains(arguments.first ?? "") {
                    DispatchQueue.main.async { self?.bringForward(browser) { _ in } }
                }
                return data
            }, pageOpener: Self.openOwnPage)
        }
        for browser in Browser.allCases {
            let store = TabStore { [weak self] completion in self?.bridges[browser]?.list(completion: completion) }
            store.onPermissionDenied = { [weak self] in
                self?.allowedBrowsers.remove(browser)
                self?.deniedBrowsers.insert(browser)
                self?.updateSetup()
            }
            // Every read, including background prewarms, proves access, and a read of the browser last in front notes
            // which tab is on screen.
            store.onSnapshot = { [weak self] snapshot in
                guard let self else { return }
                // Safari's script answers without asking Safari when it is closed, which proves nothing about access.
                if !snapshot.tabs.isEmpty || self.isRunning(browser) {
                    self.allowedBrowsers.insert(browser)
                    self.deniedBrowsers.remove(browser)
                }
                if browser == .chrome { self.learnWindowOwners(Set(snapshot.tabs.map(\.windowID))) }
                self.noteOpen(snapshot.tabs, in: browser)
                guard browser == self.lastBrowser, let active = snapshot.active else { return }
                self.observeFocus(active)
            }
            stores[browser] = store
            // A browser reached through the extension says itself when its tab on screen changes.
            guard !browser.usesExtension else { continue }
            let observer = BrowserFocusObserver()
            observer.onChange = { [weak self] in if self?.frontBrowser == browser { self?.readActiveTab() } }
            focusObservers[browser] = observer
        }
        buildMenu()
        buildPanel()
        reloadHistory()
        frontBrowser = servedBrowser(NSWorkspace.shared.frontmostApplication)
        lastBrowser = frontBrowser ?? (isRunning(.safari) ? nil : Browser.allCases.first { isRunning($0) && serves($0) }) ?? .safari
        // A preview can show the palette as it opens over a given browser: --browser chrome.
        if preview, let index = CommandLine.arguments.firstIndex(of: "--browser"), index + 1 < CommandLine.arguments.count,
           let browser = Browser(rawValue: CommandLine.arguments[index + 1]) {
            lastBrowser = browser
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let was = self.frontBrowser
            self.frontBrowser = self.servedBrowser(app)
            self.firefoxLink.noteFront(process: app.processIdentifier)
            if was != nil && self.frontBrowser != was { self.pauseFocus() }
            guard let browser = self.frontBrowser else { return }
            self.lastBrowser = browser
            if !self.preview && self.allowedBrowsers.contains(browser) { self.stores[browser]?.prewarm(); self.readActiveTab() }
            // Knowing beforehand whether Chrome has several profiles lists only the one in front from the start.
            if browser == .chrome && !self.preview {
                self.chromeProfiles.read { [weak self] state in if let state { self?.chromeProfileCount = state.profiles.count } }
            }
        }
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  Browser(bundleID: app.bundleIdentifier) != nil else { return }
            self?.startFocusObservers()
        }
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, !self.preview, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let browser = Browser(bundleID: app.bundleIdentifier) else { return }
            // A second copy that hands over to the running browser and exits, as Chrome started for a profile or
            // by a link opener does, is not the browser quitting.
            guard !NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID)
                .contains(where: { $0.processIdentifier != app.processIdentifier && !$0.isTerminated }) else { return }
            self.stores[browser]?.invalidate()
            if self.focusTracker.current?.browser == browser { self.pauseFocus() }
            self.focusObservers[browser]?.stop()
            self.focusHistory.forget(browser)
            self.snapshots[browser] = nil
            // New tabs go to a browser still open; with none open, to the one just quit.
            if self.lastBrowser == browser, let other = self.otherBrowser(than: browser) { self.lastBrowser = other }
            if self.panel.isVisible { self.loadTabs(force: true) }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .scrollWheel]) { [weak self] event in
            guard let self else { return event }
            guard event.type == .scrollWheel else { return self.handleKey(event) }
            // Over the results, their scroll view offers each event to the swipe itself.
            let point = self.results.convert(event.locationInWindow, from: nil)
            return event.window === self.panel && self.results.bounds.contains(point) ? event : self.handleScroll(event)
        }
        if preview, let index = CommandLine.arguments.firstIndex(of: "--appearance"), index + 1 < CommandLine.arguments.count {
            NSApp.appearance = NSAppearance(named: CommandLine.arguments[index + 1] == "light" ? .aqua : .darkAqua)
        }
        let snapshot = CommandLine.arguments.firstIndex(of: "--snapshot").flatMap {
            $0 + 1 < CommandLine.arguments.count ? URL(fileURLWithPath: CommandLine.arguments[$0 + 1]) : nil
        }
        if preview, CommandLine.arguments.contains("--settings") {
            openSettings(on: CommandLine.arguments.contains("--setup") ? .setup : nil)
            // --edit 1 opens the second place's look for editing.
            if let index = CommandLine.arguments.firstIndex(of: "--edit"), index + 1 < CommandLine.arguments.count,
               let place = Int(CommandLine.arguments[index + 1]), knownPlaces.indices.contains(place) {
                settingsModel.editing = knownPlaces[place].id
            }
            if let snapshot { renderSettingsSnapshot(to: snapshot) }
        } else if preview, let snapshot {
            renderSnapshot(to: snapshot)
        } else if preview, CommandLine.arguments.contains("--drag-guide") {
            showKeyboardGuide()
        } else if preview {
            showSearch(nil)
        } else {
            installTapIfAllowed()
            startFocusObservers()
            chromeLink.start()
            firefoxLink.onChange = { [weak self] in self?.extensionsChanged() }
            firefoxLink.onEvent = { [weak self] browser, event in self?.extensionChanged(event, in: browser) }
            firefoxLink.start()
            if let front = NSWorkspace.shared.frontmostApplication { firefoxLink.noteFront(process: front.processIdentifier) }
            refreshFirefoxHost()
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                self?.installTapIfAllowed()
                self?.startFocusObservers()
                self?.updateSetup()
            }
            cacheTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
                guard let self else { return }
                if self.stores.values.allSatisfy({ $0.snapshot == nil }) { self.clearResults() }
                if self.panel.isVisible && !self.acting && !self.loading && !self.listFrozen { self.loadTabs() }
                // Tabs change when one opens or navigates, which reading the tab on screen notices; this only keeps
                // a list at hand for the next Cmd+T.
                else if let browser = self.frontBrowser, self.allowedBrowsers.contains(browser) { self.stores[browser]?.prewarm(olderThan: 60) }
            }
            if eventTap == nil { showSetup(nil) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if eventTap == nil && !preview { showSetup(nil) } else { showSearch(nil) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        if let eventTap { CFMachPortInvalidate(eventTap) }
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        if let terminationObserver { NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver) }
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        focusObservers.values.forEach { $0.stop() }
        pauseFocus()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        permissionTimer?.invalidate()
        cacheTimer?.invalidate()
        if !preview {
            googleSuggestions.cancel()
            chromeLink.stop()
            firefoxLink.stop()
        }
        learning.flush()
    }

    private func buildMenu() {
        let main = NSMenu()
        let appMenu = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        main.addItem(appItem)
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit Tab Scout", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = edit
        main.addItem(editItem)
        for (name, selector, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        NSApp.mainMenu = main

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = symbol("rectangle.on.rectangle")
        statusItem.button?.toolTip = "Tab Scout"
        let menu = NSMenu()
        let search = menu.addItem(withTitle: "Search Tabs", action: #selector(showSearch(_:)), keyEquivalent: "")
        search.target = self
        menu.addItem(.separator())
        pauseItem = menu.addItem(withTitle: "Capture Cmd+T in Browsers", action: #selector(toggleCapture(_:)), keyEquivalent: "")
        pauseItem.target = self
        pauseItem.state = enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        rankingItem = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
        updateRankingItem()
        menu.addItem(withTitle: versionText, action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Quit Tab Scout", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        statusItem.menu = menu
    }

    private func installTapIfAllowed() {
        guard !preview, eventTap == nil, AXIsProcessTrusted() else { return }
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, pointer in
            guard let pointer else { return Unmanaged.passUnretained(event) }
            let owner = Unmanaged<AppDelegate>.fromOpaque(pointer).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = owner.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if type == .keyUp, code == 17, owner.capturedT {
                owner.capturedT = false
                return nil
            }
            guard type == .keyDown else { return Unmanaged.passUnretained(event) }
            let flags = event.flags
            if ShortcutDecision.shouldCapture(keyCode: code, command: flags.contains(.maskCommand), shift: flags.contains(.maskShift), control: flags.contains(.maskControl), option: flags.contains(.maskAlternate), browserActive: owner.frontBrowser != nil, enabled: owner.enabled) {
                owner.capturedT = true
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    DispatchQueue.main.async { owner.showSearch(nil) }
                }
                return nil
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        eventTap = tap
        tapSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// Follows tab switches as they happen, so recency and reading time stay exact between Cmd+T presses.
    private func startFocusObservers() {
        guard !preview, AXIsProcessTrusted() else { return }
        for (browser, observer) in focusObservers where !observer.isObserving {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID).first else { continue }
            if observer.start(processID: app.processIdentifier) && frontBrowser == browser { readActiveTab() }
        }
    }

    private func isRunning(_ browser: Browser) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID).isEmpty
    }

    /// Whether Tab Scout can list `browser`'s tabs: Safari's and Chrome's through their scripting, the others'
    /// once their copy of Tab Scout's extension is connected.
    private func serves(_ browser: Browser) -> Bool {
        !browser.usesExtension || connectedExtensions.contains(browser)
    }

    /// The browser `app` is, when Tab Scout serves it. In any other app, a browser without the extension included,
    /// Cmd+T is left alone.
    private func servedBrowser(_ app: NSRunningApplication?) -> Browser? {
        guard let browser = Browser(bundleID: app?.bundleIdentifier), serves(browser) else { return nil }
        return browser
    }

    /// A running browser Tab Scout serves other than `browser`, for when that one quits or loses its extension.
    private func otherBrowser(than browser: Browser) -> Browser? {
        Browser.allCases.first { $0 != browser && isRunning($0) && serves($0) }
    }

    /// The running browsers reached through the extension, each a place of its own in the palette.
    private var extensionPlaces: [Browser] {
        if preview { return lastBrowser.usesExtension ? [lastBrowser] : [] }
        return Browser.allCases.filter { $0.usesExtension && connectedExtensions.contains($0) && isRunning($0) }
    }

    /// An extension connected or left. Its browser's tabs are read at once, so the first Cmd+T there shows them,
    /// and a browser that lost its extension gets its own Cmd+T back.
    private func extensionsChanged() {
        let connected = firefoxLink.connectedBrowsers
        let gained = connected.subtracting(connectedExtensions)
        let lost = connectedExtensions.subtracting(connected)
        connectedExtensions = connected
        for browser in gained {
            UserDefaults.standard.set(true, forKey: Self.extensionAddedKey(browser))
            allowedBrowsers.insert(browser)
            stores[browser]?.prewarm()
            if browser == .zen { zenSpaces.noteMenu() }
        }
        for browser in lost {
            allowedBrowsers.remove(browser)
            stores[browser]?.invalidate()
            if focusTracker.current?.browser == browser { pauseFocus() }
            if lastBrowser == browser, !panel.isVisible, let other = otherBrowser(than: browser) { lastBrowser = other }
        }
        // The app in front may just have become a browser Tab Scout serves, or stopped being one.
        let front = servedBrowser(NSWorkspace.shared.frontmostApplication)
        if front != frontBrowser {
            if frontBrowser != nil { pauseFocus() }
            frontBrowser = front
            if let front, !panel.isVisible {
                lastBrowser = front
                readActiveTab()
            }
        }
        if let adding = addingExtension, gained.contains(adding) {
            // Back from the browser to show the step done.
            addingExtension = nil
            returnToSetup()
        } else {
            updateSetup()
        }
    }

    /// A browser's extension says its tab on screen or its tabs changed, which Safari and Chrome are watched for.
    private func extensionChanged(_ event: String, in browser: Browser) {
        if event == "focus", frontBrowser == browser { readActiveTab() }
        // In Zen another tab on screen can mean another space, with other tabs altogether; asking is cheap.
        if !panel.isVisible, allowedBrowsers.contains(browser) { stores[browser]?.prewarm(olderThan: event == "focus" ? 1 : 2) }
    }

    private static func extensionAddedKey(_ browser: Browser) -> String { "ExtensionAdded." + browser.rawValue }

    /// Whether Tab Scout's extension has connected from `browser` before, so it counts as added while the browser is closed.
    private func extensionAdded(_ browser: Browser) -> Bool {
        UserDefaults.standard.bool(forKey: Self.extensionAddedKey(browser))
    }

    /// Keeps the file that tells Firefox where Tab Scout's helper is pointing at this copy of the app, once it exists.
    private func refreshFirefoxHost() {
        guard FileManager.default.fileExists(atPath: FirefoxHostManifest.url.path),
              let helper = Bundle.main.url(forAuxiliaryExecutable: "TabScoutFirefoxHost") else { return }
        try? FirefoxHostManifest.install(helper: helper)
    }

    private func bridge(_ browser: Browser) -> BrowserBridge { bridges[browser]! }

    /// Hands `browser` one of its own pages, such as about:config, the way macOS hands it a link clicked in
    /// another app. Firefox and the browsers built on it let no extension open these pages; an address arriving
    /// this way they open in a new tab of the window in front, and they come forward. Never called on the main thread.
    private static func openOwnPage(_ address: String, in browser: Browser) throws -> Data {
        guard let page = URL(string: address) else { throw BridgeError.script("\(browser.name) cannot open \(address).") }
        let done = DispatchSemaphore(value: 0)
        var outcome: Result<Data, Error> = .failure(BridgeError.timeout)
        DispatchQueue.main.async {
            // The copy that is running, where the browser is installed more than once.
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID).first?.bundleURL
            guard let app = running ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) else {
                outcome = .failure(BridgeError.unavailable)
                done.signal()
                return
            }
            NSWorkspace.shared.open([page], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                outcome = error.map { .failure($0) } ?? .success(Data("ok".utf8))
                done.signal()
            }
        }
        // Past the wait, a late answer changes nothing.
        guard done.wait(timeout: .now() + 10) == .success else { throw BridgeError.timeout }
        return try outcome.get()
    }

    private func describe(_ error: Error, _ browser: Browser) -> String {
        (error as? BridgeError)?.message(for: browser) ?? error.localizedDescription
    }

    /// Reads the tab on screen, at most one read at a time with a pause after each, however busy the page title.
    private func readActiveTab() {
        guard !preview, let browser = frontBrowser, allowedBrowsers.contains(browser) else { return }
        if activeReadInFlight { activeReadAgain = true; return }
        activeReadInFlight = true
        bridge(browser).active { [weak self] result in
            guard let self else { return }
            if case .success(let tab) = result, self.frontBrowser == browser, let tab {
                self.observeFocus(tab)
                self.followFrontTab(tab)
                // A tab the list at hand does not have was opened or navigated, so the list is read again.
                if let listed = self.stores[browser]?.snapshot?.tabs,
                   !listed.contains(where: { $0.windowID == tab.windowID && $0.index == tab.index && $0.url == tab.url }) {
                    self.stores[browser]?.prewarm(olderThan: browser.usesExtension ? 1 : 15)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                self.activeReadInFlight = false
                if self.activeReadAgain { self.activeReadAgain = false; self.readActiveTab() }
            }
        }
    }

    /// Reading time counts only while the tab's browser is in front.
    private func observeFocus(_ tab: BrowserTab) {
        focusHistory.focus(tab)
        lastSeen[PageTextIndex.Key(tab)] = Date()
        if lastSeen.count > 500 { lastSeen = lastSeen.filter { $0.value > Date().addingTimeInterval(-7 * 86_400) } }
        // A busy page title reports the same tab over and over; once a minute is exact enough for `sweep`.
        let viewed = learning.state.sightings.entry(for: tab)?.lastViewed
        if !preview, TabSightings.key(tab) != nil, viewed.map({ Date().timeIntervalSince($0) > 60 }) ?? true {
            learning.update { $0.sightings.view(tab, at: Date()) }
        }
        if frontBrowser == tab.browser, let visit = focusTracker.observe(tab, at: Date()) { recordVisit(visit) }
        // A page looked at for a few seconds has loaded; reading only viewed pages never wakes sleeping tabs.
        guard pageTextEnabled, !preview, !tab.browser.usesExtension, !pageTextUnavailable.contains(tab.browser) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, let current = self.focusTracker.current,
                  current.windowID == tab.windowID, current.url == tab.url else { return }
            self.readPageText(current)
        }
    }

    /// Starts the clock of pages seen open for the first time and forgets closed ones, for `sweep`. An empty list
    /// may only mean the browser is closed, so it forgets nothing. Zen lists only the space in front; its saved
    /// session says which pages the other spaces still have open.
    private func noteOpen(_ tabs: [BrowserTab], in browser: Browser) {
        guard !preview, !tabs.isEmpty else { return }
        guard browser == .zen else { return note(tabs, in: browser, coverage: .all) }
        zenSpaces.savedPages { [weak self] saved in self?.note(tabs, in: .zen, coverage: .part(saved: saved)) }
    }

    private func note(_ tabs: [BrowserTab], in browser: Browser, coverage: TabSightings.Coverage) {
        var sightings = learning.state.sightings
        guard sightings.note(open: tabs, in: browser, at: Date(), coverage: coverage) else { return }
        learning.update { $0.sightings = sightings }
        // An open sweep panel may have been waiting for these records.
        if sweeping {
            sweepPanel.update(candidates: sweepCandidates(), now: Date())
            describeSweep()
        }
    }

    /// When a tab was last seen, for `sweep`; nil without any record of it. Reading time remembers pages from
    /// before tabs were noted.
    private func lastViewed(_ tab: BrowserTab) -> Date? {
        if preview { return previewSeen[tab] }
        let state = learning.state
        let read = HistoryIdentity.url(tab.url).flatMap { state.engagement.lastSeen(url: $0) }
        return state.sightings.lastSeen(tab, read: [read, lastSeen[PageTextIndex.Key(tab)]].compactMap { $0 }.max())
    }

    private func readPageText(_ tab: BrowserTab) {
        guard pageText.needsReading(tab, now: Date()), !pageTextQueue.contains(where: { PageTextIndex.Key($0) == PageTextIndex.Key(tab) }) else { return }
        pageTextQueue.append(tab)
        readNextPageText()
    }

    private func readNextPageText() {
        guard pageTextEnabled, !pageTextReading else { return }
        // A page queued again while its first read ran needs no second one.
        while let next = pageTextQueue.first, !pageText.needsReading(next, now: Date()) { pageTextQueue.removeFirst() }
        guard !pageTextQueue.isEmpty else { return }
        let tab = pageTextQueue.removeFirst()
        pageTextReading = true
        bridge(tab.browser).text(of: tab) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let text): if self.pageTextEnabled { self.pageText.store(text, for: tab, at: Date()) }
            // Chrome refuses page scripts until Allow JavaScript from Apple Events is on. Its pages are not asked
            // again until Search Page Text is turned on again.
            case .failure(let error): if tab.browser == .chrome && error as? BridgeError != .staleTab { self.pageTextUnavailable.insert(.chrome) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.pageTextReading = false
                self.readNextPageText()
            }
        }
    }

    private func pauseFocus() {
        if let visit = focusTracker.pause(at: Date()) { recordVisit(visit) }
    }

    private func recordVisit(_ visit: FocusVisit) {
        learning.update {
            $0.engagement.record(visit, now: Date())
            $0.habits.record(visit, calendar: .current)
        }
    }

    /// The palette's size, whatever it shows.
    private static let paletteSize = NSSize(width: 640, height: 420)

    private func buildPanel() {
        // A non-activating panel takes keyboard focus while Safari stays the active app. macOS refuses
        // activation requests from a menu-bar app launched in the background until the user has clicked it,
        // which left Cmd+T doing nothing after every launch.
        panel = SearchPanel(contentRect: NSRect(origin: .zero, size: Self.paletteSize),
                            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Tab Scout"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        panel.contentView = background
        // The palette never changes size. A label holds on to the width of its text more strongly than a window
        // holds on to its own size, so without this a text too long for its place, such as a footer naming a
        // long profile, made the window wider instead of being cut short, and the window then stayed that way.
        NSLayoutConstraint.activate([background.widthAnchor.constraint(equalToConstant: Self.paletteSize.width),
                                     background.heightAnchor.constraint(equalToConstant: Self.paletteSize.height)])
        profileAura = ProfileAuraView()
        profileAura.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(profileAura)
        let snow = SnowfallView()
        background.addSubview(snow)

        // A launcher-style bar: the system search field keeps its magnifier at 13 pt whatever its font,
        // so the symbol is drawn beside a plain field at the text's own size.
        let searchFont = NSFont.systemFont(ofSize: 22)
        let glass = NSImageView(image: symbol("magnifyingglass") ?? NSImage())
        glass.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: searchFont.pointSize, weight: .regular)
        glass.contentTintColor = .secondaryLabelColor
        glass.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(glass)
        searchGlyph = glass
        let hat = SantaHatView()
        background.addSubview(hat)
        searchField = NSTextField()
        searchField.placeholderString = "Search tabs or enter an address"
        searchField.font = searchFont
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.usesSingleLineMode = true
        searchField.cell?.isScrollable = true
        searchField.cell?.wraps = false
        searchField.setAccessibilityLabel("Search tabs or enter an address")
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(searchField)
        profilePill = ProfilePillView()
        profilePill.isHidden = true
        profilePill.onPress = { [weak self] in
            guard let self, self.profileSwipe.count > 1 else { return }
            self.moveProfile(to: (self.profileSwipe.target + 1) % self.profileSwipe.count)
        }
        profilePill.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(profilePill)
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(line)
        let drift = SnowDriftView()
        background.addSubview(drift)

        table = NSTableView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 44
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .regular
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(activateSelection(_:))
        table.allowsEmptySelection = false
        let scroll = ResultsScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        // Sideways scrolling switches profiles; the results never move that way.
        scroll.horizontalScrollElasticity = .none
        scroll.sideways = { [weak self] event in self?.handleScroll(event) == nil }
        scroll.documentView = table
        // Its layer fades the list from one profile's tabs to the next.
        scroll.wantsLayer = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(scroll)
        results = scroll
        sweepPanel = SweepPanelView()
        sweepPanel.isHidden = true
        sweepPanel.translatesAutoresizingMaskIntoConstraints = false
        sweepPanel.onChange = { [weak self] in self?.describeSweep() }
        sweepPanel.sideways = { [weak self] event in self?.handleScroll(event) == nil }
        sweepPanel.favicon = { [weak self] url in self?.preview == false ? self?.favicons.imageFor(url: url) : nil }
        sweepPanel.requestFavicon = { [weak self] url, done in
            guard let self, !self.preview else { return }
            self.favicons.request(url: url, completion: done)
        }
        background.addSubview(sweepPanel)
        historyPanel = HistoryPanelView()
        historyPanel.isHidden = true
        historyPanel.translatesAutoresizingMaskIntoConstraints = false
        historyPanel.onChange = { [weak self] in self?.describeHistory() }
        historyPanel.onOpen = { [weak self] in self?.activate(forceNew: false) }
        historyPanel.isOpen = { [weak self] url in self?.openTabs.tab(for: url) != nil }
        historyPanel.favicon = { [weak self] url in self?.preview == false ? self?.favicons.imageFor(url: url) : nil }
        historyPanel.requestFavicon = { [weak self] url, done in
            guard let self, !self.preview else { return }
            self.favicons.request(url: url, completion: done)
        }
        background.addSubview(historyPanel)

        emptyLabel = NSTextField(wrappingLabelWithString: "")
        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(emptyLabel)
        footer = NSTextField(labelWithString: "")
        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail
        // Cut short where it does not fit, beside the dots of the places or the buttons.
        footer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        footer.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(footer)
        retryButton = iconButton("arrow.clockwise", tip: "Refresh tabs", action: #selector(refresh(_:)))
        let settings = iconButton("gearshape", tip: "Settings", action: #selector(showSettings(_:)))
        background.addSubview(retryButton)
        background.addSubview(settings)
        profileDots = ProfileDotsView()
        profileDots.isHidden = true
        profileDots.onSelect = { [weak self] index in self?.moveProfile(to: index) }
        profileDots.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(profileDots)
        footerBeforeDots = footer.trailingAnchor.constraint(lessThanOrEqualTo: profileDots.leadingAnchor, constant: -12)
        let lights = FairyLightsView()
        background.addSubview(lights)
        ornaments = [snow, hat, drift, lights]
        for ornament in ornaments {
            ornament.translatesAutoresizingMaskIntoConstraints = false
            ornament.isHidden = !christmas
        }
        NSLayoutConstraint.activate([
            snow.topAnchor.constraint(equalTo: background.topAnchor),
            snow.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            snow.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            snow.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            lights.topAnchor.constraint(equalTo: background.topAnchor),
            lights.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            lights.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            lights.heightAnchor.constraint(equalToConstant: FairyLightsView.height),
            // The hat sits on the top left of the magnifier's lens.
            hat.centerXAnchor.constraint(equalTo: glass.centerXAnchor, constant: -2),
            hat.centerYAnchor.constraint(equalTo: glass.centerYAnchor, constant: -10),
            drift.bottomAnchor.constraint(equalTo: line.topAnchor, constant: 0.5),
            drift.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 10),
            drift.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -10),
            drift.heightAnchor.constraint(equalToConstant: SnowDriftView.height),
            profileAura.topAnchor.constraint(equalTo: background.topAnchor),
            profileAura.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            profileAura.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            profileAura.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            profilePill.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -14),
            profilePill.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            profileDots.centerXAnchor.constraint(equalTo: background.centerXAnchor),
            profileDots.centerYAnchor.constraint(equalTo: retryButton.centerYAnchor),
            // The magnifier and typed text line up with the result icons and titles below.
            glass.centerXAnchor.constraint(equalTo: background.leadingAnchor, constant: 36),
            glass.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            searchField.topAnchor.constraint(equalTo: background.topAnchor, constant: 16),
            searchField.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 56),
            searchField.trailingAnchor.constraint(equalTo: profilePill.leadingAnchor, constant: -10),
            line.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 14),
            line.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 2),
            scroll.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -2),
            scroll.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -32),
            sweepPanel.topAnchor.constraint(equalTo: scroll.topAnchor),
            sweepPanel.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            sweepPanel.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            sweepPanel.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            historyPanel.topAnchor.constraint(equalTo: scroll.topAnchor),
            historyPanel.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            historyPanel.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            historyPanel.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -60),
            footer.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            footer.centerYAnchor.constraint(equalTo: retryButton.centerYAnchor),
            footer.trailingAnchor.constraint(lessThanOrEqualTo: retryButton.leadingAnchor, constant: -12),
            settings.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -10),
            settings.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -5),
            retryButton.trailingAnchor.constraint(equalTo: settings.leadingAnchor, constant: -2),
            retryButton.bottomAnchor.constraint(equalTo: settings.bottomAnchor)
        ])
    }

    private func iconButton(_ name: String, tip: String, action: Selector) -> NSButton {
        let button = NSButton(image: symbol(name) ?? NSImage(), target: self, action: action)
        button.isBordered = false
        button.toolTip = tip
        button.setAccessibilityLabel(tip)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 24), button.heightAnchor.constraint(equalToConstant: 24)])
        return button
    }

    @objc func showSearch(_ sender: Any?) {
        // The palette hides as soon as Enter is pressed; reopening during that action shows its progress.
        if acting { panel.makeKeyAndOrderFront(nil); return }
        if panel.isVisible { dismiss(restoreFocus: true); return }
        let opened = DispatchTime.now()
        returnApp = NSWorkspace.shared.frontmostApplication
        syncFrontBrowser(returnApp)
        searchField.stringValue = ""
        notice = nil
        carrying = false
        remoteSuggestions = []
        let mouse = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let fallback = screens.first(where: { $0.frame.contains(mouse) }) ?? screens.first
        let browserFrame = screens.first.flatMap { preview ? nil : BrowserWindowFrame.current(bundleID: lastBrowser.bundleID, primaryScreenTop: $0.frame.maxY) }
        if let origin = PanelPlacement.origin(panelSize: panel.frame.size, browserFrame: browserFrame,
                                              screens: screens.map { .init(frame: $0.frame, visibleFrame: $0.visibleFrame) },
                                              fallbackScreen: fallback.map { .init(frame: $0.frame, visibleFrame: $0.visibleFrame) }) {
            panel.setFrameOrigin(origin)
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
        keepPanelUntil = nil
        listFrozen = false
        activeOverride = nil
        // Cached tabs appear at once; the forced read catches tab switches made in the browser since the last one.
        loadTabs(force: true)
        loadProfiles()
        reloadHistory()
        DispatchQueue.main.async { Timing.log("open", since: opened) }
    }

    /// Puts the palette over the browser in front, even when its activation has not been reported yet. Opened from
    /// the menu bar while the browser last used is closed, it goes to one still open.
    private func syncFrontBrowser(_ front: NSRunningApplication?) {
        guard !preview else { return }
        if let front { firefoxLink.noteFront(process: front.processIdentifier) }
        if let browser = servedBrowser(front) {
            if frontBrowser != nil && frontBrowser != browser { pauseFocus() }
            frontBrowser = browser
            lastBrowser = browser
        } else if !isRunning(lastBrowser) || !serves(lastBrowser), let other = otherBrowser(than: lastBrowser) {
            lastBrowser = other
        }
        PaletteLog.note("open over \(lastBrowser.rawValue), front app \(front?.bundleIdentifier ?? "none")")
    }

    @objc private func refresh(_ sender: Any?) {
        guard !acting else { return }
        listFrozen = false
        activeOverride = nil
        loadTabs(force: true)
    }

    /// Draws the preview palette into a PNG from an invisible window, so the layout can be checked
    /// without taking keyboard focus from the person at the Mac.
    private func renderSnapshot(to url: URL) {
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        loadProfiles()
        loadTabs()
        // --query shows typed results; a moment of run loop lets the preview's "?" answer arrive.
        if let index = CommandLine.arguments.firstIndex(of: "--query"), index + 1 < CommandLine.arguments.count {
            searchField.stringValue = CommandLine.arguments[index + 1]
            controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            RunLoop.main.run(until: Date().addingTimeInterval(1))
        }
        // --open presses Enter on the command typed, and --keys "left,left,down,space" then uses the panel it opened:
        // the sweep panel, or the history panel, where "day", "tab" and "profile" go to the day before, the next browser
        // and, as Option+Tab does, the next profile.
        // --type "swift" then types into the history panel's search, and --scroll 600 scrolls its list that many points
        // as fingers would.
        if CommandLine.arguments.contains("--open") {
            activate(forceNew: false)
            if browsingHistory, let index = CommandLine.arguments.firstIndex(of: "--type"), index + 1 < CommandLine.arguments.count {
                searchField.stringValue = CommandLine.arguments[index + 1]
                controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            }
            let codes: [String: UInt16] = ["left": 123, "right": 124, "down": 125, "up": 126, "space": 49, "return": 36, "escape": 53,
                                           "tab": 48, "day": 121]
            if let index = CommandLine.arguments.firstIndex(of: "--keys"), index + 1 < CommandLine.arguments.count {
                for key in CommandLine.arguments[index + 1].split(separator: ",") {
                    if key == "profile", browsingHistory { _ = handleHistoryKey(48, flags: .option) }
                    guard let code = codes[String(key)] else { continue }
                    _ = browsingHistory ? handleHistoryKey(code, flags: []) : handleSweepKey(code, flags: [])
                }
            }
            if browsingHistory, let index = CommandLine.arguments.firstIndex(of: "--scroll"), index + 1 < CommandLine.arguments.count,
               let distance = Double(CommandLine.arguments[index + 1]) {
                historyPanel.scrollAsPerson(by: CGFloat(distance))
            }
            performPreviewDrags(in: panel)
            sweepPanel.settle()
            historyPanel.settle()
        }
        guard let view = panel.contentView else { return NSApp.terminate(nil) }
        view.layoutSubtreeIfNeeded()
        table.layoutSubtreeIfNeeded()
        // --profile-position 0.4 draws the palette partway through a swipe to the next profile.
        if let index = CommandLine.arguments.firstIndex(of: "--profile-position"), index + 1 < CommandLine.arguments.count,
           let position = Double(CommandLine.arguments[index + 1]) {
            applyProfilePosition(position)
        }
        // --live saves the palette as it is on screen instead: the real glass, and whatever is moving where it has
        // moved to. The palette shows for a moment, without taking the keyboard.
        if CommandLine.arguments.contains("--live") {
            panel.alphaValue = 1
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            capture(panel, to: url)
            return NSApp.terminate(nil)
        }
        view.displayIfNeeded()
        var image = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        if profileState == nil, !christmas, let image {
            view.cacheDisplay(in: view.bounds, to: image)
        } else {
            // Drawing views alone leaves out the profile's colors and the Christmas theme, which are layers. The glass cannot be drawn
            // offscreen, so plain gray stands in for it under the layers of everything on it.
            let dark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            image = ProfileArt.render(view.bounds.size, scale: panel.backingScaleFactor) { context in
                context.setFillColor(NSColor(white: dark ? 0.2 : 0.93, alpha: 1).cgColor)
                context.fill(view.bounds)
                for subview in view.subviews where !subview.isHidden {
                    context.saveGState()
                    context.translateBy(x: subview.frame.minX, y: subview.frame.minY)
                    // The profile's colors are layers, which render directly; text on the glass is vibrant, which only
                    // drawing shows.
                    if subview === profileAura || subview === profilePill || subview is ChristmasOrnament {
                        subview.layer?.render(in: context)
                    } else if let drawn = subview.bitmapImageRepForCachingDisplay(in: subview.bounds) {
                        subview.cacheDisplay(in: subview.bounds, to: drawn)
                        drawn.cgImage.map { context.draw($0, in: CGRect(origin: .zero, size: subview.bounds.size)) }
                    }
                    context.restoreGState()
                }
            }.map(NSBitmapImageRep.init(cgImage:))
        }
        try? image?.representation(using: .png, properties: [:])?.write(to: url)
        NSApp.terminate(nil)
    }

    /// Saves a picture of the settings window, for looking at a page from a program that may not capture the screen:
    /// a program's own windows are always its to capture. SwiftUI's pages cannot be drawn offscreen.
    private func renderSettingsSnapshot(to url: URL) {
        guard let window = settingsWindow else { return NSApp.terminate(nil) }
        // SwiftUI lays the page out over a few turns of the run loop.
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        performPreviewDrags(in: window)
        capture(window, to: url)
        NSApp.terminate(nil)
    }

    /// Saves a picture of one of Tab Scout's own windows as it is on screen.
    private func capture(_ window: NSWindow, to url: URL) {
        // CGWindowListCreateImage, which newer SDKs no longer declare: this window alone, at full resolution.
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
           let image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0 | 1 << 3)?.takeRetainedValue() {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
        }
    }

    /// --drag "480,683>560,620;347,748" presses the mouse at each first point, drags to the second when there is one
    /// and lets go, so a picture can show a page after it was used. Points count from the window's top left.
    private func performPreviewDrags(in window: NSWindow) {
        guard let index = CommandLine.arguments.firstIndex(of: "--drag"), index + 1 < CommandLine.arguments.count else { return }
        let pump = { (seconds: TimeInterval) in
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
            }
        }
        for gesture in CommandLine.arguments[index + 1].split(separator: ";") {
            let points = gesture.split(separator: ">").compactMap { text -> NSPoint? in
                let parts = text.split(separator: ",").compactMap { Double($0) }
                return parts.count == 2 ? NSPoint(x: parts[0], y: Double(window.frame.height) - parts[1]) : nil
            }
            guard let start = points.first, let end = points.last else { continue }
            var steps: [(NSEvent.EventType, NSPoint)] = [(.leftMouseDown, start)]
            if end != start {
                steps += (1...8).map { step in
                    (.leftMouseDragged, NSPoint(x: start.x + (end.x - start.x) * CGFloat(step) / 8, y: start.y + (end.y - start.y) * CGFloat(step) / 8))
                }
            }
            steps.append((.leftMouseUp, end))
            // All are queued before any is handled: a control that follows the mouse itself then finds the rest.
            for (type, point) in steps {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                  pressure: type == .leftMouseUp ? 0 : 1) {
                    NSApp.postEvent(event, atStart: false)
                }
            }
            pump(0.5)
        }
    }

    private func loadTabs(force: Bool = false) {
        requestID += 1
        let token = requestID
        if !ready {
            clearResults()
            footer.stringValue = "Loading tabs..."
        }
        emptyLabel.stringValue = ""
        retryButton.isEnabled = false
        if preview {
            let safari = [
                BrowserTab(windowID: 1, index: 1, title: "GitHub - Projects", url: "https://github.com/"),
                BrowserTab(windowID: 1, index: 2, title: "Apple Developer Documentation", url: "https://developer.apple.com/documentation/"),
                BrowserTab(windowID: 2, index: 1, title: "Wikipedia", url: "https://en.wikipedia.org/")
            ]
            let chrome = [BrowserTab(browser: .chrome, windowID: 5, index: 1, title: "Swift Forums", url: "https://forums.swift.org/")]
            // --sweep fills the preview with tabs last seen from minutes to months ago, for the sweep panel.
            if CommandLine.arguments.contains("--sweep") {
                let aged: [(String, String, Double)] = [
                    ("GitHub - Projects", "https://github.com/", 0), ("Inbox (3) - Gmail", "https://mail.google.com/mail/u/0/", 0.3),
                    ("Linear - Sprint 42", "https://linear.app/team/cycle/42", 5), ("Apple Developer Documentation", "https://developer.apple.com/documentation/", 20),
                    ("r/MacOS", "https://www.reddit.com/r/MacOS/", 30), ("ACT-142 Checkout flow - Jira", "https://acme.atlassian.net/browse/ACT-142", 70),
                    ("Hacker News", "https://news.ycombinator.com/", 110), ("Onboarding v3 - Figma", "https://www.figma.com/file/onboarding", 200),
                    ("Q3 planning - Notion", "https://www.notion.so/q3-planning", 290), ("NSTableView row height - Stack Overflow", "https://stackoverflow.com/questions/1", 390),
                    ("Typed throws - Swift Forums", "https://forums.swift.org/t/typed-throws", 410), ("WWDC Session 10087 - YouTube", "https://www.youtube.com/watch?v=10087", 560),
                    ("Offsite agenda - Google Docs", "https://docs.google.com/document/d/offsite", 820), ("Wikipedia", "https://en.wikipedia.org/", 830),
                    ("USB-C hub - Amazon.com", "https://www.amazon.com/dp/hub", 1700), ("Lisbon apartments - Booking.com", "https://www.booking.com/lisbon", 2900),
                    ("On writing well - Medium", "https://medium.com/on-writing-well", 4800)
                ]
                let tabs = aged.enumerated().map { BrowserTab(windowID: $0.offset < 12 ? 1 : 2, index: $0.offset < 12 ? $0.offset + 1 : $0.offset - 11,
                                                              title: $0.element.0, url: $0.element.1) }
                previewSeen = Dictionary(uniqueKeysWithValues: zip(tabs, aged.map { Date().addingTimeInterval(-$0.2 * 3600) }))
                focusHistory.focus(tabs[1])
                focusHistory.focus(tabs[0])
                waiting = [.safari]
                loading = true
                didLoad(.safari, .success(TabSnapshot(tabs: tabs, active: tabs[0], index: TabSearchIndex(tabs), fetchedAt: Date(), revision: 0)), token: token)
                return
            }
            // --browser firefox or zen shows the palette over that browser, with tabs of its own.
            let other = lastBrowser.usesExtension ? [
                BrowserTab(browser: lastBrowser, windowID: 3, index: 1, title: "MDN Web Docs", url: "https://developer.mozilla.org/"),
                BrowserTab(browser: lastBrowser, windowID: 3, index: 2, title: "Hacker News", url: "https://news.ycombinator.com/")
            ] : []
            focusHistory.focus(safari[1])
            focusHistory.focus(safari[0])
            waiting = other.isEmpty ? [.safari, .chrome] : [.safari, .chrome, lastBrowser]
            loading = true
            for (browser, samples) in [(Browser.safari, safari), (.chrome, chrome), (lastBrowser, other)] where !samples.isEmpty {
                didLoad(browser, .success(TabSnapshot(tabs: samples, active: samples[0], index: TabSearchIndex(samples),
                                                      fetchedAt: Date(), revision: 0)), token: token)
            }
            return
        }
        // Chrome is asked only while it runs; Safari's script answers at once when Safari is closed. A browser
        // reached through the extension is asked once that is connected, or when the palette opened over it.
        let browsers = Browser.allCases.filter { $0 == .safari || (isRunning($0) && (serves($0) || $0 == lastBrowser)) }
        snapshots = snapshots.filter { browsers.contains($0.key) }
        browserErrors = browserErrors.filter { browsers.contains($0.key) }
        waiting = Set(browsers)
        loading = true
        for browser in browsers {
            stores[browser]?.load(force: force) { [weak self] result in self?.didLoad(browser, result, token: token) }
        }
    }

    /// A browser asked for tabs that has not answered once, so its tabs are missing rather than stale.
    private var awaitingAnyTabs: Bool { waiting.contains { snapshots[$0] == nil } }

    /// Whether the place the palette is in still waits for its tabs. Another browser's tabs are not listed here,
    /// so Enter does not wait for them.
    private var awaitingTabs: Bool { waiting.contains(lastBrowser) && snapshots[lastBrowser] == nil }

    private func didLoad(_ browser: Browser, _ result: Result<TabSnapshot, Error>, token: Int) {
        guard token == requestID, panel.isVisible else { return }
        waiting.remove(browser)
        loading = !waiting.isEmpty
        switch result {
        case .success(let snapshot):
            snapshots[browser] = snapshot
            browserErrors[browser] = nil
            // Safari's script answers without asking Safari when it is closed, which proves nothing about access.
            if !snapshot.tabs.isEmpty || isRunning(browser) {
                allowedBrowsers.insert(browser)
                deniedBrowsers.remove(browser)
            }
        case .failure(let error):
            // Tabs already shown from the cache stay; a refused browser's tabs go.
            browserErrors[browser] = error
            if case BridgeError.permission = error {
                allowedBrowsers.remove(browser)
                deniedBrowsers.insert(browser)
                snapshots[browser] = nil
            } else if case BridgeError.extensionMissing = error {
                allowedBrowsers.remove(browser)
                snapshots[browser] = nil
            }
        }
        retryButton.isEnabled = true
        guard !snapshots.isEmpty else {
            // Nothing to show: wait for the other browsers, then explain the failure.
            if loading { return }
            pendingActivation = nil
            let failure = browserErrors[lastBrowser].map { (lastBrowser, $0) } ?? browserErrors.first.map { ($0.key, $0.value) }
            clearResults()
            footer.stringValue = "\(failure?.0.name ?? "Browser") access unavailable"
            footer.toolTip = failure.map { describe($0.1, $0.0) }
            emptyLabel.stringValue = footer.toolTip ?? ""
            updateSetup()
            return
        }
        show(CombinedTabs(snapshots, front: lastBrowser))
        if !awaitingTabs, let forceNew = pendingActivation {
            pendingActivation = nil
            activate(forceNew: forceNew)
        }
    }

    /// Lists the merged tabs, again each time another browser's tabs arrive.
    /// `newContext` starts the selection over, as after a profile switch.
    private func show(_ combined: CombinedTabs, newContext: Bool = false) {
        let hadResults = ready && !newContext
        let active = activeOverride ?? combined.active
        let listed = profileTabs(combined.tabs, active: active)
        tabs = listed
        searchIndex = listed.count == combined.tabs.count ? combined.index : TabSearchIndex(listed)
        openTabs = OpenTabLookup(listed)
        activeTab = active
        previousTab = focusHistory.previous(active: active, in: listed)
        focusOrder = focusHistory.order(in: listed)
        let now = Date()
        tabDwell = Dictionary(listed.compactMap { tab -> (BrowserTab, Double)? in
            guard let url = HistoryIdentity.url(tab.url) else { return nil }
            let strength = learning.state.engagement.strength(url: url, now: now)
            return strength > 0 ? (tab, strength) : nil
        }, uniquingKeysWith: max)
        relatedTabs = RelatedTabs.relations(to: active, in: listed)
        // Until every browser has answered, the text of a missing browser's pages is kept; so is the text of tabs
        // another profile lists.
        if !awaitingAnyTabs { pageText.retain(combined.tabs) }
        let habits = learning.state.habits
        let from = active.flatMap { Habits.site($0.url) }
        tabTransition = [:]
        tabTimeOfDay = [:]
        for tab in listed {
            guard let site = Habits.site(tab.url) else { continue }
            if let from { tabTransition[tab] = habits.transition(from: from, to: site, now: now) }
            tabTimeOfDay[tab] = habits.timeOfDay(site: site, at: now, calendar: .current, now: now)
        }
        windowNumbers = [:]
        for tab in tabs where windowNumbers[tab.browser]?[tab.windowID] == nil {
            windowNumbers[tab.browser, default: [:]][tab.windowID] = (windowNumbers[tab.browser]?.count ?? 0) + 1
        }
        ready = true
        updateRows(preserveSelection: hadResults)
        updateSetup()
    }

    func controlTextDidChange(_ obj: Notification) {
        // While history is open, typing searches it and nothing else.
        if browsingHistory {
            notice = nil
            historyPanel.query = searchField.stringValue
            return describeHistory()
        }
        if sweeping { closeSweep() }
        pendingActivation = nil
        notice = nil
        remoteSuggestions = []
        requestAssistant()
        if ready { updateRows() }
        requestSuggestions()
    }

    /// Asks the on-device model about a "?" request once typing pauses.
    private func requestAssistant() {
        guard let question = AssistantPrompt.question(in: searchField.stringValue) else { return resetAssistant() }
        guard question != assistantQuestion else { return }
        resetAssistant()
        assistantQuestion = question
        guard question.count >= 3 else { return }
        guard preview || TabAssistant.isAvailable else {
            assistantStatus = "Apple Intelligence is not available on this Mac"
            return
        }
        assistantStatus = "Asking Apple Intelligence..."
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.assistantQuestion == question else { return }
            if self.preview {
                self.assistantPicks = Array(self.tabs.filter { $0 != self.activeTab }.prefix(1))
                self.assistantStatus = "Picked by Apple Intelligence"
                return self.updateRows(preserveSelection: true)
            }
            let prompt = AssistantPrompt.prompt(question: question, tabs: self.tabs, recent: self.focusOrder, active: self.activeTab,
                                                lastSeen: { self.lastSeen[PageTextIndex.Key($0)] }, now: Date())
            let started = DispatchTime.now()
            self.assistant.pick(prompt) { [weak self] result in
                guard let self, self.assistantQuestion == question, self.panel.isVisible else { return }
                Timing.log("assistant", since: started)
                switch result {
                case .success(let picks):
                    self.assistantPicks = picks
                    self.assistantStatus = picks.isEmpty ? "Apple Intelligence found no matching tab" : "Picked by Apple Intelligence"
                case .failure:
                    self.assistantStatus = "Apple Intelligence could not answer"
                }
                if self.ready { self.updateRows(preserveSelection: true) }
            }
        }
        assistantWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func resetAssistant() {
        assistantWork?.cancel()
        assistantWork = nil
        assistant.cancel()
        assistantQuestion = nil
        assistantPicks = []
        assistantStatus = nil
    }

    private func requestSuggestions() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // Requests for the on-device model are personal, and commands and addresses of the browser's own pages are
        // not searches; none of them is sent to Google.
        guard AssistantPrompt.question(in: query) == nil, PaletteCommand.query(in: query) == nil,
              !lastBrowser.ownsAddress(query) else {
            googleSuggestions.cancel()
            return
        }
        if preview {
            remoteSuggestions = ["swift programming", "swift documentation", "swift concurrency"].filter {
                !query.isEmpty && $0.hasPrefix(query.lowercased())
            }
            if ready { updateRows(preserveSelection: true) }
            return
        }
        guard googleEnabled, panel.isVisible else { googleSuggestions.cancel(); return }
        googleSuggestions.suggestions(for: query) { [weak self] response in
            guard let self, self.googleEnabled, self.panel.isVisible,
                  self.searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == response.query else { return }
            self.remoteSuggestions = response.suggestions
            if self.ready { self.updateRows(preserveSelection: true) }
        }
    }

    private func reloadHistory() {
        historyRequestID += 1
        let token = historyRequestID
        if preview {
            let now = Date()
            historyIndex = HistorySearchIndex(HistorySnapshot(visits: [
                HistoryVisit(url: "https://www.swift.org/documentation/", title: "Swift Documentation", lastVisited: now.addingTimeInterval(-3_600), visitCount: 12)
            ], searches: [PastSearch(query: "swift concurrency", lastUsed: now.addingTimeInterval(-120), useCount: 3)]))
            return
        }
        historyStore.load(includeBrowsers: safariHistoryEnabled) { [weak self] result in
            guard let self, token == self.historyRequestID else { return }
            self.historyLoaded = true
            if case .failure(let error) = result { self.historyError = error } else { self.historyError = nil }
            let snapshot = (try? result.get()) ?? self.historyStore.snapshot
            // Indexing a large Safari history takes about 0.1 s, so an unchanged history keeps its index.
            guard snapshot != self.indexedHistory else { self.updateSetup(); return }
            let started = DispatchTime.now()
            self.historyQueue.async {
                let index = HistorySearchIndex(snapshot)
                DispatchQueue.main.async {
                    guard token == self.historyRequestID else { return }
                    Timing.log("history index", since: started)
                    self.historyIndex = index
                    self.indexedHistory = snapshot
                    self.updateSetup()
                    if self.ready && self.panel.isVisible { self.updateRows(preserveSelection: true) }
                }
            }
        }
    }

    private func updateRows(preserveSelection: Bool = false) {
        // The history panel has the palette to itself; tabs are listed again when it closes.
        if browsingHistory { return describeHistory() }
        // A selection still on the top row follows the top row, so Enter keeps meaning the default result.
        // While Shift is held, the new tab listed first is selected.
        let navigated = rows.indices.contains(table.selectedRow) && table.selectedRow != ResultNavigation.first(in: rows)
        let selected = preserveSelection && navigated && !newTabFirst ? rows[table.selectedRow] : nil
        let typed = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let command = PaletteCommand.query(in: typed) { return showCommands(matching: command, keeping: selected) }
        // A "?" request is also matched as ordinary text while the on-device model answers.
        let question = AssistantPrompt.question(in: typed)
        let query = question ?? typed
        let matches = searchIndex.matches(query: query)
        let now = Date()
        let similar = SemanticSearch.matches(query, in: searchIndex, textMatches: matches.count) { self.wordNeighbors($0) }
        similarWords = Dictionary(similar.map { ($0.tab, $0.word) }, uniquingKeysWith: { first, _ in first })
        let mentioned = pageTextEnabled ? pageText.matches(query, in: tabs) : [:]
        mentions = mentioned.mapValues(\.snippet)
        var context = RankingContext(focusOrder: focusOrder, affinity: learning.state.affinity.strengths(for: query, now: now),
                                     dwell: tabDwell, related: relatedTabs.mapValues(\.strength),
                                     transition: tabTransition, timeOfDay: tabTimeOfDay,
                                     semantic: Dictionary(similar.map { ($0.tab, $0.strength) }, uniquingKeysWith: max),
                                     content: mentioned.mapValues(\.strength),
                                     assistant: question != nil && question == assistantQuestion
                                        ? Dictionary(assistantPicks.enumerated().map { ($1, 1 - 0.1 * Double($0)) }, uniquingKeysWith: max) : [:])
        context.weights = learning.state.ranking.weights
        let results = SearchResultBuilder.build(query: query, matches: matches, allTabs: tabs, history: historyIndex,
                                                suggestions: remoteSuggestions, now: now, openTabs: openTabs,
                                                previousTab: previousTab, activeTab: activeTab, context: context,
                                                browser: lastBrowser)
        rows = newTabFirst ? SearchRow.newTabFirst(NewTabDestination.from(query, in: lastBrowser), in: results.rows) : results.rows
        shownFeatures = results.features
        table.reloadData()
        if let row = selected.flatMap({ SearchRow.retainedSelection(of: $0, in: rows) }) ?? ResultNavigation.first(in: rows) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        emptyLabel.stringValue = ""
        let windows = windowNumbers.values.reduce(0) { $0 + $1.count }
        let tabCount = "\(tabs.count) \(tabs.count == 1 ? "tab" : "tabs")"
        let windowCount = "\(windows) \(windows == 1 ? "window" : "windows")"
        let localCount = rows.filter { row in
            switch row { case .previousTab, .tab, .page, .history, .recentSearch: return true; default: return false }
        }.count
        let suggestionCount = rows.filter { if case .suggestion = $0 { return true }; return false }.count
        footer.stringValue = query.isEmpty ? "\(tabCount) in \(windowCount)" : "\(localCount) local \(localCount == 1 ? "result" : "results")" + (suggestionCount > 0 ? " | \(suggestionCount) Google suggestions" : "")
        // A browser that could not be read is named, so its missing tabs are explained.
        let failed = Browser.allCases.filter { browserErrors[$0] != nil }
        if !failed.isEmpty { footer.stringValue += " | " + failed.map(\.name).joined(separator: ", ") + " unavailable" }
        // Without Tab Scout's extension, Chrome cannot say which profile a window belongs to.
        if profilesUnseparated { footer.stringValue += " | Every profile's tabs" }
        if question != nil { footer.stringValue = assistantStatus ?? "Type a request for Apple Intelligence" }
        let problems = [preview ? nil : historyStore.localStorageError?.localizedDescription,
                        profilesUnseparated ? "Add Tab Scout's Chrome extension to each profile to list only the tabs of the profile in front." : nil]
            + failed.map { browser in browserErrors[browser].map { describe($0, browser) } }
        footer.toolTip = problems.compactMap { $0 }.isEmpty ? nil : problems.compactMap { $0 }.joined(separator: "\n")
        if let notice { footer.stringValue = notice }
    }

    /// Lists the commands of the browser the palette opened over instead of tabs and pages.
    private func showCommands(matching text: String, keeping selected: SearchRow?) {
        // The sweep panel follows the tabs, as after a switch to another place or a tab closed in the browser.
        if sweeping {
            sweepPanel.place = placeName
            sweepPanel.update(candidates: sweepCandidates(), now: Date())
            describeSweep()
            return
        }
        rows = PaletteCommand.choices(text, context: commandContext()).map(SearchRow.command)
        // Text that can only mean `history` sets off the reading its panel will list.
        if !text.isEmpty, case .command(let choice)? = rows.first, choice.command == .history { warmTimeline() }
        // The sweep row counts tabs that are not pinned; which those are is read once the row shows.
        let browser = lastBrowser
        if rows.contains(where: { if case .command(let choice) = $0 { return choice.command == .sweep }; return false }),
           !readingPinned.contains(browser), Date().timeIntervalSince(pinnedTabs[browser]?.read ?? .distantPast) > 20 {
            readPinned { [weak self] in
                guard let self, self.lastBrowser == browser, !self.sweeping, self.ready,
                      PaletteCommand.query(in: self.searchField.stringValue) != nil else { return }
                self.updateRows(preserveSelection: true)
            }
        }
        shownFeatures = [:]
        table.reloadData()
        // A row keeps the selection while its count changes, as after tabs were closed.
        let kept = selected.flatMap { previous -> Int? in
            guard case .command(let old) = previous else { return nil }
            return rows.firstIndex {
                if case .command(let choice) = $0 { return choice.command == old.command && choice.option == old.option }
                return false
            }
        }
        if let row = kept ?? ResultNavigation.first(in: rows) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        emptyLabel.stringValue = rows.isEmpty ? "No matching command" : ""
        footer.stringValue = notice ?? "Commands for \(lastBrowser.name)"
        footer.toolTip = nil
    }

    /// What the commands would act on now: the places a tab can move to and how much there is to tidy.
    private func commandContext() -> CommandContext {
        var context = CommandContext(browser: lastBrowser)
        context.places = otherPlaces.map { CommandPlace(id: $0.profile.id, name: $0.profile.name) }
        context.duplicates = TabTidy.duplicates(in: tabs, active: activeTab, recent: focusOrder).count
        let now = Date()
        context.sweepHours = sweepHours
        let sweepable = sweepableTabs
        context.stale = { [activeTab] hours in
            TabTidy.stale(in: sweepable, active: activeTab, hours: hours, now: now, lastSeen: { self.lastViewed($0) }).count
        }
        context.undoable = closedBatches.last?.count ?? 0
        context.historyOn = safariHistoryEnabled || preview
        return context
    }

    /// The places other than the one the palette is in, the next one first, as Tab goes through them.
    private var otherPlaces: [(index: Int, profile: BrowserProfile)] {
        guard let state = profileState, state.profiles.count > 1 else { return [] }
        return (1..<state.profiles.count).map { (spaceIndex + $0) % state.profiles.count }.map { ($0, state.profiles[$0]) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        rows.indices.contains(row) && rows[row].isSelectable
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        rows.indices.contains(row) && !rows[row].isSelectable ? SectionHeaderCell.height : 44
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        if case .section(let section) = rows[row] {
            let header = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("section"), owner: self) as? SectionHeaderCell
                ?? SectionHeaderCell()
            header.title = section.rawValue
            return header
        }
        let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("resultCell"), owner: self) as? ResultCell ?? ResultCell()
        switch rows[row] {
        case .previousTab(let tab), .tab(let tab):
            let image = preview ? nil : favicons.imageFor(url: tab.url)
            var location = (tab.url.isEmpty ? "Start Page" : tab.url) + " | " + windowLabel(tab)
            if assistantPicks.contains(tab), AssistantPrompt.question(in: searchField.stringValue) == assistantQuestion {
                location = "Picked by Apple Intelligence | " + location
            } else if let snippet = mentions[tab] {
                location = "Mentions: \(snippet) | " + location
            } else if let related = relatedTabs[tab], related.strength >= RelatedTabs.named {
                location = "Related: \(related.shared.label) | " + location
            } else if let word = similarWords[tab] {
                location = "Similar: \(word) | " + location
            }
            cell.configure(title: tab.displayTitle,
                           detail: rows[row] == .previousTab(tab) ? "Previous tab | " + location : location,
                           url: tab.url, image: image ?? symbol("globe"), tint: image == nil ? .systemTeal : nil)
            if !preview && image == nil {
                favicons.request(url: tab.url) { [weak cell] image in
                    cell?.applyFavicon(image, for: tab.url)
                }
            }
        case .newTab(let destination):
            switch destination {
            case .defaultPage:
                cell.configure(title: "New tab", detail: "\(lastBrowser.name)'s new-tab page", url: nil,
                               image: symbol("plus.square"), tint: .systemBlue)
            case .url(let url):
                // One of the browser's own pages never loads in the empty tab on screen.
                let reused = blankActiveTab != nil && !lastBrowser.ownsAddress(url)
                cell.configure(title: url == "about:blank" ? "New tab" : "Open \(url)",
                               detail: reused ? "This empty tab" : "New \(lastBrowser.name) tab", url: nil,
                               image: symbol("plus.square"), tint: .systemBlue)
            case .search(let query):
                cell.configure(title: "Search for \(query)", detail: lastBrowser.searchEngine, url: nil,
                               image: symbol("magnifyingglass"), tint: .systemBlue)
            }
        case .page(let page):
            cell.configure(title: page.url, detail: "\(page.title) | New \(lastBrowser.name) tab", url: nil,
                           image: symbol("gearshape"), tint: .systemBlue)
        case .recentSearch(let search):
            cell.configure(title: search.query, detail: relativeDate.localizedString(for: search.lastUsed, relativeTo: Date()),
                           url: nil, image: symbol("clock"), tint: .secondaryLabelColor)
        case .suggestion(let query):
            cell.configure(title: query, detail: "Google", url: nil, image: symbol("magnifyingglass"), tint: .secondaryLabelColor)
        case .command(let choice):
            // A move shows where it goes: the place's own badge, as the pill and the dots draw it.
            let place = choice.command == .move ? profileState?.profiles.first { $0.id == choice.option } : nil
            let badge = place.map { ProfileArt.badge($0, diameter: 20) }
            cell.configure(title: choice.title, detail: choice.detail, url: nil,
                           image: badge ?? symbol(choice.command.symbol) ?? symbol("command"), tint: badge == nil ? .systemBlue : nil)
        case .history(let visit):
            let image = preview ? nil : favicons.imageFor(url: visit.url)
            cell.configure(title: visit.title.isEmpty ? visit.url : visit.title,
                           detail: visit.url + " | " + relativeDate.localizedString(for: visit.lastVisited, relativeTo: Date()),
                           url: visit.url, image: image ?? symbol("clock"), tint: image == nil ? .secondaryLabelColor : nil)
            if !preview && image == nil {
                favicons.request(url: visit.url) { [weak cell] image in cell?.applyFavicon(image, for: visit.url) }
            }
        case .section: return nil
        }
        return cell
    }

    /// "Window 2", or "Chrome window 2" once tabs from more than one browser are listed.
    private func windowLabel(_ tab: BrowserTab) -> String {
        let number = windowNumbers[tab.browser]?[tab.windowID] ?? 1
        return windowNumbers.count > 1 ? "\(tab.browser.name) window \(number)" : "Window \(number)"
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard panel?.isKeyWindow == true else { return event }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .flagsChanged { holdShift(ResultKeyboard.holdsShiftAlone(flags)); return event }
        if sweeping, handleSweepKey(event.keyCode, flags: flags) { return nil }
        if browsingHistory, handleHistoryKey(event.keyCode, flags: flags) { return nil }
        if event.keyCode == 53 { if !acting { dismiss(restoreFocus: true) }; return nil }
        if event.keyCode == 17 && flags == .command { if !acting { dismiss(restoreFocus: true) }; return nil }
        if ResultKeyboard.closesTab(keyCode: event.keyCode, flags: flags, typed: !searchField.stringValue.isEmpty) {
            closeSelectedTab()
            return nil
        }
        if let move = ResultKeyboard.placeStep(keyCode: event.keyCode, flags: flags) {
            stepPlace(by: move.step, carrying: move.carries)
            return nil
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            activate(forceNew: ResultKeyboard.forcesNewTab(flags))
            return nil
        }
        if let step = ResultKeyboard.navigationStep(for: event) {
            guard !rows.isEmpty else { return nil }
            guard let selected = ResultNavigation.next(in: rows, from: table.selectedRow, step: step) else { return nil }
            table.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false)
            table.scrollRowToVisible(selected)
            return nil
        }
        return event
    }

    /// The Chrome profiles a preview shows: those of --profiles "Home,Work,Lab", or Personal and Work.
    private var previewProfiles: [String] {
        CommandLine.arguments.firstIndex(of: "--profiles").flatMap {
            $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1].split(separator: ",").map(String.init) : nil
        } ?? ["Personal", "Work"]
    }

    /// Zen's spaces in a preview: those of --spaces "Home,Work", or none, which leaves Zen one place.
    private var previewSpaces: [String] {
        CommandLine.arguments.firstIndex(of: "--spaces").flatMap {
            $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1].split(separator: ",").map(String.init) : nil
        } ?? []
    }

    /// Shows the places to swipe between: the running browsers, with Chrome's profiles and Zen's spaces each a
    /// place of their own.
    private func loadProfiles() {
        if preview {
            let names = previewProfiles
            let menu = names.enumerated().map { ProfileMenuItem(title: $0.element, checked: $0.offset == 0) }
            chromeProfileCount = names.count
            // --spaces "Home,Work" shows Zen with spaces of those names, the first in front.
            let spaces = previewSpaces.map { ZenSpace(id: "{" + $0 + "}", name: $0) }
            let zen = ZenSession(spaces: spaces).places(current: spaces.first?.id)
            return showProfiles(BrowserSpaces.combine(safari: true, chrome: ProfileMenu.state(menu: menu, local: [], lastUsed: nil),
                                                      chromeRunning: true, others: extensionPlaces,
                                                      spaces: zen.map { [.zen: $0] } ?? [:], front: lastBrowser))
        }
        readPlaces { [weak self] chrome, spaces in
            guard let self, self.panel.isVisible, !self.acting else { return }
            let chromeRunning = self.isRunning(.chrome)
            // Profiles added or removed since Chrome was last read change whether one profile is listed.
            if chromeRunning, let chrome, chrome.profiles.count != self.chromeProfileCount {
                self.chromeProfileCount = chrome.profiles.count
                self.rescope(fade: false)
            }
            self.showProfiles(BrowserSpaces.combine(safari: self.isRunning(.safari), chrome: chrome, chromeRunning: chromeRunning,
                                                    others: self.extensionPlaces, spaces: spaces, front: self.lastBrowser))
            // Commands typed before the places were read list them now.
            if self.ready, PaletteCommand.query(in: self.searchField.stringValue) != nil { self.updateRows(preserveSelection: true) }
        }
    }

    /// Reads what the places are made of: Chrome's profiles while it runs, and Zen's spaces while its extension is
    /// connected. Zen is asked for its tabs first, because the tabs it lists tell which space it is in.
    private func readPlaces(completion: @escaping (_ chrome: ProfileState?, _ spaces: [Browser: ProfileState]) -> Void) {
        var chrome: ProfileState?
        var spaces: [Browser: ProfileState] = [:]
        let reads = DispatchGroup()
        if isRunning(.chrome) {
            reads.enter()
            chromeProfiles.read { state in
                chrome = state
                reads.leave()
            }
        }
        if extensionPlaces.contains(.zen) {
            reads.enter()
            bridge(.zen).list { [zenSpaces] result in
                let inventory = try? result.get()
                // Windows are listed front to back, so the first window is the one on screen.
                let front = inventory?.active?.windowID ?? inventory?.tabs.first?.windowID
                let addresses = inventory?.tabs.filter { $0.windowID == front }.map(\.url) ?? []
                zenSpaces.read(showing: addresses) { state in
                    if let state { spaces[.zen] = state }
                    reads.leave()
                }
            }
        }
        reads.notify(queue: .main) { completion(chrome, spaces) }
    }

    /// Shows `state`'s profiles, or hides them all with nil or a single profile. A menu read again only moves the
    /// palette to the profile Chrome is in while nothing is moving or switching.
    private func showProfiles(_ read: ProfileState?) {
        if let read {
            knownPlaces = read.profiles
            if settingsWindow?.isVisible == true { syncPlaces(note: nil) }
        }
        let state = read.map(placeSettings.apply)
        guard let state, state.profiles.count > 1 else {
            profileState = nil
            profileSwipe = ProfileSwipe(count: 0, index: 0)
            profileSwitch?.cancel()
            profileSwitch = nil
            stopProfileTimer()
            // Hidden rather than emptied: the next palette over the same profiles shows them without drawing again.
            for view in [profileAura, profilePill, profileDots] as [NSView] {
                view.isHidden = true
            }
            footerBeforeDots.isActive = false
            applyProfilePosition()
            return
        }
        let current = state.current ?? 0
        if profileState?.profiles == state.profiles {
            profileState = state
            guard current != spaceIndex, profileSwipe.axis != .sideways, profileSwitch == nil, !profileSwitching else { return }
            spaceIndex = current
            profileSwipe.move(to: current)
            return startProfileTimer()
        }
        let fresh = profileState == nil
        profileState = state
        spaceIndex = current
        profileSwipe = ProfileSwipe(count: state.profiles.count, index: current, mode: placeSettings.swipeMode,
                                    sensitivity: placeSettings.sensitivity)
        stopProfileTimer()
        profileDots.colors = state.profiles.map(\.color)
        profileDots.breaks = Set(state.profiles.indices.filter { $0 > 0 && state.profiles[$0].browser != state.profiles[$0 - 1].browser })
        profilePill.show(state.profiles)
        for view in [profileAura, profilePill, profileDots] as [NSView] {
            view.isHidden = false
        }
        footerBeforeDots.isActive = true
        panel.contentView?.layoutSubtreeIfNeeded()
        // Each profile's color glows from behind its badge.
        profileAura.show(state.profiles, glowing: state.profiles.indices.map { profileAura.convert(profilePill.badgeCenter($0), from: profilePill) })
        applyProfilePosition()
        guard fresh, !preview else { return }
        for view in [profileAura, profilePill, profileDots] as [NSView] {
            view.alphaValue = 0
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            for view in [profileAura, profilePill, profileDots] as [NSView] {
                view.animator().alphaValue = 1
            }
        }
    }

    /// Sideways scrolling anywhere over the palette moves between profiles; up and down still scrolls the results.
    private func handleScroll(_ event: NSEvent) -> NSEvent? {
        // History belongs to no place, so no swipe leaves it.
        guard event.window === panel, profileSwipe.count > 1, !acting, !browsingHistory else { return event }
        let time = event.timestamp
        if !event.momentumPhase.isEmpty {
            guard profileSwipe.swallowsMomentum else { return event }
            if !event.momentumPhase.isDisjoint(with: [.ended, .cancelled]) { profileSwipe.momentumEnded() }
            return nil
        }
        let dx = Double(event.scrollingDeltaX)
        let dy = Double(event.scrollingDeltaY)
        // A mouse wheel turned sideways, or a device without gestures, moves one profile per turn.
        let option = event.modifierFlags.contains(.option)
        if event.phase.isEmpty {
            guard profileSwipe.step(dx: dx, dy: dy, time: time) else { return event }
            startProfileTimer()
            carrying = option
            requestProfile(profileSwipe.target, after: 0.35)
            return nil
        }
        if !event.phase.isDisjoint(with: [.mayBegin, .began]) {
            // Fingers on the trackpad catch a moving swipe and hold off a switch until they lift.
            stopProfileTimer()
            profileSwitch?.cancel()
            profileSwitch = nil
            carrying = false
            profileSwipe.touch()
        }
        if !event.phase.isDisjoint(with: [.ended, .cancelled]) {
            let swiped = profileSwipe.release(time: time)
            startProfileTimer()
            // Option held as the fingers lift takes the tab on screen to the place the swipe settles on.
            carrying = swiped && option && !event.phase.contains(.cancelled)
            requestProfile(profileSwipe.target, after: 0.12)
            if profileSwipe.target == spaceIndex { showCarryHint(nil) }
            return swiped ? nil : event
        }
        guard profileSwipe.scroll(dx: dx, dy: dy, time: time) else { return event }
        applyProfilePosition()
        showCarryHint(option ? Int(profileSwipe.position.rounded()) : nil)
        return nil
    }

    /// While Option is held during a swipe, the footer says where the tab on screen would go.
    private func showCarryHint(_ place: Int?) {
        if let place, let state = profileState, state.profiles.indices.contains(place), place != spaceIndex {
            carryHint = true
            footer.stringValue = "Release to move this tab to \(state.profiles[place].name)"
        } else if carryHint {
            carryHint = false
            if ready { updateRows(preserveSelection: true) }
        }
    }

    /// Tab and Shift+Tab go to the next place or the one before, around the ends; with Option the tab on screen
    /// goes along.
    private func stepPlace(by step: Int, carrying: Bool) {
        let count = profileSwipe.count
        guard count > 1, !acting else { return }
        let next = ((profileSwipe.target + step) % count + count) % count
        if carrying { moveTab(toPlace: next, keep: false) } else { moveProfile(to: next) }
    }

    /// Goes to a profile picked by a click on the pill or a dot.
    private func moveProfile(to index: Int) {
        guard profileSwipe.count > 1, !acting else { return }
        profileSwipe.move(to: index)
        startProfileTimer()
        carrying = false
        requestProfile(profileSwipe.target, after: 0.12)
    }

    private func startProfileTimer() {
        guard profileTimer == nil, !profileSwipe.isSettled else { return applyProfilePosition() }
        var last = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            let now = CACurrentMediaTime()
            let moving = self.profileSwipe.advance(by: now - last)
            last = now
            self.applyProfilePosition()
            if !moving { self.stopProfileTimer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        profileTimer = timer
    }

    private func stopProfileTimer() {
        profileTimer?.invalidate()
        profileTimer = nil
    }

    /// Draws the profile's colors, pill and dots at the swipe's position, or at `position` for a preview. The results
    /// stay still, so nothing moves where the eye is reading.
    private func applyProfilePosition(_ position: Double? = nil) {
        let position = position ?? profileSwipe.position
        profileAura.position = position
        profilePill.position = position
        profileDots.position = position
    }

    /// Switches Chrome to the profile the swipe settles on, once it is clear the swipe will not go on.
    private func requestProfile(_ index: Int, after delay: TimeInterval) {
        profileSwitch?.cancel()
        profileSwitch = nil
        guard index != spaceIndex else { return }
        let carried = carrying
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.profileSwitch = nil
            self.carrying = false
            if carried { self.moveTab(toPlace: index, keep: false) } else { self.switchProfile(to: index) }
        }
        profileSwitch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Brings the place swiped to forward while the palette stays open over it: Safari, or a Chrome profile's window,
    /// which Chrome raises as its own Profiles menu does, or opens.
    private func switchProfile(to index: Int) {
        guard let state = profileState, state.profiles.indices.contains(index), index != spaceIndex else { return }
        let space = state.profiles[index]
        spaceIndex = index
        if preview { footer.stringValue = "Preview only"; return }
        freezeList()
        profileSwitching = true
        switchSerial += 1
        let serial = switchSerial
        keepPanelUntil = Date().addingTimeInterval(3)
        // The tabs being left dim until the new place's replace them.
        let leaving = activeTab
        awaitingProfileTabs = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            results.animator().alphaValue = 0.45
        }
        let started = DispatchTime.now()
        let finish = { [weak self] (result: Result<Void, Error>) in
            guard let self else { return }
            Timing.log("profile switch", since: started)
            // A later switch has taken over. Should its browser have come forward first, it does so again.
            guard serial == self.switchSerial else {
                if self.panel.isVisible, !self.profileSwitching, let latest = self.profileState?.profiles,
                   latest.indices.contains(self.spaceIndex), latest[self.spaceIndex].browser != space.browser {
                    self.bringForward(latest[self.spaceIndex].browser) { _ in }
                }
                return
            }
            self.profileSwitching = false
            guard self.panel.isVisible else { return }
            switch result {
            case .success:
                // New tabs, searches and Escape now go to this browser.
                self.lastBrowser = space.browser
                self.returnApp = NSRunningApplication.runningApplications(withBundleIdentifier: space.browser.bundleID).first ?? self.returnApp
                self.keepPanelUntil = Date().addingTimeInterval(1.5)
                self.followSwitch(to: space.browser, from: leaving)
                // Read again for the next palette, which then needs no read to show this place.
                self.stores[space.browser]?.prewarm()
            case .failure(let error):
                self.keepPanelUntil = nil
                self.restoreResults()
                self.footer.stringValue = "Could not switch to \(space.name)"
                self.footer.toolTip = error.localizedDescription
                // Back to the place the browsers are in.
                self.loadProfiles()
            }
        }
        // A Chrome profile is switched to through Chrome's Profiles menu, and one of Zen's spaces through its Spaces
        // menu; a browser that is one place just comes forward.
        if space.browser == .chrome && (space.menuTitle != nil || space.directory != nil) {
            chromeProfiles.switchTo(space) { [weak self] result in
                guard case .success = result, let self else { return finish(result) }
                self.bringForward(.chrome, completion: finish)
            }
        } else if space.browser == .zen && space.menuTitle != nil {
            zenSpaces.switchTo(space) { [weak self] result in
                guard case .success = result, let self else { return finish(result) }
                self.bringForward(.zen, completion: finish)
            }
        } else {
            bringForward(space.browser, completion: finish)
        }
    }

    /// Activates a browser in the background, which brings its front window forward, or opens a window when it has
    /// none. Launch Services does this for an app that is not active, as Tab Scout is not.
    private func bringForward(_ browser: Browser, completion: @escaping (Result<Void, Error>) -> Void) {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier != browser.bundleID else { return completion(.success(())) }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) else {
            return completion(.failure(BridgeError.unavailable))
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            DispatchQueue.main.async { completion(error.map { .failure($0) } ?? .success(())) }
        }
    }

    /// Asks the browser for its tab on screen until the place's window is in front, or the browser has opened one,
    /// then lists that place's tabs. Without any, the place's tabs are listed as they were read.
    private func followSwitch(to browser: Browser, from leaving: BrowserTab?, attempt: Int = 0) {
        if browser.usesExtension {
            // From another of Zen's spaces, the tabs listed until now are the ones to see change.
            return followExtensionSwitch(to: browser, before: leaving?.browser == browser ? snapshots[browser]?.tabs : nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0.15 : 0.25)) { [weak self] in
            guard let self, self.panel.isVisible, self.listFrozen else { return }
            self.bridge(browser).active { [weak self] result in
                guard let self, self.panel.isVisible else { return }
                // Between one browser's profiles, the window on screen must have changed first.
                if case .success(let tab?) = result, leaving?.browser != browser || tab.windowID != leaving?.windowID {
                    self.observeFocus(tab)
                    return self.followFrontTab(tab)
                }
                if attempt < 8 { self.followSwitch(to: browser, from: leaving, attempt: attempt + 1) } else { self.rescope(fade: true) }
            }
        }
    }

    /// After a switch to a browser reached through the extension, its tabs are read again: Zen lists a space's
    /// tabs only once it is in that space. Coming from another space, the read is repeated until the tabs differ
    /// from those of the space left, or Zen has had time enough; then whatever it lists is shown.
    private func followExtensionSwitch(to browser: Browser, before: [BrowserTab]?, attempt: Int = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0.15 : 0.25)) { [weak self] in
            guard let self, self.panel.isVisible, self.listFrozen, self.lastBrowser == browser else { return }
            self.bridge(browser).list { [weak self] result in
                guard let self, self.panel.isVisible, self.listFrozen, self.lastBrowser == browser else { return }
                guard case .success(let inventory) = result, inventory.tabs != before || attempt >= 6 else {
                    if attempt < 6 { return self.followExtensionSwitch(to: browser, before: before, attempt: attempt + 1) }
                    return self.rescope(fade: true)
                }
                self.snapshots[browser] = TabSnapshot(tabs: inventory.tabs, active: inventory.active, index: TabSearchIndex(inventory.tabs),
                                                      fetchedAt: Date(), revision: self.snapshots[browser]?.revision ?? 0)
                self.activeOverride = nil
                if let active = inventory.active { self.observeFocus(active) }
                self.rescope(fade: true)
            }
        }
    }

    /// Stops the listed tabs from changing until the palette closes. A read already under way would reorder them
    /// when it arrives, so it is let go.
    private func freezeList() {
        guard !listFrozen else { return }
        listFrozen = true
        requestID += 1
        waiting = []
        loading = false
        pendingActivation = nil
        retryButton.isEnabled = true
    }

    /// After a profile switch, follows the tab on screen: the tabs listed become its profile's, and new tabs and
    /// searches go to its window.
    private func followFrontTab(_ tab: BrowserTab) {
        // A browser reached through the extension has its tabs read again after a switch, which also finds the tab on screen.
        guard listFrozen, panel.isVisible, tab.browser == lastBrowser, !tab.browser.usesExtension, tab != activeTab else { return }
        activeOverride = tab
        rescope(fade: true)
    }

    /// Lists the tabs again from those already read, for a new tab on screen or newly told-apart windows. The list
    /// changes only when the tabs listed or the one on screen do; after a switch it fades from one profile to the next.
    private func rescope(fade: Bool) {
        defer { if fade { restoreResults() } }
        // A place swiped to before its tabs arrived is listed from what its browser has answered since.
        if snapshots[lastBrowser] == nil, let read = stores[lastBrowser]?.snapshot { snapshots[lastBrowser] = read }
        guard ready, panel.isVisible, !snapshots.isEmpty else { return }
        let combined = CombinedTabs(snapshots, front: lastBrowser)
        let active = activeOverride ?? combined.active
        guard profileTabs(combined.tabs, active: active) != tabs || active != activeTab else { return }
        if fade {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.2
            results.layer?.add(transition, forKey: "profile")
        }
        show(combined, newContext: fade)
    }

    /// Shows the list at full strength again once a switched-to profile's tabs are listed, or the switch gave up,
    /// and runs an Enter pressed meanwhile.
    private func restoreResults() {
        awaitingProfileTabs = false
        if results.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                results.animator().alphaValue = 1
            }
        }
        guard let forceNew = pendingActivation, panel.isVisible else { return }
        pendingActivation = nil
        activate(forceNew: forceNew)
    }

    /// Only the place the palette is in, so every pick stays there: Safari's tabs, or the tabs of the Chrome profile in
    /// front. A Chrome profile's windows are those its copy of Tab Scout's extension sees; without the extension,
    /// every Chrome tab is listed.
    private func profileTabs(_ all: [BrowserTab], active: BrowserTab?) -> [BrowserTab] {
        let listing = PlaceScope.listing(all, in: lastBrowser, chromeProfiles: chromeProfileCount, active: active,
                                         owners: windowOwners)
        profilesUnseparated = listing.unseparated
        return listing.tabs
    }

    /// Asks the profiles' extensions which of them sees each Chrome window not yet known, then lists the tabs again
    /// if that changes which belong to the profile in front. Answers are dropped when extensions connect or leave.
    private func learnWindowOwners(_ windows: Set<Int>) {
        guard !preview else { return }
        let connections = chromeLink.connectionIDs
        if connections != ownerConnections {
            windowOwners = [:]
            ownerConnections = connections
        }
        // Closed windows never come back; their ids are not reused.
        windowOwners = windowOwners.filter { windows.contains($0.key) }
        let unknown = windows.filter { windowOwners[$0] == nil }
        guard !connections.isEmpty, !unknown.isEmpty, !learningOwners else { return }
        learningOwners = true
        chromeLink.owners(of: Array(unknown)) { [weak self] found in
            guard let self else { return }
            self.learningOwners = false
            guard self.chromeLink.connectionIDs == self.ownerConnections else { return }
            self.windowOwners.merge(found) { $1 }
            self.rescope(fade: false)
        }
    }

    /// The browser's front window: the one holding the tab on screen, else the first listed, since windows are
    /// listed front to back.
    private func frontWindow(of browser: Browser) -> Int? {
        activeTab?.browser == browser ? activeTab?.windowID : tabs.first { $0.browser == browser }?.windowID
    }

    /// Lists the typed text as a new tab first while Shift is held.
    private func holdShift(_ held: Bool) {
        guard held != newTabFirst else { return }
        newTabFirst = held
        if ready { updateRows(preserveSelection: true) }
    }

    @objc private func activateSelection(_ sender: Any?) {
        // Ignore keyboard actions and heading clicks that leave an earlier row selected.
        let keyboard = NSApp.currentEvent?.type == .keyDown || NSApp.currentEvent?.type == .keyUp
        guard ResultActivation.allowsClick(in: rows, clickedRow: table.clickedRow, selectedRow: table.selectedRow, keyboardEvent: keyboard) else { return }
        activate(forceNew: false)
    }

    private func activate(forceNew: Bool) {
        guard !acting else { return }
        // Enter pressed while the tab list is still loading runs once every browser's tabs have arrived, and once a
        // switched-to profile's tabs are listed.
        guard ready, !awaitingTabs, !awaitingProfileTabs else { if loading || awaitingProfileTabs { pendingActivation = forceNew }; return }
        let typed = searchField.stringValue
        // Enter and Cmd+Enter both run the selected command; the "`" text never opens as a page. `sweep opens its
        // panel on Enter and sweeps at once on Cmd+Enter.
        if !browsingHistory, PaletteCommand.query(in: typed) != nil {
            if rows.indices.contains(table.selectedRow), case .command(let choice) = rows[table.selectedRow] {
                run(choice, atOnce: forceNew && NSEvent.modifierFlags.contains(.command))
            }
            return
        }
        // The history panel lists pages, not tabs, so a pick from it teaches the ranking of tabs nothing.
        let offeredTabs = !browsingHistory && rows.contains { if case .tab = $0 { return true }; return false }
        let shownTabs = browsingHistory ? [] : rows.compactMap { row -> BrowserTab? in
            switch row { case .previousTab(let tab), .tab(let tab): return tab; default: return nil }
        }
        let shown = shownTabs.map { shownFeatures[$0] ?? RankingFeatures() }
        let row: SearchRow
        if browsingHistory {
            guard let page = historyPanel.selected else { return }
            // A page open in a tab is switched to, unless Command+Enter asks for a new one; the page already on
            // screen needs nothing but the palette out of the way.
            let open = forceNew ? nil : openTabs.tab(for: page.url)
            if let open, open == activeTab { return dismiss(restoreFocus: true) }
            row = open.map(SearchRow.tab)
                ?? .history(HistoryVisit(url: page.url, title: page.shownTitle, lastVisited: page.time, visitCount: page.visits))
        } else if forceNew { row = .newTab(NewTabDestination.from(AssistantPrompt.question(in: typed) ?? typed, in: lastBrowser)) }
        else {
            guard rows.indices.contains(table.selectedRow) else { return }
            row = rows[table.selectedRow]
        }
        guard row.isSelectable else { return }
        if preview { footer.stringValue = "Preview only"; return }
        // A tab is switched to in its own browser; anything new opens in the browser last in front.
        let target: Browser = switch row {
        case .previousTab(let tab), .tab(let tab): tab.browser
        default: lastBrowser
        }
        // A place swiped to a moment ago gives way to the pick.
        profileSwitch?.cancel()
        profileSwitch = nil
        let kind = switch row {
        case .previousTab: "previous tab"
        case .tab: "tab"
        case .newTab: "new tab"
        case .page: "browser page"
        case .history: "history page"
        default: "search"
        }
        PaletteLog.note("pick \(kind) in \(target.rawValue) over \(lastBrowser.rawValue); \(tabs.count) tabs listed, "
                        + "\(tabs.filter { $0.browser != lastBrowser }.count) of another browser")
        acting = true
        searchField.isEnabled = false
        retryButton.isEnabled = false
        footer.stringValue = "Opening..."
        // Hide at once and let the browser finish in the background; a failure brings the palette back.
        panel.orderOut(nil)
        let started = DispatchTime.now()
        let completion: (Result<Data, Error>) -> Void = { [weak self] result in
            guard let self else { return }
            Timing.log("activate", since: started)
            self.acting = false
            self.searchField.isEnabled = true
            self.retryButton.isEnabled = true
            switch result {
            case .success:
                self.rememberChoice(row, typed: typed, offeredTabs: offeredTabs)
                switch row {
                case .previousTab(let tab), .tab(let tab):
                    if let chosen = shownTabs.firstIndex(of: tab) { self.learnRanking(typed: typed, shown: shown, chosen: chosen) }
                default: break
                }
                // Keep the tab list warm so an immediate Cmd+T needs no browser read.
                switch row {
                case .previousTab(let tab), .tab(let tab):
                    self.observeFocus(tab)
                    self.stores[target]?.noteActivation(tab)
                default: self.stores[target]?.noteActivation(nil)
                }
                self.dismiss(restoreFocus: false)
                self.stores[target]?.prewarm()
            case .failure(let error):
                self.emptyLabel.stringValue = ""
                self.footer.stringValue = self.describe(error, target)
                self.footer.toolTip = self.footer.stringValue
                self.panel.makeKeyAndOrderFront(nil)
                self.panel.makeFirstResponder(self.searchField)
                if case BridgeError.staleTab = error {
                    self.listFrozen = false
                    self.activeOverride = nil
                    self.loadTabs(force: true)
                }
            }
        }
        switch row {
        case .previousTab(let tab), .tab(let tab): bridge(target).select(tab, completion: completion)
        default:
            if let destination = row.destination {
                // Tabs are listed front window first, so this is the browser's front window.
                let windowID = frontWindow(of: target) ?? 0
                let blank = blankActiveTab
                guard target == .zen else {
                    return bridge(target).open(destination, windowID: windowID, reusing: blank, completion: completion)
                }
                // In Zen the page opens in the container of the space in front, as Zen's own new tabs do.
                zenSpaces.containerInFront { [weak self] container in
                    self?.bridge(.zen).open(destination, windowID: windowID, reusing: blank, container: container, completion: completion)
                }
            }
        }
    }

    private func run(_ choice: CommandChoice, atOnce: Bool = false) {
        // The sweep panel only shows what would go, so a preview opens it too.
        if choice.command == .sweep, !atOnce { return openSweep(hours: choice.option.flatMap(Int.init) ?? sweepHours) }
        // So does the history panel, which a preview fills with made-up pages. With history off there is nothing to
        // list, and the switch for it is in Settings.
        if choice.command == .history {
            guard safariHistoryEnabled || preview else { return openSettings(on: .history) }
            return openHistory(searching: choice.option ?? "")
        }
        if preview { footer.stringValue = "Preview only"; return }
        PaletteLog.note("command \(choice.command.name) over \(lastBrowser.rawValue)")
        switch choice.command {
        case .group: groupTabs()
        case .ungroup:
            askExtension("ungroup", working: "Ungrouping tabs...") { reply in
                let count = reply["ungrouped"] as? Int ?? 0
                // Zen's extension unpacks the folders `group made and says how many those were.
                if let folders = reply["folders"] as? Int {
                    return folders == 0 ? "No folder in this space was made by `group"
                        : "Unpacked \(PaletteCommand.counted(folders, "folder")); \(PaletteCommand.counted(count, "tab")) \(count == 1 ? "is" : "are") loose again"
                }
                return count == 0 ? "No tab in this window is in a group"
                    : "Took \(PaletteCommand.counted(count, "tab")) out of \(count == 1 ? "its group" : "their groups")"
            }
        case .mute:
            askExtension("mute", working: "Muting tabs...") { reply in
                let muted = reply["muted"] as? Int ?? 0
                let unmuted = reply["unmuted"] as? Int ?? 0
                if muted > 0 { return "Muted \(PaletteCommand.counted(muted, "tab")); `mute again brings the sound back" }
                return unmuted > 0 ? "Unmuted \(PaletteCommand.counted(unmuted, "tab"))" : "No tab in this profile is playing sound"
            }
        case .move:
            // Without another place the row only explains itself.
            guard let index = profileState?.profiles.firstIndex(where: { $0.id == choice.option }) else {
                footer.stringValue = choice.detail
                return
            }
            moveTab(toPlace: index, keep: NSEvent.modifierFlags.contains(.option))
        case .copy: copyTab(asLink: choice.option == "markdown")
        case .dupes:
            closeTabs(TabTidy.duplicates(in: tabs, active: activeTab, recent: focusOrder), nothing: choice.detail) { count in
                "Closed \(PaletteCommand.counted(count, "duplicate tab")); `undo reopens \(count == 1 ? "it" : "them")"
            }
        case .sweep:
            // Command+Enter sweeps at once, past the panel.
            let hours = choice.option.flatMap(Int.init) ?? sweepHours
            footer.stringValue = "Looking for pinned tabs..."
            readPinned { [weak self] in
                guard let self, self.panel.isVisible else { return }
                self.sweep(TabTidy.stale(in: self.sweepableTabs, active: self.activeTab, hours: hours, now: Date(),
                                         lastSeen: { self.lastViewed($0) }), hours: hours, nothing: choice.detail)
            }
        case .undo: reopenClosed()
        case .history: break
        }
    }

    // MARK: - History

    /// Shows the history panel over the results and reads every browser's history into it. The search field then
    /// searches history, starting with `query`.
    private func openHistory(searching query: String) {
        guard ready else { return }
        notice = nil
        searchField.stringValue = query
        searchField.currentEditor()?.selectedRange = NSRange(location: (query as NSString).length, length: 0)
        searchField.placeholderString = "Search history"
        searchField.setAccessibilityLabel("Search history")
        searchGlyph.image = symbol("clock.arrow.circlepath")
        historyPanel.show(query: query, now: Date())
        historyPanel.here = historyHere
        results.isHidden = true
        emptyLabel.isHidden = true
        historyPanel.alphaValue = preview ? 1 : 0
        historyPanel.isHidden = false
        if !preview {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                historyPanel.animator().alphaValue = 1
            }
        }
        PaletteLog.note("history panel over \(lastBrowser.rawValue)")
        readTimeline()
        describeHistory()
    }

    /// Fills the history panel, off the main thread: at once with the pages as they were last read, when there are
    /// any, and then with what the browsers have written since, which is all that is read again.
    private func readTimeline() {
        timelineRequest += 1
        let token = timelineRequest
        if preview {
            historyPanel.here = historyHere
            // --busy 8 makes the made-up history eight times as long, to see and time how a long one lists.
            let busy = CommandLine.arguments.firstIndex(of: "--busy").flatMap { $0 + 1 < CommandLine.arguments.count ? Int(CommandLine.arguments[$0 + 1]) : nil } ?? 1
            let sample = HistoryTimeline.sample(now: Date(), chrome: previewProfiles, spaces: previewSpaces, busy: max(busy, 1))
            let listing = DispatchTime.now()
            historyPanel.set(sample, unread: [], now: Date())
            PaletteLog.note("history sample of \(sample.merged.count) pages")
            return Timing.log("history listed", since: listing)
        }
        let excluded = Self.excludedProfiles
        let reader = timelineReader
        let started = DispatchTime.now()
        let show = { [weak self] (read: HistoryTimelineRead, now: Date, step: String) in
            guard let self, token == self.timelineRequest, self.browsingHistory else { return }
            Timing.log(step, since: started)
            let listing = DispatchTime.now()
            // The places may have been read only since the panel opened.
            self.historyPanel.here = self.historyHere
            self.historyPanel.set(read.timeline, unread: read.failed, now: now)
            self.describeHistory()
            Timing.log("history listed", since: listing)
        }
        timelineQueue.async { [weak self] in
            let now = Date()
            let remembered = reader.remembered(excluding: excluded, now: now)
            if let remembered { DispatchQueue.main.async { show(remembered, now, "history remembered") } }
            let fresh = reader.read(excluding: excluded, now: now)
            DispatchQueue.main.async {
                self?.timelineRead = Date()
                PaletteLog.note("history read from \(fresh.read.read) profiles, \(fresh.read.failed.count) unreadable, \(fresh.read.timeline.merged.count) pages, "
                                + (remembered == nil ? "first" : fresh.changed ? "changed" : "unchanged"))
                if remembered == nil || fresh.changed { return show(fresh.read, now, "history timeline") }
                Timing.log("history unchanged", since: started)
                // The places may have been read only since the panel opened.
                if let self, token == self.timelineRequest, self.browsingHistory { self.historyPanel.here = self.historyHere }
            }
        }
    }

    /// Reads history before the panel is asked for, once the typed text can only mean `history`: by the time Enter
    /// is pressed the pages are mostly read. Not again within a few seconds, as every letter typed would have it.
    private func warmTimeline() {
        guard !preview, safariHistoryEnabled, !browsingHistory, Date().timeIntervalSince(timelineRead) > 5 else { return }
        timelineRead = Date()
        let excluded = Self.excludedProfiles
        let reader = timelineReader
        let started = DispatchTime.now()
        timelineQueue.async {
            _ = reader.read(excluding: excluded, now: Date())
            DispatchQueue.main.async { Timing.log("history warmed", since: started) }
        }
    }

    /// Where the palette is, for the history panel to tell the person's own profile or space. Chrome's Profiles menu
    /// says which profile is in front, and Zen's spaces are places, so the one in front is known. Safari and Firefox
    /// do not say, so the page in front has to tell: the profile that visited it last.
    private var historyHere: HistoryHere? {
        guard let kind = HistoryProfile.Kind(rawValue: lastBrowser.rawValue) else { return nil }
        var here = HistoryHere(kind: kind, page: activeTab.flatMap { $0.browser == lastBrowser ? $0.url : nil })
        guard let state = profileState, state.profiles.indices.contains(spaceIndex), state.profiles[spaceIndex].browser == lastBrowser else { return here }
        let place = state.profiles[spaceIndex]
        if lastBrowser == .chrome {
            here.profile = place.id
            here.name = place.name
        } else if lastBrowser == .zen, place.id.hasPrefix("zen:") {
            here.space = String(place.id.dropFirst(4))
        }
        return here
    }

    /// Goes back from the history panel to the tabs, with an empty search field.
    private func closeHistory(refreshing: Bool = true) {
        guard browsingHistory else { return }
        timelineRequest += 1
        historyPanel.isHidden = true
        historyPanel.clear()
        results.isHidden = false
        emptyLabel.isHidden = false
        searchField.stringValue = ""
        searchField.placeholderString = "Search tabs or enter an address"
        searchField.setAccessibilityLabel("Search tabs or enter an address")
        searchGlyph.image = symbol("magnifyingglass")
        if refreshing, ready, panel.isVisible { updateRows() }
    }

    /// The footer says when and where the selected page was visited.
    private func describeHistory() {
        guard browsingHistory, !acting else { return }
        let unread = historyPanel.unread
        footer.toolTip = unread.isEmpty ? nil : "Not fully read: " + unread.joined(separator: ", ")
        if let notice { footer.stringValue = notice; return }
        guard historyPanel.loaded else { footer.stringValue = "Reading history…"; return }
        let trouble = unread.isEmpty ? "" : "\(PaletteCommand.counted(unread.count, "profile")) not fully read"
        guard let page = historyPanel.selected else {
            footer.stringValue = trouble.isEmpty ? "No page to open" : trouble
            return
        }
        let calendar = Calendar.current
        let now = Date()
        let named = HistoryDayName.title(page.day, now: now, calendar: calendar)
        let day = HistoryDayName.subtitle(page.day, now: now, calendar: calendar) == nil
            ? HistoryDayName.format(page.day, "EEEdMMM", calendar: calendar, locale: .current) : named
        let place = page.browsers.count > 1 ? page.browsers.map(BrowserIcon.name).joined(separator: " and ") : page.profile
        footer.stringValue = "\(day), \(HistoryDayName.time(page.time, calendar: calendar)) · \(place)"
            + (page.visits > 1 ? " · \(page.visits) visits" : "") + (trouble.isEmpty ? "" : " | " + trouble)
    }

    /// The keys of the history panel, true for one it used. Up and Down walk the pages, with Option, or Page Up and
    /// Page Down, the days; Tab keeps the list to the next browser and Option+Tab to the next of its profiles, from
    /// every browser's history straight to the person's own; Enter opens the page; Escape, or Delete in an empty
    /// field, goes back to the tabs. Everything typed searches.
    private func handleHistoryKey(_ keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        guard !acting else { return true }
        let held = flags.intersection([.command, .control, .option, .shift])
        switch keyCode {
        case 53: closeHistory()
        case 36, 76: activate(forceNew: ResultKeyboard.forcesNewTab(flags))
        case 125 where held.isEmpty: historyPanel.moveSelection(by: 1)
        case 126 where held.isEmpty: historyPanel.moveSelection(by: -1)
        case 125 where held == .option, 121 where held.isEmpty: historyPanel.moveDay(by: 1)
        case 126 where held == .option, 116 where held.isEmpty: historyPanel.moveDay(by: -1)
        case 48 where held.isSubset(of: .shift): historyPanel.cycleSource(by: held.contains(.shift) ? -1 : 1)
        case 48 where held.subtracting(.shift) == .option: historyPanel.cycleProfile(by: held.contains(.shift) ? -1 : 1)
        // No tab is listed here to close.
        case 48: break
        case 13 where held == .command: break
        case 51 where held == .command && searchField.stringValue.isEmpty: break
        case 51 where held.isEmpty && searchField.stringValue.isEmpty: closeHistory()
        default: return false
        }
        return true
    }

    // MARK: - Sweep

    /// The tabs `sweep` works on: those of the place the palette is in, Zen's space in front or the Chrome profile in
    /// front, and never a pinned one. Without Tab Scout's extension in each Chrome profile, which tells their windows
    /// apart, only the front window's tabs are sure to be the profile's own.
    private var sweepableTabs: [BrowserTab] {
        let pinned = pinnedTabs[lastBrowser]
        var listed = tabs.filter { $0.browser == lastBrowser && !(pinned?.contains($0) ?? false) }
        if profilesUnseparated, let front = frontWindow(of: lastBrowser) { listed = listed.filter { $0.windowID == front } }
        return listed
    }

    /// How many of the place's tabs `sweep` leaves alone for being pinned.
    private var pinnedCount: Int {
        guard let pinned = pinnedTabs[lastBrowser] else { return 0 }
        return tabs.filter { $0.browser == lastBrowser && $0 != activeTab && pinned.contains($0) }.count
    }

    /// The name of the place the palette is in: a Zen space, a Chrome profile or the browser.
    private var placeName: String {
        guard let state = profileState, state.profiles.indices.contains(spaceIndex) else { return lastBrowser.name }
        return state.profiles[spaceIndex].name
    }

    /// Reads which of the place's tabs are pinned: Zen's session says so for every space, and Tab Scout's extension
    /// for each window in Chrome and Firefox. Safari tells no other app, and without the extension Chrome does not
    /// either, so their tabs count as loose. Waits a second and a half at most.
    private func readPinned(completion: @escaping () -> Void) {
        let browser = lastBrowser
        guard !preview, browser != .safari else {
            pinnedTabs[browser] = PinnedTabs(read: Date())
            return completion()
        }
        readingPinned.insert(browser)
        var found = PinnedTabs(read: Date())
        let finish = { [weak self] in
            guard let self else { return }
            self.readingPinned.remove(browser)
            self.pinnedTabs[browser] = found
            completion()
        }
        if browser == .zen {
            zenSpaces.pinnedPages { pages in
                found.addresses = pages ?? []
                finish()
            }
            return
        }
        let windows = Array(Set(tabs.filter { $0.browser == browser }.map(\.windowID)))
        guard !windows.isEmpty else { return finish() }
        var remaining = windows.count
        for window in windows {
            let answered = { (listed: [GroupableTab]) in
                for tab in listed where tab.pinned { found.pin(tab.url, inWindow: window) }
                remaining -= 1
                if remaining == 0 { finish() }
            }
            if browser == .chrome {
                chromeLink.tabs(inWindow: window, timeout: 1.5) { answered((try? $0.get().tabs) ?? []) }
            } else {
                firefoxLink.perform("tabs", ["windowId": window], in: browser, timeout: 1.5) { result in
                    answered(((try? result.get())?["tabs"] as? [[String: Any]] ?? []).compactMap(GroupableTab.init(json:)))
                }
            }
        }
    }

    /// The tabs `sweep` could close, with when each was last seen. The tab on screen never goes. A tab with no record,
    /// which may have opened a moment ago, goes only with everything.
    private func sweepCandidates() -> [SweepCandidate] {
        sweepableTabs.compactMap { tab in
            guard tab != activeTab else { return nil }
            return SweepCandidate(tab: tab, lastSeen: lastViewed(tab), detail: (tab.url.isEmpty ? "Start Page" : tab.host) + " | " + windowLabel(tab))
        }
    }

    /// Shows the sweep panel over the results, its dial on `hours`, once the pinned tabs it leaves alone are known.
    private func openSweep(hours: Int) {
        guard ready else { return }
        notice = nil
        footer.stringValue = "Looking for pinned tabs..."
        let browser = lastBrowser
        readPinned { [weak self] in
            guard let self, self.ready, self.lastBrowser == browser, self.panel.isVisible || self.preview,
                  PaletteCommand.query(in: self.searchField.stringValue) != nil else { return }
            self.showSweep(hours: hours)
        }
    }

    private func showSweep(hours: Int) {
        sweepPanel.place = placeName
        sweepPanel.show(hours: hours, candidates: sweepCandidates(), now: Date())
        results.isHidden = true
        emptyLabel.isHidden = true
        sweepPanel.alphaValue = preview ? 1 : 0
        sweepPanel.isHidden = false
        if !preview {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                sweepPanel.animator().alphaValue = 1
            }
        }
        describeSweep()
        PaletteLog.note("sweep panel over \(lastBrowser.rawValue) at \(hours)h")
    }

    /// Goes back from the sweep panel to the commands.
    private func closeSweep() {
        guard sweeping else { return }
        sweepPanel.isHidden = true
        results.isHidden = false
        emptyLabel.isHidden = false
        if ready, panel.isVisible { updateRows(preserveSelection: true) }
    }

    private func describeSweep() {
        guard sweeping, !acting else { return }
        let going = sweepPanel.doomed.count
        let pinned = pinnedCount
        footer.stringValue = notice ?? (going == 0 ? (pinned > 0 ? "Nothing to sweep; pinned tabs stay" : "Nothing that old here")
            : "Enter closes \(PaletteCommand.counted(going, "tab"))" + (pinned > 0 ? "; \(pinned) pinned stay" : "; `undo reopens them"))
        footer.toolTip = nil
    }

    /// The keys of the sweep panel, true for one it used. The arrows turn the dial and walk the list, Space keeps a
    /// tab, Enter sweeps and Escape goes back to the commands. Tab still goes to another place, whose tabs the panel
    /// then lists, and shortcuts work as ever; typing edits the command again.
    private func handleSweepKey(_ keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        guard !acting else { return true }
        let plain = flags.subtracting([.numericPad, .function]).isEmpty
        switch keyCode {
        case 53: closeSweep()
        case 36, 76: performSweep()
        case 123 where plain: sweepPanel.turn(by: -1)
        case 124 where plain: sweepPanel.turn(by: 1)
        case 125 where plain: sweepPanel.moveSelection(by: 1)
        case 126 where plain: sweepPanel.moveSelection(by: -1)
        case 49 where plain: sweepPanel.toggleSelected()
        case 48: return false
        default:
            if !flags.contains(.command) { closeSweep() }
            return false
        }
        return true
    }

    /// Closes what the panel shows and remembers its time for the next sweep.
    private func performSweep() {
        let hours = sweepPanel.hours
        let doomed = sweepPanel.doomed
        sweepHours = hours
        PaletteLog.note("sweep \(doomed.count) tabs at \(hours)h")
        if preview { footer.stringValue = "Preview only"; return }
        closeSweep()
        sweep(doomed, hours: hours, nothing: "Nothing to sweep; the dial stays on \(SweepAge.describe(hours)) for next time")
    }

    private func sweep(_ doomed: [BrowserTab], hours: Int, nothing: String) {
        closeTabs(doomed, nothing: nothing) { count in
            "Closed \(PaletteCommand.counted(count, "tab"))\(SweepAge.reason(hours)); "
                + "`undo reopens \(count == 1 ? "it" : "them")"
        }
    }

    /// Holds the palette still while a command works in a browser.
    private func beginWork(_ message: String) {
        acting = true
        searchField.isEnabled = false
        retryButton.isEnabled = false
        footer.stringValue = message
        footer.toolTip = nil
    }

    /// Ends a command the palette stayed open for: the footer says what it did until something is typed. A command
    /// that worked leaves the search field empty, ready for the next thing.
    private func endWork(_ message: String, cleared: Bool = true) {
        unlock()
        if cleared { searchField.stringValue = "" }
        panel.makeFirstResponder(searchField)
        notice = message
        if ready { updateRows() } else { footer.stringValue = message }
    }

    /// Lets the palette be used again after `beginWork`.
    private func unlock() {
        acting = false
        searchField.isEnabled = true
        retryButton.isEnabled = true
    }

    /// Closes tabs of the place the palette is in and stays open to say how many went; `undo` reopens them.
    private func closeTabs(_ doomed: [BrowserTab], nothing: String, done: @escaping (Int) -> String) {
        guard let browser = doomed.first?.browser else {
            footer.stringValue = nothing
            return
        }
        beginWork("Closing \(PaletteCommand.counted(doomed.count, "tab"))...")
        bridge(browser).close(doomed) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let closed) where closed.isEmpty:
                self.endWork("Those tabs had moved, so none was closed", cleared: false)
                if !self.listFrozen { self.loadTabs(force: true) }
            case .success(let closed):
                self.forget(closed)
                let kept = doomed.count - closed.count
                self.endWork(done(closed.count) + (kept > 0 ? " (\(kept) had moved and \(kept == 1 ? "stays" : "stay") open)" : ""))
            case .failure(let error):
                self.endWork(self.describe(error, browser), cleared: false)
            }
        }
    }

    /// Takes closed tabs off the list at once and remembers them for `undo`; the browser's own list follows.
    private func forget(_ closed: [BrowserTab]) {
        guard let browser = closed.first?.browser else { return }
        closedBatches.append(closed)
        if closedBatches.count > 20 { closedBatches.removeFirst() }
        stores[browser]?.invalidate()
        if let snapshot = snapshots[browser] {
            let left = TabTidy.removing(closed, from: snapshot.tabs)
            let active = snapshot.active.flatMap { TabTidy.removing(closed, from: [$0]).first }
            snapshots[browser] = TabSnapshot(tabs: left, active: active, index: TabSearchIndex(left), fetchedAt: Date(),
                                             revision: snapshot.revision)
        }
        if let shown = activeOverride { activeOverride = TabTidy.removing(closed, from: [shown]).first }
        if ready, !snapshots.isEmpty { show(CombinedTabs(snapshots, front: lastBrowser)) }
        // After a place switch the list stays as it is until the palette closes; otherwise the browser confirms it.
        if !listFrozen { loadTabs(force: true) }
    }

    /// Command+W closes the selected tab in its browser, as it closes a tab there. The palette stays open on the
    /// row that follows, and `undo` reopens the tab.
    private func closeSelectedTab() {
        guard ready, !acting, rows.indices.contains(table.selectedRow) else { return }
        let position = table.selectedRow
        let tab: BrowserTab
        switch rows[position] {
        case .previousTab(let selected), .tab(let selected): tab = selected
        default: return
        }
        if preview { footer.stringValue = "Preview only"; return }
        acting = true
        footer.stringValue = "Closing..."
        bridge(tab.browser).close([tab]) { [weak self] result in
            guard let self else { return }
            self.acting = false
            guard self.panel.isVisible else { return }
            switch result {
            case .success(let closed) where !closed.isEmpty:
                self.notice = "Closed \(tab.displayTitle); `undo reopens it"
                self.forget(closed)
                if let row = [position, position - 1].first(where: { self.rows.indices.contains($0) && self.rows[$0].isSelectable }) {
                    self.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    self.table.scrollRowToVisible(row)
                }
            case .success:
                self.notice = "That tab had moved, so it stays open"
                if self.listFrozen { self.updateRows(preserveSelection: true) } else { self.loadTabs(force: true) }
            case .failure(let error):
                self.notice = self.describe(error, tab.browser)
                self.updateRows(preserveSelection: true)
            }
        }
    }

    /// Reopens the tabs the last command closed, in background tabs of the windows they were in.
    private func reopenClosed() {
        guard let batch = closedBatches.last, let browser = batch.first?.browser else {
            footer.stringValue = "Nothing to reopen"
            return
        }
        beginWork("Reopening \(PaletteCommand.counted(batch.count, "tab"))...")
        bridge(browser).reopen(batch.map { (windowID: $0.windowID, url: $0.url) }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.closedBatches.removeLast()
                self.stores[browser]?.invalidate()
                self.endWork("Reopened \(PaletteCommand.counted(batch.count, "tab")) in \(browser.name)")
                if !self.listFrozen { self.loadTabs(force: true) }
            case .failure(let error):
                self.endWork(self.describe(error, browser), cleared: false)
            }
        }
    }

    private func copyTab(asLink: Bool) {
        guard let tab = activeTab, tab.browser == lastBrowser, !tab.isBlank else {
            footer.stringValue = "No page on screen to copy"
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(asLink ? PaletteCommand.markdownLink(title: tab.title, url: tab.url) : tab.url, forType: .string)
        dismiss(restoreFocus: true)
    }

    /// Has Tab Scout's extension in the profile of the front Chrome window, or in Firefox or Zen, do something, and
    /// stays open to say what.
    private func askExtension(_ type: String, working: String, done: @escaping ([String: Any]) -> String) {
        if lastBrowser.usesExtension {
            // One copy of the extension has all of the browser's tabs, so no window needs naming.
            let browser = lastBrowser
            beginWork(working)
            firefoxLink.perform(type, in: browser) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let reply): self.endWork(done(reply))
                case .failure(let error): self.endWork(self.describe(error, browser), cleared: false)
                }
            }
            return
        }
        guard let windowID = frontWindow(of: .chrome) else {
            footer.stringValue = "Open a Chrome window first"
            return
        }
        beginWork(working)
        chromeLink.perform(type, inWindow: windowID) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let reply):
                // Ungrouping leaves tabs where they are, so the list stands.
                self.endWork(done(reply))
            case .failure(ChromeExtensionLink.LinkError.notConnected), .failure(ChromeExtensionLink.LinkError.windowNotFound):
                // As for grouping: this profile lacks the extension, and Setup offers it.
                self.unlock()
                if self.chromeLink.connectedProfiles == 0 { self.chromeExtensionAdded = false }
                self.dismiss(restoreFocus: false)
                self.showSetup(nil)
            case .failure(let error):
                self.endWork(error.localizedDescription, cleared: false)
            }
        }
    }

    /// Moves the tab on screen to another place: its page opens there first, and only then is the original closed,
    /// so a failure never loses the tab. `keep` leaves the original open.
    private func moveTab(toPlace index: Int, keep: Bool) {
        guard !acting, let state = profileState, state.profiles.indices.contains(index), index != spaceIndex else { return }
        let place = state.profiles[index]
        // A swipe that carried the tab came to rest on the other place; when nothing moves, the palette returns.
        let stay = { [weak self] (message: String) in
            guard let self else { return }
            self.profileSwipe.move(to: self.spaceIndex)
            self.startProfileTimer()
            self.notice = message
            if self.ready { self.updateRows(preserveSelection: true) } else { self.footer.stringValue = message }
        }
        if preview { return stay("Preview only") }
        guard let tab = activeTab, tab.browser == lastBrowser, TabTidy.canMove(tab.url) else {
            return stay("This page cannot be opened in \(place.name)")
        }
        profileSwitch?.cancel()
        profileSwitch = nil
        beginWork("Moving to \(place.name)...")
        // Hidden at once like any pick; a failure brings the palette back.
        panel.orderOut(nil)
        PaletteLog.note("move tab from \(lastBrowser.rawValue) to \(place.browser.rawValue)\(keep ? ", keeping it" : "")")
        let started = DispatchTime.now()
        let finish = { [weak self] in
            guard let self else { return }
            Timing.log("move", since: started)
            self.unlock()
            for browser in Set([tab.browser, place.browser]) { self.stores[browser]?.invalidate() }
            self.dismiss(restoreFocus: false)
            self.stores[place.browser]?.prewarm()
        }
        let failed = { [weak self] (message: String) in
            guard let self else { return }
            self.unlock()
            self.panel.makeKeyAndOrderFront(nil)
            self.panel.makeFirstResponder(self.searchField)
            stay(message)
        }
        // Between two of Zen's spaces the original closes first: once Zen is in the other space, the tabs of this
        // one are out of the extension's reach. Should the page then fail to open, `undo` brings the tab back.
        if place.browser == tab.browser, tab.browser.usesExtension, !keep {
            bridge(tab.browser).close([tab]) { [weak self] closed in
                guard let self else { return }
                guard case .success(let gone) = closed, !gone.isEmpty else { return failed("That tab had moved, so it stays where it is") }
                self.closedBatches.append(gone)
                self.open(tab.url, in: place) { result in
                    if case .failure(let error) = result {
                        return failed("Could not open the page in \(place.name): \(error.localizedDescription); `undo reopens it here")
                    }
                    finish()
                }
            }
            return
        }
        open(tab.url, in: place) { [weak self] result in
            guard let self else { return }
            if case .failure(let error) = result {
                return failed("Could not open the page in \(place.name): \(error.localizedDescription)")
            }
            guard !keep else { return finish() }
            self.bridge(tab.browser).close([tab]) { [weak self] closed in
                // The page is open in the other place either way; an original that moved meanwhile just stays.
                if case .success(let gone) = closed, !gone.isEmpty {
                    self?.closedBatches.append(gone)
                }
                finish()
            }
        }
    }

    /// Opens an address in a place: a browser as it is, a Chrome profile, which Chrome is first switched to as its
    /// own Profiles menu does, or one of Zen's spaces, switched to as its Spaces menu does. The page opens only
    /// once that profile's window, or that space, is in front.
    private func open(_ url: String, in place: BrowserProfile, completion: @escaping (Result<Void, Error>) -> Void) {
        let openInFront = { [weak self] (front: BrowserTab?, container: Int?) in
            guard let self else { return }
            // An empty tab on screen there takes the page instead of a second tab beside it.
            self.bridge(place.browser).open(.url(url), windowID: front?.windowID ?? 0,
                                            reusing: front.flatMap { $0.isBlank ? $0 : nil }, container: container) { result in
                completion(result.map { _ in })
            }
        }
        if place.browser == .zen, place.menuTitle != nil {
            return zenSpaces.switchTo(place) { [weak self] result in
                if case .failure(let error) = result { return completion(.failure(error)) }
                // Zen opens a new tab in the space it is in, so the page waits until Zen has arrived there. It takes
                // that space's container, which an extension's tab only gets when it is named.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    self?.zenSpaces.containerInFront { container in openInFront(nil, container) }
                }
            }
        }
        if place.browser == .zen { return zenSpaces.containerInFront { container in openInFront(nil, container) } }
        guard place.browser == .chrome, place.menuTitle != nil || place.directory != nil else { return openInFront(nil, nil) }
        chromeProfiles.switchTo(place) { [weak self] result in
            guard let self else { return }
            if case .failure(let error) = result { return completion(.failure(error)) }
            let openThere = { self.bridge(.chrome).active { front in openInFront((try? front.get()) ?? nil, nil) } }
            // Without its menu, Chrome was started for the profile's folder and is given a moment to open the window.
            guard place.menuTitle != nil else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: openThere)
                return
            }
            self.awaitProfile(place) { arrived in
                arrived ? openThere() : completion(.failure(ChromeProfiles.SwitchError.unavailable))
            }
        }
    }

    /// Waits until Chrome's Profiles menu checks `place`, which it does once that profile's window is in front.
    private func awaitProfile(_ place: BrowserProfile, attempt: Int = 0, completion: @escaping (Bool) -> Void) {
        chromeProfiles.read { [weak self] state in
            if let state, let current = state.current, state.profiles.indices.contains(current),
               state.profiles[current].id == place.id {
                return completion(true)
            }
            guard let self, attempt < 15 else { return completion(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.awaitProfile(place, attempt: attempt + 1, completion: completion)
            }
        }
    }

    /// Sorts the front window's loose tabs into named groups: Apple Intelligence picks the topics on this Mac, and
    /// Tab Scout's extension makes the groups, since Chrome lets only extensions do that. In Zen the extension makes
    /// folders instead, out of the loose tabs of the space in front.
    private func groupTabs() {
        let browser = lastBrowser
        // Tabs are listed front window first.
        guard let windowID = frontWindow(of: browser) else {
            footer.stringValue = "Open a \(browser.name) window to group its tabs"
            return
        }
        acting = true
        searchField.isEnabled = false
        retryButton.isEnabled = false
        footer.stringValue = "Grouping tabs..."
        // Hidden at once like any action; grouping takes a few seconds, and a failure brings the palette back.
        panel.orderOut(nil)
        let started = DispatchTime.now()
        let finish: (Result<Int, Error>) -> Void = { [weak self] result in
            guard let self else { return }
            Timing.log("group", since: started)
            self.acting = false
            self.searchField.isEnabled = true
            self.retryButton.isEnabled = true
            let reopen = { (message: String) in
                self.emptyLabel.stringValue = ""
                self.footer.stringValue = message
                self.footer.toolTip = message
                self.panel.makeKeyAndOrderFront(nil)
                self.panel.makeFirstResponder(self.searchField)
            }
            switch result {
            case .success(let made) where made > 0:
                // Grouping moves tabs, so the listed positions are out of date.
                self.stores[browser]?.invalidate()
                self.dismiss(restoreFocus: false)
                self.stores[browser]?.prewarm()
            case .success: reopen(browser == .zen ? "No loose tabs in this space belong together" : "No tabs in this window belong together")
            case .failure(ChromeExtensionLink.LinkError.notConnected), .failure(ChromeExtensionLink.LinkError.windowNotFound):
                // Chrome is open, so with no profile connected the extension is gone; the setup window offers it again.
                if self.chromeLink.connectedProfiles == 0 { self.chromeExtensionAdded = false }
                self.dismiss(restoreFocus: false)
                self.showSetup(nil)
            case .failure(BridgeError.foldersOff):
                // Zen has not let the extension make folders; the setup window says which setting does.
                self.dismiss(restoreFocus: false)
                self.showSetup(nil)
            case .failure(let error): reopen(self.describe(error, browser))
            }
        }
        if browser.usesExtension {
            firefoxLink.perform("tabs", ["windowId": windowID], in: browser) { [weak self] result in
                guard let self else { return }
                switch result {
                case .failure(let error): finish(.failure(error))
                case .success(let reply):
                    let listed = (reply["tabs"] as? [[String: Any]] ?? []).compactMap(GroupableTab.init(json:))
                    let window = reply["windowId"] as? Int ?? windowID
                    self.grouper.plan(listed) { groups in
                        guard !groups.isEmpty else { return finish(.success(0)) }
                        let planned: [[String: Any]] = groups.map { ["title": $0.title, "tabIds": $0.tabIDs] }
                        // Zen pins each tab and animates each folder into its sidebar, so this takes longer than a list.
                        self.firefoxLink.perform("group", ["windowId": window, "groups": planned], in: browser, timeout: 20) { made in
                            finish(made.map { $0["grouped"] as? Int ?? 0 })
                        }
                    }
                }
            }
            return
        }
        chromeLink.tabs(inWindow: windowID) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error): finish(.failure(error))
            case .success(let window):
                self.grouper.plan(window.tabs) { groups in
                    guard !groups.isEmpty else { return finish(.success(0)) }
                    self.chromeLink.group(groups, in: window, completion: finish)
                }
            }
        }
    }

    /// The tab on screen when it is empty, such as the Start Page; pages chosen in the palette open there.
    private var blankActiveTab: BrowserTab? {
        activeTab.flatMap { $0.isBlank && $0.browser == lastBrowser ? $0 : nil }
    }

    /// Logs which of the listed tabs was picked and, every few picks, relearns the ranking weights in the
    /// background. Learned weights are adopted only when they rank recent picks at least as well as the standard ones.
    private func learnRanking(typed: String, shown: [RankingFeatures], chosen: Int) {
        let query = AssistantPrompt.question(in: typed) ?? typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let impression = RankingImpression(typed: !query.isEmpty, shown: shown, chosen: chosen) else { return }
        learning.update { $0.ranking.record(impression) }
        updateRankingItem()
        guard learning.state.ranking.needsTraining, !training else { return }
        training = true
        let log = learning.state.ranking
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let started = DispatchTime.now()
            let weights = RankTrainer.improve(log)
            DispatchQueue.main.async {
                guard let self else { return }
                Timing.log("ranking training", since: started)
                self.training = false
                self.learning.update { $0.ranking.adopt(weights) }
                self.updateRankingItem()
            }
        }
    }

    private func updateRankingItem() {
        let log = learning.state.ranking
        let quality = RankTrainer.evaluate(log.impressions, weights: log.weights)
        guard quality.picks > 0 else {
            rankingItem?.title = "Ranking learns from your picks"
            settingsModel.ranking = rankingItem?.title ?? ""
            return
        }
        rankingItem?.title = String(format: "Ranking: your pick was first in %.0f%% of %d", quality.firstChoice * 100, quality.picks)
            + (log.isPersonalized ? ", personalized" : "")
        settingsModel.ranking = rankingItem?.title ?? ""
    }

    private func rememberChoice(_ row: SearchRow, typed: String, offeredTabs: Bool) {
        let target: String? = switch row {
        case .previousTab(let tab), .tab(let tab): HistoryIdentity.url(tab.url)
        case .history(let visit): HistoryIdentity.url(visit.url)
        // Searching the typed text while tabs were offered teaches Enter to do that next time.
        case .newTab(.search), .newTab(.url): offeredTabs ? QueryAffinity.newTab : nil
        default: nil
        }
        // A "?" request is remembered without the "?", so the same words typed later lead to the same page.
        let input = AssistantPrompt.question(in: typed) ?? typed
        if let target { learning.update { $0.affinity.record(input: input, target: target, at: Date()) } }
        switch row {
        case .previousTab(let tab), .tab(let tab): historyStore.recordVisit(url: tab.url, title: tab.displayTitle)
        case .history(let visit): historyStore.recordVisit(url: visit.url, title: visit.title)
        default:
            if let destination = row.destination {
                switch destination {
                case .defaultPage: break
                case .search(let query): historyStore.recordSearch(query: query)
                case .url(let url): historyStore.recordVisit(url: url, title: url)
                }
            }
        }
        reloadHistory()
    }

    private func dismiss(restoreFocus: Bool) {
        requestID += 1
        pendingActivation = nil
        newTabFirst = false
        // A profile swiped to just before closing is still switched to.
        if let pending = profileSwitch {
            pending.cancel()
            profileSwitch = nil
            switchProfile(to: profileSwipe.target)
        }
        keepPanelUntil = nil
        listFrozen = false
        activeOverride = nil
        awaitingProfileTabs = false
        notice = nil
        carrying = false
        carryHint = false
        closeSweep()
        closeHistory(refreshing: false)
        results.alphaValue = 1
        showProfiles(nil)
        if !preview { googleSuggestions.cancel() }
        remoteSuggestions = []
        resetAssistant()
        panel.orderOut(nil)
        clearResults()
        searchField.stringValue = ""
        loading = false
        if restoreFocus, let app = returnApp, app.processIdentifier != getpid() { app.activate(options: []) }
        returnApp = nil
    }

    private func clearResults() {
        tabs = []
        activeTab = nil
        previousTab = nil
        focusOrder = []
        tabDwell = [:]
        relatedTabs = [:]
        tabTransition = [:]
        tabTimeOfDay = [:]
        shownFeatures = [:]
        similarWords = [:]
        mentions = [:]
        rows = []
        searchIndex = TabSearchIndex([])
        openTabs = OpenTabLookup([])
        snapshots = [:]
        windowNumbers = [:]
        ready = false
        table?.reloadData()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // Shift may have been let go while the palette was hidden, such as after Shift+Enter failed.
        guard notification.object as? NSWindow === panel else { return }
        holdShift(ResultKeyboard.holdsShiftAlone(NSEvent.modifierFlags))
    }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === panel, panel.isVisible else { return }
        // Chrome takes keyboard focus as it raises a profile's window; the palette stays and takes it back.
        if let until = keepPanelUntil, Date() < until {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.panel.isVisible, !self.panel.isKeyWindow else { return }
                self.panel.makeKeyAndOrderFront(nil)
            }
            return
        }
        guard !loading, !acting else { return }
        dismiss(restoreFocus: false)
    }

    func windowWillClose(_ notification: Notification) {
        // Closing the setup window gives up on adding the Chrome extension.
        guard notification.object as? NSWindow === settingsWindow else { return }
        chromeProfilesBeforeAdding = nil
        addingExtension = nil
    }

    @objc private func toggleCapture(_ sender: Any?) {
        enabled.toggle()
        pauseItem.state = enabled ? .on : .off
        syncSettings()
    }

    @objc private func toggleGoogle(_ sender: Any?) {
        guard !preview else { return }
        let enable = !googleEnabled
        if enable {
            let alert = NSAlert()
            alert.messageText = "Enable Google Suggestions?"
            alert.informativeText = "Eligible typed search text will be sent to Google for suggestions. Local history is not sent. These are generic suggestions, not signed-in Google account predictions. Searches still use Safari's configured search engine."
            alert.addButton(withTitle: "Enable")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        UserDefaults.standard.set(enable, forKey: "GoogleSuggestionsEnabled")
        syncSettings()
        googleSuggestions.clearCache()
        remoteSuggestions = []
        if panel.isVisible {
            if ready { updateRows(preserveSelection: true) }
            requestSuggestions()
        }
    }

    /// Dresses the palette and Settings for Christmas, or back. A preview shows it without keeping the choice.
    private func setChristmas(_ wanted: Bool) {
        christmas = wanted
        ornaments.forEach { $0.isHidden = !wanted }
        syncSettings()
    }

    @objc private func toggleSafariHistory(_ sender: Any?) {
        guard !preview else { return }
        let enable = !safariHistoryEnabled
        UserDefaults.standard.set(enable, forKey: "SafariHistoryEnabled")
        syncSettings()
        if !enable { favicons.useLocalIcons([:]) }
        reimportHistory()
    }

    private func setHistoryProfile(_ id: String, enabled: Bool) {
        guard !preview else { return }
        var excluded = Self.excludedProfiles
        if enabled { excluded.remove(id) } else { excluded.insert(id) }
        UserDefaults.standard.set(excluded.sorted(), forKey: "ExcludedHistoryProfiles")
        syncSettings()
        historyStore.discardImported()
        reimportHistory()
    }

    /// Removes imported results immediately, so a denied or superseded read cannot leave them visible, and reads
    /// history again.
    private func reimportHistory() {
        historyIndex = HistorySearchIndex(.empty)
        indexedHistory = nil
        historyLoaded = false
        historyError = nil
        if ready && panel.isVisible { updateRows(preserveSelection: true) }
        updateSetup()
        reloadHistory()
    }

    /// Runs after each import of other browser profiles, before the history it read is indexed.
    private func didImport(_ found: BrowserImport) {
        // History turned off while it was being read.
        guard safariHistoryEnabled else { return }
        historyProfiles = found.profiles
        unreadableProfiles = found.failed
        syncSettings()
        if favicons.useLocalIcons(found.icons), ready, panel.isVisible, table.numberOfRows > 0 {
            table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<table.numberOfRows), columnIndexes: IndexSet(integer: 0))
        }
    }

    @objc private func togglePageText(_ sender: Any?) {
        guard !preview else { return }
        let enable = !pageTextEnabled
        if enable {
            let alert = NSAlert()
            alert.messageText = "Search Page Text?"
            alert.informativeText = "Tab Scout will read the visible text of Safari and Chrome pages after you have looked at them for a few seconds, so typing finds tabs that mention your words. The text stays in memory on this Mac: it is never saved or sent, and is dropped when a tab closes or this option is turned off. Pages you have not viewed are not read. Chrome pages are read only once View > Developer > Allow JavaScript from Apple Events is on in Chrome."
            alert.addButton(withTitle: "Enable")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        UserDefaults.standard.set(enable, forKey: "PageTextEnabled")
        syncSettings()
        if enable {
            pageTextUnavailable = []
            if let current = focusTracker.current { readPageText(current) }
        } else {
            pageText.removeAll()
            pageTextQueue.removeAll()
        }
    }

    @objc private func clearHistory(_ sender: Any?) {
        guard !preview else { return }
        let alert = NSAlert()
        alert.messageText = "Clear Tab Scout History?"
        alert.informativeText = "This removes searches and tab choices saved by Tab Scout, and everything it learned from them. Safari's browsing history is not changed."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        historyStore.clearLocal()
        learning.clear()
        pageText.removeAll()
        updateRankingItem()
        googleSuggestions.clearCache()
        remoteSuggestions = []
        reloadHistory()
    }

    @objc private func toggleLogin(_ sender: Any?) {
        guard !preview else { return }
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not change login settings"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        syncSettings()
    }

    // MARK: - Settings

    /// Opens Settings on Setup while Cmd+T still needs something, otherwise where it was left.
    @objc private func showSettings(_ sender: Any?) {
        openSettings(on: nil)
    }

    /// Setup is a page of Settings; the first launch, and anything that finds a step undone, opens it there.
    @objc private func showSetup(_ sender: Any?) {
        openSettings(on: .setup)
    }

    private func openSettings(on page: SettingsPage?) {
        if panel?.isVisible == true { dismiss(restoreFocus: false) }
        let fresh = settingsWindow == nil
        if fresh { buildSettings() }
        syncSettings()
        syncPlaces(note: nil)
        reloadPlaces()
        updateSetup(force: true)
        if let page { settingsModel.page = page }
        else if !settingsModel.ready && !preview && (fresh || settingsWindow?.isVisible != true) { settingsModel.page = .setup }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func buildSettings() {
        settingsModel.version = versionText
        settingsModel.placeSettings = placeSettings
        settingsModel.actions = SettingsModel.Actions(
            setCapture: { [weak self] wanted in
                guard let self else { return }
                if wanted != self.enabled { self.toggleCapture(nil) } else { self.syncSettings() }
            },
            setLogin: { [weak self] wanted in
                guard let self else { return }
                if wanted != (SMAppService.mainApp.status == .enabled) { self.toggleLogin(nil) } else { self.syncSettings() }
            },
            setGoogle: { [weak self] wanted in
                guard let self else { return }
                if wanted != self.googleEnabled { self.toggleGoogle(nil) }
                self.syncSettings()
            },
            setHistory: { [weak self] wanted in
                guard let self else { return }
                if wanted != self.safariHistoryEnabled { self.toggleSafariHistory(nil) }
                self.syncSettings()
            },
            setHistorySource: { [weak self] id, wanted in self?.setHistoryProfile(id, enabled: wanted) },
            setPageText: { [weak self] wanted in
                guard let self else { return }
                if wanted != self.pageTextEnabled { self.togglePageText(nil) }
                self.syncSettings()
            },
            setChristmas: { [weak self] wanted in self?.setChristmas(wanted) },
            clearHistory: { [weak self] in self?.clearHistory(nil) },
            runSetupStep: { [weak self] step in self?.runSetupStep(step) },
            openSearch: { [weak self] in
                self?.settingsWindow?.orderOut(nil)
                self?.showSearch(nil)
            },
            reloadPlaces: { [weak self] in self?.reloadPlaces() },
            placesChanged: { [weak self] settings in self?.placesChanged(settings) })
        let hosting = NSHostingController(rootView: SettingsView(model: settingsModel))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Tab Scout Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.toolbar = NSToolbar(identifier: "Settings")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 780, height: 640))
        window.setFrameAutosaveName("TabScoutSettings")
        if window.frame.origin == .zero { window.center() }
        settingsWindow = window
    }

    /// Fills the settings window in from what Tab Scout is doing now.
    private func syncSettings() {
        let model = settingsModel
        model.objectWillChange.send()
        model.capture = enabled
        model.login = SMAppService.mainApp.status == .enabled
        model.google = googleEnabled
        model.history = safariHistoryEnabled
        model.pageText = pageTextEnabled
        model.christmas = christmas
        let excluded = Self.excludedProfiles
        model.historySources = historyProfiles.map { profile in
            SettingsModel.HistorySource(id: profile.id, name: profile.name, browser: profile.kind.rawValue,
                                        enabled: !excluded.contains(profile.id),
                                        unavailable: unreadableProfiles.contains(profile.id)
                                            || (profile.id == HistoryProfile.safariID && historyError != nil))
        }
        model.historyNote = historyProfiles.isEmpty ? (historyLoaded ? "No browser profiles found." : "Looking for profiles…") : nil
    }

    private func syncPlaces(note: String?) {
        settingsModel.places = knownPlaces
        settingsModel.placesNote = note
    }

    /// Reads Chrome's profiles and Zen's spaces again for the settings window.
    private func reloadPlaces() {
        if preview {
            let menu = ["Personal", "Work", "Side project"].enumerated().map { ProfileMenuItem(title: $0.element, checked: $0.offset == 0) }
            knownPlaces = BrowserSpaces.combine(safari: true, chrome: ProfileMenu.state(menu: menu, local: [], lastUsed: nil),
                                                chromeRunning: true, others: [.firefox, .zen], front: .safari).profiles
            return syncPlaces(note: nil)
        }
        readPlaces { [weak self] state, spaces in
            guard let self else { return }
            let running = self.isRunning(.chrome)
            // While Chrome is closed, the profiles it had when last read stay listed.
            let kept = self.knownPlaces.filter { $0.browser == .chrome }
            let closed = state == nil && !running && !kept.isEmpty
            self.knownPlaces = BrowserSpaces.combine(safari: true, chrome: closed ? ProfileState(profiles: kept, current: nil) : state,
                                                     chromeRunning: running || closed, others: self.extensionPlaces, spaces: spaces,
                                                     front: .safari).profiles
            self.syncPlaces(note: closed ? "Chrome is closed; its profiles are listed as they were when last read."
                            : running ? nil : "Open Chrome to list its profiles here.")
        }
    }

    private func placesChanged(_ settings: PlaceSettings) {
        placeSettings = settings
        if !preview { settings.save(to: .standard) }
        // The palette builds its places afresh next time, with the new colors and swipe.
        if panel?.isVisible != true { showProfiles(nil) }
    }

    private func setupTitle(_ step: SetupStep) -> String {
        switch step {
        case .keyboard: return controlPermissionName
        case .safari: return "Safari"
        case .chrome: return "Google Chrome"
        case .chromeExtension: return "Chrome Extension (Optional)"
        case .firefox: return "Firefox (Optional)"
        case .zen: return "Zen (Optional)"
        case .history: return "Browser History (Optional)"
        }
    }

    private func setupAction(_ step: SetupStep) -> String {
        switch step {
        case .keyboard: return "Open Settings"
        case .safari, .chrome: return "Allow Access"
        case .chromeExtension: return chromeExtensionAdded ? "Add to Profile" : "Add to Chrome"
        case .firefox: return extensionAdded(.firefox) ? "Add Again" : "Add to Firefox"
        case .zen: return extensionAdded(.zen) ? "Add Again" : "Add to Zen"
        case .history: return safariHistoryEnabled ? "Open Settings" : "Turn On"
        }
    }

    private func runSetupStep(_ step: SetupStep) {
        guard !preview else { return }
        switch step {
        case .keyboard: showKeyboardGuide()
        case .safari: requestAccess(.safari)
        case .chrome: requestAccess(.chrome)
        case .chromeExtension: addChromeExtension()
        case .firefox: addFirefoxExtension(to: .firefox)
        case .zen: addFirefoxExtension(to: .zen)
        case .history: if safariHistoryEnabled { openHistorySettings() } else { toggleSafariHistory(nil) }
        }
    }

    /// Runs every two seconds. Notes when Tab Scout's Chrome extension connects even while the window is closed,
    /// because an extension that connected once counts as added while Chrome is closed.
    private func updateSetup(force: Bool = false) {
        guard !preview else {
            // Sample steps, so the Setup page can be looked at without asking macOS for anything.
            let states: [SetupStep: (SetupState, String)] = [.keyboard: (.done, "Allowed"), .safari: (.done, "Allowed"),
                .chrome: (.needed, "Needed for Chrome tabs"), .chromeExtension: (.optional, "Lets `group, `ungroup and `mute work in Chrome"),
                .firefox: (.optional, "Lets Cmd+T search Firefox's tabs, through Tab Scout's extension"),
                .zen: (.done, "Added; Cmd+T searches Zen's tabs, and `group sorts them into folders"),
                .history: (.done, "Allowed; 3 of 3 profiles used")]
            settingsModel.setup = SetupStep.allCases.compactMap { step in
                states[step].map { SettingsModel.SetupItem(id: step, title: setupTitle(step), detail: $0.1, state: $0.0, action: setupAction(step)) }
            }
            settingsModel.setupStatus = "Cmd+T needs the steps below"
            return
        }
        let connected = chromeLink.connectedProfiles
        if connected > 0 { chromeExtensionAdded = true }
        if let before = chromeProfilesBeforeAdding, connected > before {
            // Back from Chrome to show the step done.
            chromeProfilesBeforeAdding = nil
            NSApp.activate(ignoringOtherApps: true)
            settingsModel.page = .setup
            settingsWindow?.makeKeyAndOrderFront(nil)
        }
        guard force || settingsWindow?.isVisible == true else { return }
        var steps: [SetupStep: SettingsModel.SetupItem] = [:]
        func showStep(_ step: SetupStep, _ state: SetupState, _ text: String) {
            steps[step] = SettingsModel.SetupItem(id: step, title: setupTitle(step), detail: text, state: state, action: setupAction(step))
        }
        // Checking trust registers the executable with macOS. Preview builds must not do that.
        let trusted = AXIsProcessTrusted()
        showStep(.keyboard, !trusted ? .needed : eventTap == nil ? .problem : .done,
                 !trusted ? "Required for Cmd+T in your browsers" : eventTap == nil ? "Access granted; shortcut unavailable" : "Allowed")
        for browser in Browser.allCases where browser.usesExtension {
            // A browser that is not installed has no row.
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) != nil else { continue }
            let step = extensionStep(browser)
            showStep(SetupStep(browser), step.state, step.text)
            steps[SetupStep(browser)]?.help = step.help
        }
        for browser in Browser.allCases where !browser.usesExtension {
            // Access is otherwise known only once Tab Scout has read the browser, but macOS can tell without asking.
            if !allowedBrowsers.contains(browser) && !deniedBrowsers.contains(browser) && isRunning(browser) {
                switch automationAllowed(browser) {
                case true?: allowedBrowsers.insert(browser); stores[browser]?.prewarm()
                case false?: deniedBrowsers.insert(browser)
                case nil: break
                }
            }
            let (state, text) = accessState(browser)
            showStep(SetupStep(browser), state, text)
        }
        let chromeInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Browser.chrome.bundleID) != nil
        let extensionHelp = chromeProfilesBeforeAdding == nil ? nil
            : "On Chrome's Extensions page, turn on Developer mode at the top right, then drag the ChromeExtension folder shown in Finder onto the page, or click Load unpacked and choose it. This step ticks itself off when the extension connects."
        let profiles = connected > 0 ? " to \(connected) Chrome profile\(connected == 1 ? "" : "s")" : ""
        if !chromeInstalled {
            showStep(.chromeExtension, .unavailable, "Needs Google Chrome")
        } else if chromeProfilesBeforeAdding != nil && chromeExtensionAdded {
            showStep(.chromeExtension, .done, "Added\(profiles); drag the folder into another profile's Extensions page")
        } else if chromeProfilesBeforeAdding != nil {
            showStep(.chromeExtension, .waiting, "In Chrome, turn on Developer mode and drag the folder from Finder onto the page")
        } else if chromeExtensionAdded {
            showStep(.chromeExtension, .done, "Added\(profiles); type `group, `ungroup or `mute in the palette")
        } else {
            showStep(.chromeExtension, .optional, "Lets `group, `ungroup and `mute work in Chrome")
        }
        let included = historyProfiles.filter { !Self.excludedProfiles.contains($0.id) }.count
        showStep(.history, !safariHistoryEnabled ? .optional : !historyLoaded ? .waiting : historyError != nil ? .problem : .done,
                 !safariHistoryEnabled ? "Off; ranks tabs with your browsers' history" : !historyLoaded ? "Checking..."
                 : historyError != nil ? "Unavailable; local choices still work"
                 : historyProfiles.count > 1 ? "Allowed; \(included) of \(historyProfiles.count) profiles used" : "Allowed")
        steps[.chromeExtension]?.actionEnabled = chromeInstalled
        steps[.chromeExtension]?.help = extensionHelp
        steps[.history]?.help = historyError?.localizedDescription
        for browser in requestingAccess { steps[SetupStep(browser)]?.actionEnabled = false }
        let ready = trusted && !allowedBrowsers.isEmpty && eventTap != nil
        if ready { setupProblem = nil }
        let model = settingsModel
        let items = SetupStep.allCases.compactMap { steps[$0] }
        if model.setup != items { model.setup = items }
        if model.ready != ready { model.ready = ready }
        let status = setupProblem?.text ?? (ready ? "Press Cmd+T in your browser" : "Cmd+T needs the steps below")
        if model.setupStatus != status { model.setupStatus = status }
        if model.setupStatusHelp != setupProblem?.help { model.setupStatusHelp = setupProblem?.help }
    }

    /// How far Tab Scout's extension is in a browser reached through it, for the Setup page.
    private func extensionStep(_ browser: Browser) -> (state: SetupState, text: String, help: String?) {
        let name = browser.name
        if connectedExtensions.contains(browser) {
            let outdated = firefoxLink.versions(in: browser).contains { $0 != FirefoxExtension.version }
            if outdated { return (.problem, "Added, but an older version; add it again to update it", nil) }
            guard browser == .zen else { return (.done, "Added; Cmd+T searches \(name)'s tabs", nil) }
            // Zen has folders where other browsers have tab groups, and lets an extension make them only with a
            // setting of its own turned on. The setting is the person's to change; this row only says so.
            if firefoxLink.makesFolders(in: .zen) { return (.done, "Added; Cmd+T searches Zen's tabs, and `group sorts them into folders", nil) }
            return (.done, "Added; Cmd+T searches Zen's tabs. For `group, set extensions.experiments.enabled to true in about:config, then restart Zen",
                    "Zen gives extensions no way to make its folders, so Tab Scout's carries a small piece that asks Zen's own folder code, and Zen runs such a piece only with that setting on. The setting lets any extension you add from a file do the same, so add only ones you trust. Everything except `group and `ungroup works without it.")
        }
        if addingExtension == browser {
            let signed = Self.package(for: browser).flatMap { try? Data(contentsOf: $0) }.map(FirefoxExtension.isSigned) ?? false
            if signed { return (.waiting, "\(name) asks whether to add Tab Scout; click Add there", nil) }
            if browser == .zen {
                // Zen takes an unsigned extension once its own setting allows it; Firefox never does.
                return (.waiting, "Zen asks whether to add Tab Scout; click Add there. If it says the add-on is not verified, set xpinstall.signatures.required to false in about:config, then click Add to Zen again",
                        "Tab Scout's extension is not signed by Mozilla, and Zen adds unsigned extensions only with that setting off. This step ticks itself off when the extension connects.")
            }
            return (.waiting, "In Firefox, click Load Temporary Add-on and choose the file shown in Finder",
                    "Firefox adds for good only extensions Mozilla has signed, and this copy of Tab Scout's is not. Loaded from about:debugging it works until Firefox quits. docs/NATIVE_COMPANION.md says how to have it signed.")
        }
        if extensionAdded(browser) {
            return isRunning(browser) ? (.problem, "Not connected; turn Tab Scout on in \(name)'s add-ons, or add it again", nil)
                : (.done, "Added; connects when \(name) opens", nil)
        }
        return (.optional, "Lets Cmd+T search \(name)'s tabs, through Tab Scout's extension", nil)
    }

    /// Tab Scout's extension as `browser` adds it. Zen's package also carries the piece that makes folders, which
    /// Firefox would refuse the whole extension for.
    private static func package(for browser: Browser) -> URL? {
        Bundle.main.url(forResource: browser == .zen ? "ZenExtension" : "FirefoxExtension", withExtension: "xpi")
    }

    /// Firefox and Zen list their tabs only to extensions, so Tab Scout needs its own in each. The browser asks
    /// about adding it in its own window, and nothing is added until the person agrees there. The step ticks itself
    /// off when the extension connects.
    private func addFirefoxExtension(to browser: Browser) {
        let alert = NSAlert()
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "TabScoutFirefoxHost"), let package = Self.package(for: browser),
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) else {
            alert.messageText = "The \(browser.name) extension is missing from this copy of Tab Scout"
            alert.informativeText = "Rebuild the app using build.sh."
            alert.runModal()
            return
        }
        do {
            // The browser starts the helper for the extension only once this tells it where the helper is.
            try FirefoxHostManifest.install(helper: helper)
        } catch {
            alert.messageText = "Tab Scout could not set up its \(browser.name) extension"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return
        }
        addingExtension = browser
        updateSetup()
        let signed = (try? Data(contentsOf: package)).map(FirefoxExtension.isSigned) ?? false
        if signed || browser == .zen {
            // Opening the package makes the browser ask whether to add it.
            NSWorkspace.shared.open([package], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        } else if let page = URL(string: "about:debugging#/runtime/this-firefox") {
            NSWorkspace.shared.activateFileViewerSelecting([package])
            NSWorkspace.shared.open([page], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func accessState(_ browser: Browser) -> (SetupState, String) {
        if allowedBrowsers.contains(browser) { return (.done, "Allowed") }
        if requestingAccess.contains(browser) { return (.waiting, "Requesting access...") }
        if deniedBrowsers.contains(browser) { return (.problem, "Not allowed; check Automation settings") }
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) == nil { return (.unavailable, "Not installed") }
        return (.needed, "Needed for \(browser.name) tabs")
    }

    /// Whether macOS lets Tab Scout script a running browser, asked without prompting; nil when the user has not
    /// been asked yet or the browser is not running.
    private func automationAllowed(_ browser: Browser) -> Bool? {
        guard let target = NSAppleEventDescriptor(bundleIdentifier: browser.bundleID).aeDesc else { return nil }
        switch AEDeterminePermissionToAutomateTarget(target, AEEventClass(typeWildCard), AEEventID(typeWildCard), false) {
        case noErr: return true
        case OSStatus(errAEEventNotPermitted): return false
        default: return nil
        }
    }

    /// Opens the keyboard permission's list with the drag guide beside it. After a rebuild macOS can keep an old
    /// entry that looks allowed but no longer counts, so then the guide asks to replace it.
    private func showKeyboardGuide() {
        guard let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        guard eventTap == nil else { NSWorkspace.shared.open(pane); return }
        let stale = !preview && AXIsProcessTrusted() && eventTap == nil
        let request = SettingsDragGuide.Request(
            title: stale ? "Add Tab Scout again" : "Drag Tab Scout into the list",
            detail: stale ? "macOS no longer honors the Tab Scout in the list. Remove it with −, then drag this icon in."
                : "Or turn on Tab Scout if it is listed already. Cmd+T works as soon as it is on.",
            isDone: { [weak self] in
                guard let self, !self.preview else { return false }
                self.installTapIfAllowed()
                return self.eventTap != nil
            })
        dragGuide.show(request, pane: pane) { [weak self] in self?.returnToSetup() }
    }

    /// Opens the Full Disk Access list with the drag guide beside it, and reads history again once it is granted.
    private func showFullDiskAccessGuide() {
        guard let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        let request = SettingsDragGuide.Request(
            title: "Drag Tab Scout into the list",
            detail: "Or turn on Tab Scout if it is listed already. History is read as soon as it is on.",
            isDone: { HistoryStore.canReadSafariHistory() })
        dragGuide.show(request, pane: pane) { [weak self] in
            self?.reimportHistory()
            self?.returnToSetup()
        }
    }

    /// Back from System Settings to show the step done.
    private func returnToSetup() {
        updateSetup(force: true)
        NSApp.activate(ignoringOtherApps: true)
        settingsModel.page = .setup
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func openHistorySettings() {
        let alert = NSAlert()
        alert.messageText = "Browser History Access"
        alert.informativeText = "macOS protects browser history with Full Disk Access, a broad permission. Tab Scout reads the history of every Safari, Chrome, Firefox and Zen profile locally, never sends it to Google, and can leave out any profile under Settings > Browser History. System Settings opens on Full Disk Access with Tab Scout's icon below it to drag into the list. Tab search and local choices work without this permission."
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        showFullDiskAccessGuide()
    }

    /// Chrome lets only extensions make tab groups, so grouping needs Tab Scout's own, added once to each profile.
    /// Chrome adds extensions only from its store or by hand, so this opens Chrome's Extensions page and shows the
    /// extension's folder in Finder to drag there. The step ticks itself off when the extension connects.
    private func addChromeExtension() {
        let alert = NSAlert()
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "TabScoutChromeHost"),
              let folder = Bundle.main.url(forResource: "ChromeExtension", withExtension: nil) else {
            alert.messageText = "Chrome grouping is missing from this copy of Tab Scout"
            alert.informativeText = "Rebuild the app using build.sh."
            alert.runModal()
            return
        }
        do {
            // Chrome starts the helper for the extension only once this tells it where the helper is.
            try ChromeHostManifest.install(helper: helper)
        } catch {
            alert.messageText = "Tab Scout could not set up Chrome grouping"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return
        }
        chromeProfilesBeforeAdding = chromeLink.connectedProfiles
        updateSetup()
        NSWorkspace.shared.activateFileViewerSelecting([folder])
        bridge(.chrome).open(.url("chrome://extensions/"), windowID: tabs.first { $0.browser == .chrome }?.windowID ?? 0) { _ in }
    }

    /// Opens the browser and reads its tabs, which makes macOS ask for Automation access the first time.
    private func requestAccess(_ browser: Browser) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) else { return updateSetup() }
        setupProblem = nil
        requestingAccess.insert(browser)
        updateSetup()
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard error == nil else {
                    self.requestingAccess.remove(browser)
                    self.setupProblem = ("Could not open \(browser.name)", error?.localizedDescription)
                    self.updateSetup()
                    return
                }
                self.bridge(browser).list { [weak self] result in
                    guard let self else { return }
                    self.requestingAccess.remove(browser)
                    switch result {
                    case .success:
                        self.allowedBrowsers.insert(browser)
                        self.deniedBrowsers.remove(browser)
                        self.stores[browser]?.prewarm()
                        self.updateSetup()
                    case .failure(let error):
                        if case BridgeError.permission = error { self.deniedBrowsers.insert(browser) }
                        self.setupProblem = ("Check Automation settings", self.describe(error, browser))
                        self.updateSetup()
                    }
                    NSApp.activate(ignoringOtherApps: true)
                    self.settingsWindow?.makeKeyAndOrderFront(nil)
                }
            }
        }
    }
}

@main
struct TabScoutMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
