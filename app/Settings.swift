// Settings window: tabs (Protection, VPN, Monitoring, Checks, About), every option with a short
// explanation and "Recommended: …" when it differs from the recommended value, Restore Defaults below.
import SwiftUI

let repoURL = URL(string: "https://github.com/mchibisov/ai-kill-switch")!

/// Text for the "Recommended" line: only when the current value differs from the default.
func rec<T: Equatable>(_ value: T, _ recommended: T, _ text: String) -> String? { value == recommended ? nil : text }

/// One option: title and explanation on the left, the control (and the recommendation) on the right.
struct SettingRow<Control: View>: View {
    let title: String, hint: String?, recommended: String?
    let control: Control
    init(_ title: String, hint: String? = nil, recommended: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title; self.hint = hint; self.recommended = recommended; self.control = control()
    }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13))
                if let hint {
                    Text(hint).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                control
                if let recommended {
                    Text("Recommended: \(recommended)").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// A picker of preset values plus "Custom…", which asks for a number. A custom value stays in the list.
struct NumberPicker: View {
    let title: String
    let value: Int
    let presets: [Int]
    let label: (Int) -> String
    let unit: String
    let max: Int
    let set: (Int) -> Void
    var body: some View {
        let options = presets.contains(value) ? presets : (presets + [value]).sorted()
        Picker(title, selection: Binding(get: { value }, set: { picked in
            if picked == -1 {
                DispatchQueue.main.async {
                    if let n = askNumber(title, "Enter a custom value from 1 to \(max) \(unit).", unit: unit, max: max) { set(n) }
                }
            } else {
                set(picked)
            }
        })) {
            ForEach(options, id: \.self) { Text(label($0)).tag($0) }
            Divider()
            Text("Custom…").tag(-1)
        }
        .labelsHidden()
        .fixedSize()
    }
}

struct SettingsView: View {
    @ObservedObject var store: Store
    let ksDisable: (String?) -> Void
    static let tabs: [(tag: String, title: String, icon: String)] = [
        ("protection", "Protection", "shield.lefthalf.filled"),
        ("vpn", "VPN", "network"),
        ("monitoring", "Monitoring", "waveform.path"),
        ("checks", "Checks", "checklist"),
        ("about", "About", "info.circle"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Segmented(items: Self.tabs, selected: store.settingsTab, disabled: false) { store.settingsTab = $0 }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10)
            SettingsFeedback(store: store)
            ScrollView {
                SettingsTab(store: store, tab: store.settingsTab, ksDisable: ksDisable)
                    .padding(.horizontal, 16).padding(.vertical, 6)
            }
            Divider()
            HStack {
                Button("Restore Defaults") { store.restoreDefaults() }
                    .help("App options back to the recommended values. Kill switch options keep theirs.")
                Spacer()
                Text("Changes apply immediately").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .controlSize(.small)
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .toggleStyle(.switch)
        .frame(width: 560, height: 640)
    }
}

struct SettingsFeedback: View {
    @ObservedObject var store: Store

    var body: some View {
        if let working = store.working {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(working).font(.callout)
                Spacer()
            }
            .padding(.horizontal, 18).padding(.vertical, 6)
        } else if let error = store.commandError {
            Label(error, systemImage: "exclamationmark.circle")
                .font(.callout)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 6)
        } else if let note = store.note {
            Label(note, systemImage: "checkmark.circle")
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 6)
        }
    }
}

