// AI Kill Switch: one menu bar app for the VPN kill switch and AI process control (Turn Off All, Orca sleep, cleanup after quitting).
import Cocoa
import ServiceManagement
import SwiftUI
import UserNotifications

// MARK: - Dialog helpers

/// A modal alert from a menu bar app can open behind other apps' windows (macOS may ignore the
/// activation request). Hidden, it still blocks every click in the app, so keep it on top.
func raise(_ alert: NSAlert) {
    NSApp.activate()
    alert.layout()
    let window = alert.window
    if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
        let area = screen.visibleFrame
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2,
                                      y: area.midY - window.frame.height / 2))
    }
    // Choose the display before AppKit applies its above-center dialog placement.
    window.center()
    window.level = .modalPanel
    window.orderFrontRegardless()
}

/// Asks for a number of minutes (1...max). Returns nil on Cancel or bad input.
func askMinutes(_ title: String, _ text: String, max: Int) -> Int? {
    askNumber(title, text, unit: "minutes", max: max)
}

/// Asks for a whole number (1...max) of `unit`. Returns nil on Cancel or bad input.
func askNumber(_ title: String, _ text: String, unit: String, max: Int) -> Int? {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
    field.placeholderString = unit
    alert.accessoryView = field
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = field
    raise(alert)
    guard alert.runModal() == .alertFirstButtonReturn,
          let n = Int(field.stringValue.trimmingCharacters(in: .whitespaces)), n >= 1, n <= max else { return nil }
    return n
}

/// Native alert. The first button is the default (Return); a button titled "Cancel" also answers Esc.
func ask(_ title: String, _ text: String, buttons: [String], icon: NSImage? = nil,
         style: NSAlert.Style = .informational) -> String {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    alert.alertStyle = style
    if let icon { alert.icon = icon }
    for b in buttons { alert.addButton(withTitle: b) }
    raise(alert)
    let i = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    return (i >= 0 && i < buttons.count) ? buttons[i] : "Cancel"
}

func bulletList(_ items: [String], limit: Int = 8) -> String {
    var lines = items.prefix(limit).map { "• " + $0 }
    if items.count > limit { lines.append("…and \(items.count - limit) more") }
    return lines.joined(separator: "\n")
}

func names(_ list: Any?, key: String = "name") -> [String] {
    (list as? [[String: Any]] ?? []).compactMap { $0[key].map { "\($0)" } }
}

// MARK: - Process details window (scrollable, always closable)

final class ProcessWindow: NSObject {
    let window: NSPanel
    let textView: NSTextView

    override init() {
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
                         styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        window.title = "AI Processes"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.minSize = NSSize(width: 520, height: 300)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        textView = NSTextView()
        textView.isEditable = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isHorizontallyResizable = true
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = textView
        let refresh = NSButton(title: "Refresh", target: nil, action: nil)
        let close = NSButton(title: "Close", target: nil, action: nil)
        close.keyEquivalent = "\u{1b}"
        refresh.keyEquivalent = "r"
        refresh.keyEquivalentModifierMask = [.command]
        for b in [refresh, close] { b.bezelStyle = .rounded; b.translatesAutoresizingMaskIntoConstraints = false }
        let content = NSView()
        [scroll, refresh, close].forEach(content.addSubview)
        window.contentView = content
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: close.topAnchor, constant: -10),
            close.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            close.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            refresh.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -8),
            refresh.centerYAnchor.constraint(equalTo: close.centerYAnchor),
        ])
        super.init()
        refresh.target = self; refresh.action = #selector(reload)
        close.target = self; close.action = #selector(closeWindow)
    }

    func show() {
        reload()
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc func reload() {
        textView.string = "Loading…"
        runTool("check-ai", ["-v"]) { [weak self] r in
            self?.textView.string = r.output.isEmpty ? "No output." : r.output
            self?.textView.scrollToBeginningOfDocument(nil)
        }
    }

    @objc func closeWindow() { window.close() }
}

