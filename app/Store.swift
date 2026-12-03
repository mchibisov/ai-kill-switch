// App state shared by the menu bar icon, popover and Settings.
import Cocoa
import Combine
import ServiceManagement
import UserNotifications

enum CheckInterval: Int, Identifiable {
    case off = 0, one = 1, two = 2, five = 5, fifteen = 15, hour = 60, sixHours = 360
    var id: Int { rawValue }
    var label: String {
        if self == .off { return "Off" }
        if rawValue >= 60 { return "\(rawValue / 60) h" }
        return "\(rawValue) min"
    }
    var seconds: TimeInterval { TimeInterval(rawValue * 60) }
    static let monitoring: [Self] = [.off, .one, .two, .five, .fifteen]
    static let protection: [Self] = [.off, .fifteen, .hour, .sixHours]
}

enum MonitorAlert: String, CaseIterable, Identifiable {
    case leftovers, bypass, configuration
    var id: String { rawValue }
    var title: String {
        switch self {
        case .leftovers: return "AI processes remain after apps quit"
        case .bypass: return "Connection bypasses the VPN"
        case .configuration: return "VPN configuration warning"
        }
    }
}

final class Store: ObservableObject {
    @Published var ks = KillSwitchStatus()
    @Published var vpn = VPNAudit()
    @Published var groups: [AIGroup] = []
    @Published var aiTotal = 0
    @Published var direct = 0
    @Published var allowedDirect = 0   // direct to RU / VPN server / direct.conf: allowed, real IP seen
    @Published var blocked = 0   // AI connection attempts the kill switch is stopping right now
    @Published var working: String?
    @Published var note: String?

    @Published private(set) var directEntries: [String]?
    @Published private(set) var directListError: String?
    @Published private(set) var commandError: String?
    @Published var directInput = ""
    @Published var subscriptionStatus = ""
    @Published private(set) var checkResult: ScriptResult?
    @Published private(set) var checkDate: Date?
    @Published private(set) var checking = false
    @Published private(set) var launchAtLogin: SMAppService.Status = .notRegistered
    @Published private(set) var startupGuard: SMAppService.Status = .notRegistered
    private let guardService = SMAppService.daemon(plistName: "local.ai-kill-switch.guard.plist")
    var canRegisterGuard: Bool { Bundle.main.bundleURL.resolvingSymlinksInPath().path == "/Library/AI Kill Switch.app" }
    @Published private(set) var loginError: String?
    @Published private(set) var notificationsDenied = false
    @Published var turnOffShortcutAvailable = true

    @Published var aiInterval: CheckInterval {
        didSet {
            defaults.set(aiInterval.rawValue, forKey: "aiInterval")
            scheduleAI()
        }
    }
    @Published var vpnInterval: CheckInterval {
        didSet {
            defaults.set(vpnInterval.rawValue, forKey: "vpnInterval")
            scheduleVPN()
        }
    }
    @Published var checkInterval: CheckInterval {
        didSet {
            defaults.set(checkInterval.rawValue, forKey: "checkInterval")
            scheduleCheck()
            if checkInterval != .off { requestNotifications() }
        }
    }
    /// Quietly remove orphaned helpers of AI apps that are already closed (PPID 1), when no AI app runs.
    /// CLI daemons are not touched: another terminal may still be using them.
    @Published var autoCleanOrphans: Bool {
        didSet { defaults.set(autoCleanOrphans, forKey: "autoCleanOrphans") }
    }
    private var lastOrphanClean = Date.distantPast
    @Published private(set) var alerts: Set<MonitorAlert>

    var onIconChange: (() -> Void)?
    private let defaults: UserDefaults
    private let live: Bool
    private lazy var notifications = UNUserNotificationCenter.current()
    private var bag: Set<AnyCancellable> = []
    private var slowTimer: Timer?
    private var fastTimer: Timer?
    private var aiTimer: Timer?
    private var vpnTimer: Timer?
    private var checkTimer: Timer?
    private var popoverOpen = false
    private var settingsOpen = false
    private var statusReading = false
    private var statusQueued = false
    private var aiReading = false
    private var aiQueued = false
    private var vpnReading = false
    private var notifyLeftovers = false