/// The content of one tab. Also rendered on its own by `--snapshot`.
struct SettingsTab: View {
    @ObservedObject var store: Store
    let tab: String
    var ksDisable: (String?) -> Void = { _ in }
    private var busy: Bool { store.working != nil || store.checking }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch tab {
            case "vpn": vpnClient; subscription; russianNetworks
            case "monitoring": monitoring; notifications
            case "checks": checks
            case "about": application; updates; project
            default: killSwitch; withoutVPN; directExceptions
            }
        }
        .controlSize(.small)
        .toggleStyle(.switch)
    }

    // MARK: Protection

    private var killSwitch: some View {
        Card {
            SectionTitle("shield.lefthalf.filled", "Kill Switch", trailing: AnyView(KillSwitchPills(status: store.ks)))
            Text("Apps on this Mac can reach the internet only through the VPN tunnel. If the VPN drops, they wait offline instead of using your real IP.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            KeepProtectionBanner(store: store)
            KillSwitchControls(store: store, disable: ksDisable)
            if let until = store.ks.pauseUntil {
                valueRow("Paused until", until.formatted(date: .abbreviated, time: .shortened))
            }
            SettingRow("Start at boot", hint: "The guard service restores protection after a restart, sleep or a crash, every 15 seconds.") {
                Text(store.ks.autostart.map { $0 ? "On" : "Off" } ?? "Unknown").foregroundStyle(.secondary)
            }
        }
    }

    private var withoutVPN: some View {
        Card {
            SectionTitle("lock.shield", "Without VPN")
            if let strict = store.ks.strict {
                let allowed = !strict
                SettingRow("Russian sites without VPN",
                           hint: "Russian networks (RIPE list) open even when the VPN is off. Claude, OpenAI and Google are never on this list. Off: only the local network and your exceptions.",
                           recommended: rec(allowed, Defaults.allowRussianSites, "On")) {
                    Toggle("Russian sites without VPN", isOn: Binding(get: { allowed }, set: { store.allowRussianSites($0) }))
                        .labelsHidden()
                }
                .disabled(busy)
                if let guardOn = store.ks.dnsGuard {
                    Divider()
                    SettingRow("Block DNS outside the VPN",
                               hint: "Blocks ports 53 and 853 outside the tunnel. Your provider then cannot see the names of sites, but without VPN even Russian sites stop opening.",
                               recommended: rec(guardOn, Defaults.dnsGuard, "Off")) {
                        Toggle("Block DNS outside the VPN", isOn: Binding(get: { guardOn }, set: { store.setDNSGuard($0) }))
                            .labelsHidden()
                    }
                    .disabled(busy)
                }
            } else {
                HStack {
                    hint("Update the kill switch to change these options here.")
                    Spacer(minLength: 8)
                    Button("Update Kill Switch…") { store.installKillSwitch() }
                }
            }
        }
    }

    private var directExceptions: some View {
        Card {
            SectionTitle("arrow.triangle.branch", "Direct Exceptions")
            hint("Domains and IP addresses that apps may reach without the VPN, for example a site that must see your home IP. That site sees your real IP.")
            if let entries = store.directEntries {
                if entries.isEmpty { hint("No exceptions.") }
                if entries.count > 4 {
                    ScrollView { directRows(entries) }.frame(height: 112)
                } else {
                    directRows(entries)
                }
            } else {
                hint(store.directListError.flatMap { $0.isEmpty ? nil : $0 } ?? (store.directListError == nil ? "Loading…" : "Exceptions unavailable."))
            }
            HStack {
                TextField("Domain, IP, or CIDR", text: $store.directInput)
                    .onSubmit { if !busy && store.directEntries != nil { store.addDirect() } }
                Button("Add") { store.addDirect() }
                    .disabled(store.directInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .disabled(busy || store.directEntries == nil || store.ks.strict == nil)
        }
    }

    private func directRows(_ entries: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(entries, id: \.self) { entry in
                HStack {
                    Text(entry).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button { store.removeDirect(entry) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(entry)")
                        .help("Remove \(entry)")
                        .disabled(busy || store.ks.strict == nil)
                }
            }
        }
    }

    // MARK: VPN

    private var vpnClient: some View {
        Card {
            SectionTitle("network", "VPN Client", trailing: AnyView(
                store.ks.vpnUp.map { Pill(text: $0 ? "Connected" : "Not connected", color: $0 ? .green : .red) }))
            valueRow("Client", store.ks.vpnClient ?? "Not connected")
            if !store.vpn.profile.isEmpty { valueRow("Server", store.vpn.profile) }
            valueRow("Tunnel address", tunnelAddress)
            valueRow("AI routing check", routingText)
            valueRow("Supported clients", supportedVPNClients)
            hint("Any Xray client whose tunnel uses addresses 198.18.0.0/15 works with the kill switch. For INCY, OneXray and OneXraySE the app also reads the client’s rules and checks that AI sites go through the VPN. Happ keeps its rules private: the Exit Country check on the Checks tab shows what services see.")
        }
    }

    private var routingText: String {
        if !store.vpn.loaded { return "…" }
        if store.vpn.routingAvailable { return store.vpn.warnings.isEmpty ? "AI goes through the VPN" : "\(store.vpn.warnings.count) warning(s)" }
        return store.ks.vpnUp == true ? "Not available for this client" : "VPN not connected"
    }

    private var tunnelAddress: String {
        if store.ks.vpnUp == true { return store.ks.tunIP ?? "Unknown" }
        return store.ks.vpnUp == false ? "No active tunnel" : "Unknown"
    }

    private var subscription: some View {
        let sub = store.subscription
        return Card {
            SectionTitle("server.rack", "Subscription", trailing: AnyView(
                sub.loaded && sub.error == nil ? Pill(text: sub.urlSet ? "\(sub.servers) servers" : "Not added", color: sub.urlSet ? .green : .orange) : nil))
            hint("Happ, INCY and OneXray from the App Store connect to servers as your user, so the kill switch lets them reach only servers it knows. Add your subscription link once: then every server in it can be pinged and selected without turning protection off. OneXraySE does not need it.")
            if let error = sub.error {
                HStack {
                    hint(error)
                    Spacer(minLength: 8)
                    if store.ks.state != .notInstalled {
                        Button("Update Kill Switch…") { store.installKillSwitch() }.disabled(busy)
                    }
                }
            } else {
                if sub.urlSet, let updated = sub.updated {
                    valueRow("Servers updated", updated.formatted(date: .abbreviated, time: .shortened))
                }
                HStack {
                    SecureField(sub.urlSet ? "Paste a new link to replace it" : "https://… subscription link", text: $store.subscriptionInput)
                        .onSubmit { if !busy { store.setSubscriptionURL(store.subscriptionInput) } }
                    Button("Paste") {
                        store.subscriptionInput = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    }
                    Button(sub.urlSet ? "Replace…" : "Save…") { store.setSubscriptionURL(store.subscriptionInput) }
                        .disabled(store.subscriptionInput.isEmpty)
                }
                .disabled(busy || store.ks.strict == nil)
                hint("The link is kept on this Mac, readable only by administrators. The kill switch downloads it like a regular VPN client and sends no device ID, so it does not take a device slot.")
                if sub.urlSet {
                    Divider()
                    SettingRow("Refresh servers", hint: "How often the server list is downloaded again. New servers of the provider become reachable after the next refresh.",
                               recommended: rec(sub.hours, Defaults.subscriptionHours, "1 h")) {
                        NumberPicker(title: "Refresh servers", value: sub.hours, presets: Intervals.subscriptionHours,
                                     label: { "\($0) h" }, unit: "hours", max: 168) { store.setSubscriptionHours($0) }
                            .disabled(busy)
                    }
                    HStack {
                        Button("Refresh Now") { store.refreshSubscriptionServers() }
                        Button("Remove…") { store.clearSubscription() }
                        Spacer()
                    }
                    .disabled(busy)
                }
            }
        }
    }

    private var russianNetworks: some View {
        Card {
            SectionTitle("globe.europe.africa", "Russian Networks")
            hint("The list of Russian networks that open without the VPN. It updates by itself once a week.")
            valueRow("Networks", store.ks.ruNetworks?.formatted() ?? "Unavailable")
            valueRow("Updated", store.ks.ruUpdated?.formatted(date: .abbreviated, time: .shortened) ?? "Unavailable")
            HStack {
                Link("Source: RIPE NCC", destination: URL(string: "https://ftp.ripe.net/pub/stats/ripencc/")!).font(.callout)
                Spacer()
                Button("Update Now") { store.updateRussianNetworks() }
                    .disabled(busy || store.ks.strict == nil)
            }
        }
    }

    // MARK: Monitoring

    private var monitoring: some View {
        Card {
            SectionTitle("waveform.path", "Monitoring")
            hint("What the app watches in the background. Shorter intervals react faster and use a little more battery.")
            SettingRow("AI processes",
                       hint: "How often to count running AI apps and agents (the number next to the shield) and check whether any of them connects around the VPN.",
                       recommended: rec(store.aiMinutes, Defaults.aiMinutes, "1 min")) {
                minutesPicker("AI processes", store.aiMinutes, Intervals.monitoring) { store.aiMinutes = $0 }
            }
            Divider()
            SettingRow("VPN client rules",
                       hint: "How often to read the connected client’s rules and check that AI sites go through the VPN (INCY, OneXray, OneXraySE).",
                       recommended: rec(store.vpnMinutes, Defaults.vpnMinutes, "5 min")) {
                minutesPicker("VPN client rules", store.vpnMinutes, Intervals.monitoring) { store.vpnMinutes = $0 }
            }
            Divider()
            SettingRow("Leak check",
                       hint: "Runs the kill switch self-test on a schedule (the Check Now button) and notifies you if it fails.",
                       recommended: rec(store.checkMinutes, Defaults.checkMinutes, "1 h")) {
                minutesPicker("Leak check", store.checkMinutes, Intervals.protection) { store.checkMinutes = $0 }
                    .disabled(store.ks.strict == nil)
            }
            Divider()
            SettingRow("Clean up leftovers",
                       hint: "When no AI app is open, helpers left behind by closed apps (for example Claude Desktop’s MCP servers) are stopped, at most every 10 minutes. Command line daemons stay: a terminal may still use them.",
                       recommended: rec(store.autoCleanOrphans, Defaults.autoCleanOrphans, "On")) {
                Toggle("Clean up leftovers", isOn: $store.autoCleanOrphans).labelsHidden()
            }
        }
    }

    private func minutesPicker(_ title: String, _ value: Int, _ presets: [Int], set: @escaping (Int) -> Void) -> some View {
        NumberPicker(title: title, value: value, presets: presets, label: Intervals.label(minutes:), unit: "minutes", max: 1440, set: set)
    }

    private var notifications: some View {
        Card {
            SectionTitle("bell", "Notifications")
            ForEach(MonitorAlert.allCases) { alert in
                let on = store.alerts.contains(alert)
                SettingRow(alert.title, hint: alert.hint, recommended: rec(on, Defaults.alerts.contains(alert), Defaults.alerts.contains(alert) ? "On" : "Off")) {
                    Toggle(alert.title, isOn: Binding(get: { on }, set: { store.setAlert(alert, enabled: $0) })).labelsHidden()
                }
                if alert != MonitorAlert.allCases.last { Divider() }
            }
            if store.notificationsDenied {
                hint("Notifications are turned off for AI Kill Switch in System Settings → Notifications.")
            }
        }
    }

    // MARK: Checks

    private var checks: some View {
        Card {
            SectionTitle("checklist", "Checks")
            checkRow("Check Now", "Kill switch self-test: rules are loaded, apps without VPN are blocked. With the VPN off it also tests IPv6, UDP and DNS leaks.") {
                store.checkProtection()
            }.disabled(busy || store.ks.strict == nil)
            checkRow("Exit Country", "Which country Cloudflare (claude.ai, chatgpt.com), regular sites and Google see for your VPN exit.") {
                store.checkExit()
            }.disabled(busy)
            checkRow("Check DNS", "Where DNS requests go: the resolvers macOS uses and their routes.") {
                store.checkProtection(dns: true)
            }.disabled(busy || store.ks.strict == nil)
            if store.ks.dnsGuard != nil {
                checkRow("Capture DNS…", "Listens for 4 seconds to DNS that leaves outside the VPN. Needs an administrator password.") {
                    store.captureDNS()
                }.disabled(busy)
            }
            if store.checking { ProgressView().controlSize(.small).accessibilityLabel("Checking") }
            if let result = store.checkResult {
                Divider()
                HStack {
                    Pill(text: result.code == 0 ? "Passed" : "Problem found", color: result.code == 0 ? .green : .red)
                    Spacer()
                    if let date = store.checkDate { Text(date, style: .time).font(.callout).foregroundStyle(.secondary) }
                }
                let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                ScrollView {
                    Text(output.isEmpty ? "No output (exit \(result.code))." : output)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 220)
            }
        }
    }

    private func checkRow(_ title: String, _ text: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(title, action: action).frame(minWidth: 110)
        }
    }

    // MARK: About

    private var application: some View {
        Card {
            SectionTitle("gearshape", "Application")
            SettingRow("Launch at login", hint: "Shows the shield in the menu bar after a restart. Protection works without the app too.",
                       recommended: rec(store.launchAtLogin == .enabled || store.launchAtLogin == .requiresApproval, Defaults.launchAtLogin, "On")) {
                Toggle("Launch at login", isOn: Binding(
                    get: { store.launchAtLogin == .enabled || store.launchAtLogin == .requiresApproval }, set: { store.setLaunchAtLogin($0) }
                )).labelsHidden()
            }
            if store.launchAtLogin == .requiresApproval {
                hint("Allow AI Kill Switch in System Settings → General → Login Items.")
            }
            if store.canRegisterGuard, store.startupGuard != .enabled {
                Button("Enable Protection at Startup") { store.registerStartupGuard() }
            }
            if let error = store.loginError {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.callout)
            }
            HStack {
                Text("Version \(Updater.currentVersion) (\(Updater.currentBuild))").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Documentation") { DocsWindow.show() }
            }
        }
    }

    private var updates: some View {
        Card {
            SectionTitle("arrow.down.circle", "Updates")
            SettingRow("Check automatically", hint: "Once a day the app asks GitHub for a new version and tells you. Nothing is installed without your click.",
                       recommended: rec(store.autoUpdate, Defaults.autoUpdate, "On")) {
                Toggle("Check automatically", isOn: $store.autoUpdate).labelsHidden()
            }
            HStack {
                if let m = store.update {
                    Button("Install Update \(m.version)") { store.onInstallUpdate?() }.disabled(store.updateBusy)
                } else {
                    Button("Check for Updates") { store.onCheckUpdates?() }.disabled(store.updateBusy)
                }
                if store.updateBusy { ProgressView().controlSize(.small) }
                Text(store.updateText).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            if let notes = store.update?.notes, !notes.isEmpty {
                hint(notes)
            }
            hint("Updates are signed by the developer. The app checks the signature, size, checksum and code signature before it replaces itself, and goes back to the old version if the new one does not start.")
        }
    }

    private var project: some View {
        Card {
            SectionTitle("heart", "Project")
            hint("AI Kill Switch is free and open source (MIT).")
            HStack {
                Button { NSWorkspace.shared.open(repoURL) } label: { Label("Star on GitHub", systemImage: "star") }
                Button {} label: { Label("Support the Project", systemImage: "heart") }
                    .disabled(true).help("Coming later.")
                Spacer()
            }
            HStack {
                Link("Source code", destination: repoURL).font(.callout)
                Link("Report a problem", destination: repoURL.appendingPathComponent("issues")).font(.callout)
                Spacer()
            }
        }
    }

    // MARK: Helpers

    private func valueRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.secondary).fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
            Text(value).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .font(.callout)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