// MARK: - App delegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    let store = Store()
    var statusItem: NSStatusItem!
    let popover = NSPopover()
    var updateTimer: Timer?
    var busy = false
    lazy var processWindow = ProcessWindow()
    var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = statusItem.button {
            b.target = self
            b.action = #selector(togglePopover)
            b.imagePosition = .imageLeading
            b.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        }
        // applicationDefined + own outside-click monitor: with .transient, a click on the icon
        // raced the popover's own close and the next click was swallowed.
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.delegate = self
        store.onIconChange = { [weak self] in self?.updateIcon() }
        updateIcon()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(appTerminated(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(appLaunched(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        firstRun()
        startUpdates()
    }

    /// First launch on this Mac: if the kill switch is not installed yet, offer a star once it is.
    func firstRun() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "didFirstRun") else { return }
        d.set(true, forKey: "didFirstRun")
        if !FileManager.default.fileExists(atPath: KillSwitch.path) { d.set(true, forKey: "firstInstallStarOfferPending") }
        // Recommended: launch at login. Applied once; the user can turn it off in Settings.
        if Defaults.launchAtLogin, SMAppService.mainApp.status == .notRegistered { store.setLaunchAtLogin(true) }
    }

    // MARK: menu bar icon

    /// Glyph: kill switch state (shield on, half shield paused, slashed shield off, plain shield
    /// when ks is missing); a warning triangle while something bypasses the VPN.
    /// The number is the count of live AI processes (no number: nothing running).
    func updateIcon() {
        guard let b = statusItem?.button else { return }
        var symbols: [String]
        switch store.ks.state {
        case .on: symbols = ["lock.shield.fill"]
        case .paused: symbols = ["shield.lefthalf.filled"]
        case .off: symbols = ["shield.slash"]
        default: symbols = ["shield"]
        }
        if store.direct > 0 || !store.vpn.warnings.isEmpty { symbols.append("exclamationmark.triangle.fill") }
        b.image = composite(symbols)
        b.title = store.aiTotal > 0 ? " \(store.aiTotal)" : ""
        let ks: String = {
            switch store.ks.state {
            case .on: return "kill switch on"
            case .paused: return "kill switch paused"
            case .off: return "kill switch off"
            default: return "kill switch not installed"
            }
        }()
        b.toolTip = "AI Kill Switch: \(ks) · AI processes: \(store.aiTotal)"
    }

    func composite(_ names: [String]) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        let images = names.compactMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) }
        guard !images.isEmpty else { return nil }
        let gap: CGFloat = 3
        let width = images.reduce(0) { $0 + $1.size.width } + gap * CGFloat(images.count - 1)
        let height = images.map(\.size.height).max() ?? 16
        let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for i in images {
                i.draw(in: NSRect(x: x, y: (height - i.size.height) / 2, width: i.size.width, height: i.size.height))
                x += i.size.width + gap
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    var outsideMonitor: Any?
    var keyMonitor: Any?

    @objc func togglePopover() {
        if popover.isShown { popover.performClose(nil); return }
        guard let b = statusItem.button else { return }
        // A fresh SwiftUI tree on every open: reusing one hosting controller left the popover
        // with a stale size and anchor on the second open. It is also freed on close.
        let host = NSHostingController(rootView: PopoverView(store: store, actions: PopoverActions(
            ksDisable: { [weak self] a in self?.popover.performClose(nil); self?.ksDisable(a) },
            sleepOrca: { [weak self] in self?.sleepOrca() },
            turnOffAll: { [weak self] in self?.popover.performClose(nil); self?.turnOffAll() },
            showProcesses: { [weak self] in self?.popover.performClose(nil); self?.processWindow.show() },
            cleanUp: { [weak self] in self?.cleanUp() },
            openSettings: { [weak self] in self?.popover.performClose(nil); self?.openSettings() }
        )))
        let d = UserDefaults.standard
        if d.bool(forKey: "firstInstallStarOfferPending"), store.ks.state == .on, store.ks.trialUntil == nil {
            d.removeObject(forKey: "firstInstallStarOfferPending")
            store.showStarOffer = true
        }
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        store.setPopoverOpen(true)
        NSApp.activate()
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        // Clicks in other apps close it; clicks on our own icon go to togglePopover.
        // A click on our own icon can also arrive here (the menu bar is drawn by the system), and
        // closing on mouse down would let the icon's action reopen it on mouse up. Skip those.
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            if let f = self.statusItem.button?.window?.frame, f.contains(NSEvent.mouseLocation) { return }
            self.popover.performClose(nil)
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53, self?.popover.isShown == true { self?.popover.performClose(nil); return nil }
            return e
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if let m = outsideMonitor { NSEvent.removeMonitor(m); outsideMonitor = nil }
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        store.setPopoverOpen(false)
        store.showStarOffer = false
        popover.contentViewController = nil
    }

    func openSettings() {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(store: store, ksDisable: { [weak self] in
                self?.ksDisable($0)
            }))
            let w = NSWindow(contentViewController: host)
            w.title = "AI Kill Switch Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            settingsWindow = w
        }
        store.setSettingsOpen(true)
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === settingsWindow else { return }
        store.setSettingsOpen(false)
        settingsWindow = nil
    }

    func windowDidMiniaturize(_ notification: Notification) { store.setSettingsOpen(false) }
    func windowDidDeminiaturize(_ notification: Notification) { store.setSettingsOpen(true) }

    func applicationDidBecomeActive(_ notification: Notification) {
        if settingsWindow?.isVisible == true { store.refreshAppSettings() }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion([.banner, .list, .sound])
    }

    // MARK: results

    func beginWork(_ label: String) { busy = true; store.working = label }
    func endWork(afterCleanup: Bool = false) {
        busy = false
        store.working = nil
        store.refreshKS()
        store.refreshAI(afterCleanup: afterCleanup)
        store.refreshVPN()
    }

    /// Success is quiet (a note in the popover); problems get a dialog.
    func report(_ title: String, _ r: ScriptResult) {
        guard let j = r.json else {
            _ = ask(title, "The script gave no answer.\nRun `ai-off --plan` in a terminal to see why.", buttons: ["OK"], style: .critical)
            return
        }
        let problems = j["problems"] as? [String] ?? []
        let terminalAgents = names(j["terminal_agents"], key: "cmd")
        let left = j["ai_processes_left"] as? Int ?? 0
        var parts: [String] = []
        if !problems.isEmpty { parts.append(problems.map { "⚠️ " + $0 }.joined(separator: "\n")) }
        if !terminalAgents.isEmpty { parts.append("Agents running in plain terminals (left alone):\n" + bulletList(terminalAgents)) }
        if !parts.isEmpty {
            parts.append("AI processes left: \(left)")
            _ = ask(title, parts.joined(separator: "\n\n"), buttons: ["OK"], style: .warning)
            return
        }
        store.flash(left == 0 ? "Done. No AI processes left" : "Done. AI processes left: \(left)")
    }

    // MARK: Turn off everything

    /// Turning the kill switch off or pausing it: insist on turning AI off first, because without
    /// the kill switch any live AI process reaches the internet with the real IP once the VPN drops.
    func ksDisable(_ requested: String?) {
        guard !busy, store.working == nil, !store.checking else { return }
        beginWork("Checking AI processes")
        runTool("check-ai", ["--json", "--omit-ks-status"]) { [weak self] r in
            guard let self else { return }
            self.endWork()
            guard let total = r.json?["total"] as? Int else {
                _ = ask("Couldn't check AI processes", "Try again before turning off protection.", buttons: ["OK"], style: .warning)
                return
            }
            let names = (r.json?["groups"] as? [[String: Any]] ?? []).compactMap { g -> String? in
                guard let n = g["name"] as? String else { return nil }
                return "• \(n): \(g["processes"] as? Int ?? 0)"
            }
            if total > 0 {
                let choice = ask("Turn off AI first",
                                 "\(total) AI processes are still alive:\n\(names.joined(separator: "\n"))\n\nWithout the kill switch they reach the internet with your real IP as soon as the VPN is off. Turn them all off first.",
                                 buttons: ["Turn Off All AI", "Cancel", "Disable Anyway"], style: .warning)
                if choice == "Turn Off All AI" { self.turnOffAll(); return }
                if choice != "Disable Anyway" { return }
            }
            var action = requested
            if action == nil {
                guard let m = askMinutes("Pause the kill switch", "For how many minutes (1 to 120)? Protection comes back on its own.", max: 120) else { return }
                action = "pause:\(m)"
            }
            let label = action == "off" ? "Turning the kill switch off" : "Pausing the kill switch"
            self.store.killSwitch(action!, label: label)
        }
    }

    func turnOffAll() {
        guard !busy, store.working == nil else { return }
        beginWork("Checking what is running")
        runTool("ai-off", ["--plan"]) { [weak self] r in
            guard let self else { return }
            guard let plan = r.json, let apps = plan["apps"] as? [[String: Any]] else {
                self.endWork()
                _ = ask("Turn Off All AI", "Could not read what is running.\nRun `ai-off --plan` in a terminal.", buttons: ["OK"], style: .critical)
                return
            }
            if apps.isEmpty {
                runTool("ai-off", ["--cleanup"]) { r in self.endWork(afterCleanup: true); self.report("Turn Off All AI", r) }
                return
            }
            var anyBusy = false
            let lines = apps.map { a -> String in
                let busy = a["busy"] as? Bool ?? false
                anyBusy = anyBusy || busy
                let detail = (a["detail"] as? String).flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
                return (busy ? "⚠️ " : "• ") + "\(a["name"] ?? "?")" + detail
            }
            var text = "These will quit:\n" + lines.joined(separator: "\n")
                + "\n\nOrca puts its agents to sleep first, so sessions resume later. CLI daemons stop afterwards."
            let choice: String
            if anyBusy {
                text += "\n\nItems marked ⚠️ look busy. Quitting interrupts them."
                choice = ask("Something is still working", text, buttons: ["Cancel", "Turn Off Anyway"], style: .warning)
            } else {
                choice = ask("Turn Off All AI", text, buttons: ["Turn Off", "Cancel"])
            }
            guard choice == "Turn Off" || choice == "Turn Off Anyway" else { self.endWork(); return }
            self.store.working = "Turning off AI apps"
            runTool("ai-off", anyBusy ? ["--force"] : []) { r in
                self.endWork(afterCleanup: true)
                self.offerForceQuit(r)
            }
        }
    }

    /// Apps such as Claude Desktop sometimes ignore Quit (or take very long). Offer to force-quit
    /// them and the leftovers instead of only reporting a failure.
    func offerForceQuit(_ r: ScriptResult) {
        let stuck = names(r.json?["stuck"])
        let left = r.json?["ai_processes_left"] as? Int ?? 0
        guard !stuck.isEmpty || left > 0 else { report("Turn Off All AI", r); return }
        var text = ""
        if !stuck.isEmpty { text += "Did not quit:\n" + bulletList(stuck) + "\n\n" }
        text += "AI processes still alive: \(left).\n\nForce Quit ends them right away (like Force Quit in the Apple menu, then kill -9 for anything that hangs). Unsaved work in those apps is lost. Orca sessions are already asleep and stay resumable."
        let c = ask("Some AI is still running", text, buttons: ["Force Quit", "Leave Running"], style: .warning)
        guard c == "Force Quit" else { report("Turn Off All AI", r); return }
        beginWork("Force-quitting AI")
        runTool("ai-off", ["--kill-left"]) { [weak self] r2 in
            self?.endWork(afterCleanup: true)
            self?.report("Force Quit", r2)
        }
    }

    // MARK: Orca

    func sleepOrca() {
        guard store.working == nil else { return }
        beginWork("Putting Orca agents to sleep")
        runTool("orca-sleep-all") { [weak self] r in
            guard let self else { return }
            self.endWork()
            switch r.code {
            case 0: self.store.flash("Orca agents are asleep")
            case 2: _ = ask("Orca", "Not put to sleep, these are still working:\n" + bulletList(names(r.json?["busy"])),
                            buttons: ["OK"], icon: orcaIcon, style: .warning)
            case 3: self.store.flash("Orca is not running")
            default: _ = ask("Orca", (r.json?["error"] as? String) ?? r.output, buttons: ["OK"], icon: orcaIcon, style: .critical)
            }
        }
    }

    func cleanUp() {
        guard store.working == nil else { return }
        beginWork("Cleaning up CLI daemons")
        runTool("ai-off", ["--cleanup"]) { [weak self] r in
            self?.endWork()
            self?.report("Clean Up", r)
        }
    }

    // MARK: app events

    @objc func appTerminated(_ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier, aiApps.contains(id) else { return }
        guard !busy else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, !self.busy else { return }
            runTool("ai-off", ["--cleanup"]) { _ in self.store.refreshAI(afterCleanup: true) }
        }
    }

    @objc func appLaunched(_ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier, aiApps.contains(id) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.store.refreshAI() }
    }
}