    init(defaults: UserDefaults = .standard, live: Bool = true) {
        self.defaults = defaults
        self.live = live
        func interval(_ key: String, _ allowed: [CheckInterval], _ fallback: CheckInterval) -> CheckInterval {
            guard let raw = defaults.object(forKey: key) as? Int,
                  let value = CheckInterval(rawValue: raw), allowed.contains(value) else { return fallback }
            return value
        }
        aiInterval = interval("aiInterval", CheckInterval.monitoring, .two)
        vpnInterval = interval("vpnInterval", CheckInterval.monitoring, .five)
        checkInterval = interval("checkInterval", CheckInterval.protection, .off)
        autoCleanOrphans = defaults.object(forKey: "autoCleanOrphans") as? Bool ?? true
        alerts = Set((defaults.stringArray(forKey: "monitorAlerts") ?? []).compactMap(MonitorAlert.init(rawValue:)))
        guard live else { return }
        Publishers.CombineLatest4($ks.map { $0.state }, $aiTotal, $direct, $vpn.map { $0.warnings.count })
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] _ in DispatchQueue.main.async { self?.onIconChange?() } }
            .store(in: &bag)
        slowTimer = timer(60) { $0.refreshKS() }
        scheduleAI()
        scheduleVPN()
        scheduleCheck()
        refreshAll()
    }

    private func timer(_ seconds: TimeInterval, action: @escaping (Store) -> Void) -> Timer? {
        guard live, seconds > 0 else { return nil }
        let timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
            if let self { action(self) }
        }
        timer.tolerance = seconds / 10
        return timer
    }

    private func scheduleAI() {
        aiTimer?.invalidate()
        aiTimer = timer(aiInterval.seconds) { $0.refreshAI() }
    }

    private func scheduleVPN() {
        vpnTimer?.invalidate()
        vpnTimer = timer(vpnInterval.seconds) { $0.refreshVPN() }
    }

    private func scheduleCheck() {
        checkTimer?.invalidate()
        checkTimer = timer(checkInterval.seconds) { $0.checkProtection(automatic: true) }
    }

    func setPopoverOpen(_ open: Bool) {
        popoverOpen = open
        if open { refreshAll() }
        updateFastTimer()
    }

    func setSettingsOpen(_ open: Bool) {
        settingsOpen = open
        if open {
            refreshAll()
            refreshDirect()
            refreshSubscription()
            refreshAppSettings()
        }
        updateFastTimer()
    }

    private func updateFastTimer() {
        fastTimer?.invalidate()
        fastTimer = popoverOpen || settingsOpen ? timer(3) { $0.refreshKS() } : nil
    }

    func refreshAll() {
        refreshKS()
        refreshAI()
        refreshVPN()
    }

    func refreshVPN() {
        guard !vpnReading else { return }
        vpnReading = true
        runTool("vpn-audit", ["--json"]) { [weak self] r in
            guard let self else { return }
            self.vpnReading = false
            let next = VPNAudit.parse(r)
            let newWarnings = Set(next.warnings).subtracting(self.vpn.warnings)
            if self.live, !newWarnings.isEmpty, self.alerts.contains(.configuration) {
                self.notify(MonitorAlert.configuration.title, newWarnings.sorted().joined(separator: "\n"))
            }
            self.vpn = next
        }
    }

    func refreshKS() {
        guard !statusReading else { statusQueued = true; return }
        statusReading = true
        runTool(KillSwitch.path, ["status", "--json"]) { [weak self] r in
            guard let self else { return }
            self.ks = KillSwitchStatus.parse(r)
            self.statusReading = false
            if self.statusQueued {
                self.statusQueued = false
                self.refreshKS()
            }
        }
    }

    func refreshAI(afterCleanup: Bool = false) {
        if aiReading {
            aiQueued = true
            notifyLeftovers = notifyLeftovers || afterCleanup
            return
        }
        aiReading = true
        runTool("check-ai", ["--json"]) { [weak self] r in
            guard let self else { return }
            if let j = r.json {
                let connections = j["direct"] as? Int ?? 0
                if self.live, connections > 0, self.direct == 0, self.alerts.contains(.bypass) {
                    self.notify(MonitorAlert.bypass.title, "\(connections) AI connection(s) outside the VPN.")
                }
                self.aiTotal = j["total"] as? Int ?? 0
                self.direct = connections
                self.blocked = j["blocked"] as? Int ?? 0
                self.allowedDirect = j["allowed"] as? Int ?? 0
                self.groups = (j["groups"] as? [[String: Any]] ?? []).map {
                    AIGroup(name: $0["name"] as? String ?? "?", processes: $0["processes"] as? Int ?? 0,
                            mb: $0["mb"] as? Int ?? 0, age: $0["age"] as? Int ?? 0, direct: $0["direct"] as? Int ?? 0,
                            vpn: $0["vpn"] as? Int ?? 0, allowed: $0["allowed"] as? Int ?? 0, blocked: $0["blocked"] as? Int ?? 0)
                }
                let aiAppRunning = NSWorkspace.shared.runningApplications.contains { aiApps.contains($0.bundleIdentifier ?? "") }
                if self.live, self.autoCleanOrphans, self.aiTotal > 0, !aiAppRunning,
                   Date().timeIntervalSince(self.lastOrphanClean) > 600 {
                    self.lastOrphanClean = Date()
                    runTool("ai-off", ["--orphans"]) { _ in }
                }
                if afterCleanup, self.aiTotal > 0, self.alerts.contains(.leftovers),
                   !NSWorkspace.shared.runningApplications.contains(where: { aiApps.contains($0.bundleIdentifier ?? "") }) {
                    self.notify(MonitorAlert.leftovers.title, "\(self.aiTotal) AI process(es) still running.")
                }
            }
            self.aiReading = false
            if self.aiQueued {
                let pendingCleanup = self.notifyLeftovers
                self.aiQueued = false
                self.notifyLeftovers = false
                self.refreshAI(afterCleanup: pendingCleanup)
            }
        }
    }

    func flash(_ text: String) {
        note = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.note == text { self?.note = nil }
        }
    }

    func killSwitch(_ action: String, label: String) {
        let args = action.hasPrefix("pause:") ? ["pause", String(action.dropFirst(6))] : [action]
        runKS(args, authorization: action == "on" ? .passwordless : .administrator, label: label)
    }

    func allowRussianSites(_ allowed: Bool) {
        runKS(["strict", allowed ? "off" : "on"], authorization: allowed ? .administrator : .passwordless,
              label: allowed ? "Allowing Russian networks" : "Enabling strict mode")
    }

    /// `ks subscription` status: whether a URL is set and how many server addresses were found.
    func refreshSubscription() {
        runTool(KillSwitch.path, ["subscription"]) { [weak self] r in
            self?.subscriptionStatus = r.code == 0 ? r.output.trimmingCharacters(in: .whitespacesAndNewlines) : "Unavailable (update ks)"
        }
    }

    func refreshSubscriptionServers() {
        runKS(["subscription", "refresh"], authorization: .passwordless, label: "Updating subscription servers") { [weak self] in
            self?.refreshSubscription()
        }
    }

    func updateRussianNetworks() {
        runKS(["update-ru"], authorization: .administrator, label: "Updating RIPE networks")
    }

    func refreshDirect() {
        runTool(KillSwitch.path, ["direct", "list"]) { [weak self] r in
            if r.code == 0 {
                self?.directListError = nil
                self?.directEntries = Array(Set(r.output.split(separator: "\n").map(String.init))).sorted()
            } else {
                self?.directListError = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
                self?.directEntries = nil
            }
        }
    }

    func addDirect() {
        let value = directInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        guard value.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 47, 58].contains($0)
        }), !value.hasPrefix("-") else {
            commandError = "Enter one domain, IP address, or CIDR."
            return
        }
        runKS(["direct", "add", value], authorization: .administrator, label: "Adding direct exception") { [weak self] in
            guard let self else { return }
            if self.directInput.trimmingCharacters(in: .whitespacesAndNewlines) == value { self.directInput = "" }
            self.refreshDirect()
        }
    }

    func removeDirect(_ value: String) {
        runKS(["direct", "del", value], authorization: .administrator, label: "Removing direct exception") { [weak self] in
            self?.refreshDirect()
        }
    }

    private func runKS(_ args: [String], authorization: KillSwitch.Authorization, label: String, success: (() -> Void)? = nil) {
        guard working == nil, !checking else { return }
        working = label
        commandError = nil
        KillSwitch.run(args, authorization: authorization) { [weak self] code, output in
            guard let self else { return }
            if code == 0 {
                success?()
                self.flash("Done")
            } else {
                let line = output.split(separator: "\n").last.map(String.init) ?? "Exit status \(code)"
                self.commandError = line
                self.flash("Kill switch: \(line)")
            }
            self.refreshKS()
            self.working = nil
        }
    }

    func installKillSwitch() {
        guard working == nil, !checking else { return }
        working = "Installing the kill switch"
        commandError = nil
        KillSwitch.installFromBundle { [weak self] code, output in
            guard let self else { return }
            if code == 0 { self.flash("Installed. Check your sites, then press Keep Protection") }
            else {
                let line = output.split(separator: "\n").last.map(String.init) ?? "Exit status \(code)"
                self.commandError = line
                self.flash("Kill switch: \(line)")
            }
            self.refreshKS()
            self.working = nil
        }
    }

    func keepProtection() {
        runKS(["keep"], authorization: .administrator, label: "Keeping protection")
    }

    /// Which country Cloudflare (claude.ai, chatgpt.com), generic sites and Google see for the VPN exit.
    func checkExit() {
        guard !checking, working == nil else { return }
        checking = true
        runTool("vpn-audit", ["--exit"]) { [weak self] r in
            guard let self else { return }
            let lines = r.output.split(separator: "\n", omittingEmptySubsequences: false)
            let start = lines.firstIndex { $0.hasPrefix("Exit as seen") } ?? 0
            let end = lines.firstIndex { $0.hasPrefix("Goes direct") } ?? lines.count
            let warn = lines[end...].filter { $0.contains("Exit is seen as Russia") }
            let text = (lines[start..<end] + warn).joined(separator: "\n")
            let checked = lines.contains { $0.hasPrefix("Exit as seen") }
            self.checkResult = ScriptResult(code: !checked && r.code == 0 ? 1 : r.code,
                                            output: checked ? text : "Exit country not checked:\n" + r.output)
            self.checkDate = Date()
            self.checking = false
        }
    }

    func checkProtection(automatic: Bool = false, dns: Bool = false) {
        guard ks.strict != nil, !checking, working == nil else { return }
        checking = true
        runTool(KillSwitch.path, dns ? ["test", "--dns"] : ["test"]) { [weak self] r in
            guard let self else { return }
            self.checkResult = r
            self.checkDate = Date()
            self.checking = false
            if automatic, self.checkInterval != .off, r.code != 0 {
                let detail = r.output.split(separator: "\n").last.map(String.init) ?? "Exit status \(r.code)"
                self.notify("Kill switch check failed", detail)
            }
        }
    }

    func setDNSGuard(_ enabled: Bool) {
        runKS(["dns-guard", enabled ? "on" : "off"], authorization: .administrator,
              label: enabled ? "Blocking DNS outside the tunnel" : "Restoring direct DNS")
    }

    func captureDNS() {
        guard !checking, working == nil else { return }
        checking = true
        KillSwitch.run(["dns-capture"], authorization: .administrator) { [weak self] code, output in
            guard let self else { return }
            self.checkResult = ScriptResult(code: code, output: output)
            self.checkDate = Date()
            self.checking = false
        }
    }

    func refreshAppSettings() {
        launchAtLogin = SMAppService.mainApp.status
        startupGuard = guardService.status
        notifications.getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async { self?.notificationsDenied = settings.authorizationStatus == .denied }
        }
    }

    func registerStartupGuard() {
        guard canRegisterGuard else { return }
        loginError = nil
        do {
            if guardService.status == .notRegistered { try guardService.register() }
            if guardService.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            loginError = error.localizedDescription
        }
        refreshAppSettings()
    }

    func setLaunchAtLogin(_ on: Bool) {
        loginError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        refreshAppSettings()
    }

    func setAlert(_ alert: MonitorAlert, enabled: Bool) {
        if enabled {
            alerts.insert(alert)
            requestNotifications()
        } else {
            alerts.remove(alert)
        }
        defaults.set(alerts.map(\.rawValue), forKey: "monitorAlerts")
    }

    private func requestNotifications() {
        guard live else { return }
        notifications.requestAuthorization(options: [.alert, .sound]) { [weak self] allowed, _ in
            DispatchQueue.main.async { self?.notificationsDenied = !allowed }
        }
    }

    private func notify(_ title: String, _ message: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = message
        content.sound = .default
        notifications.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