// MARK: - Updates: a daily check, the Settings › About buttons and the popover menu

extension AppDelegate {
    func startUpdates() {
        Updater.markLaunched()
        store.onCheckUpdates = { [weak self] in self?.checkForUpdates(manual: true) }
        store.onInstallUpdate = { [weak self] in self?.installUpdate() }
        // First check a few minutes after launch, then hourly ticks that check once a day.
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(Int.random(in: 60...600))) { [weak self] in
            self?.autoCheckTick(atLaunch: true)
        }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.autoCheckTick(atLaunch: false) }
    }

    func autoCheckTick(atLaunch: Bool) {
        guard store.autoUpdate else { return }
        let last = UserDefaults.standard.double(forKey: "updateLastCheck")
        guard atLaunch || Date().timeIntervalSince1970 - last >= 86400 - Double.random(in: 0...3600) else { return }
        checkForUpdates(manual: false)
    }

    func checkForUpdates(manual: Bool) {
        guard !store.updateBusy else { return }
        store.updateBusy = true
        if manual {
            store.updateText = "Checking…"
            store.settingsTab = "about"
            openSettings()
        }
        Updater.check { result in
            DispatchQueue.main.async {
                self.store.updateBusy = false
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "updateLastCheck")
                switch result {
                case .success(let m?):
                    let isNew = self.store.update != m
                    self.store.update = m
                    self.store.updateText = "Version \(m.version) is available."
                    if isNew && !manual { self.store.notifyUpdate(m) }
                case .success(nil):
                    self.store.update = nil
                    self.store.updateText = manual ? "You have the latest version." : ""
                case .failure(let e):
                    if manual { self.store.updateText = e.text }
                }
            }
        }
    }

    func installUpdate() {
        guard let m = store.update, !store.updateBusy else { return }
        store.updateBusy = true
        store.updateText = "Downloading \(m.version)…"
        DispatchQueue.global().async {
            let result: Result<Void, Error> = Result {
                let s = try Updater.stage(m)
                do {
                    if Updater.userWritable { try Updater.swapIn(s) } else { try Updater.adminInstall(s) }
                    try Updater.relaunch(s)
                } catch {
                    if Updater.userWritable { Updater.undo(s) } else { try? FileManager.default.removeItem(at: s.work) }
                    throw error
                }
            }
            DispatchQueue.main.async {
                switch result {
                case .success: NSApp.terminate(nil)
                case .failure(let error):
                    self.store.updateBusy = false
                    self.store.updateText = (error as? UpdateError ?? .install).text
                }
            }
        }
    }
}
