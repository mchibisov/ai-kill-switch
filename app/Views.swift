// SwiftUI views: the menu bar popover and the settings window.
// No @State / @Observable macros (they need Xcode's macro plugins): ObservableObject only.
import SwiftUI

// MARK: - Building blocks

struct Card<Content: View>: View {
    let content: Content
    init(@ViewBuilder _ content: () -> Content) { self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.07)))
    }
}

struct SectionTitle: View {
    let icon: String, title: String, trailing: AnyView?
    init(_ icon: String, _ title: String, trailing: AnyView? = nil) {
        self.icon = icon; self.title = title; self.trailing = trailing
    }
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            Spacer()
            if let trailing { trailing }
        }
    }
}

struct Pill: View {
    let text: String, color: Color
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.14)))
    }
}

struct ActionButton: View {
    let title: String, icon: String, role: ButtonRole?, action: () -> Void
    init(_ title: String, _ icon: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.role = role; self.action = action
    }
    var body: some View {
        Button(role: role, action: action) {
            Label(title, systemImage: icon).font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }
}

struct Banner: View {
    let icon: String, text: String, button: String, color: Color, action: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(button, action: action).controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.12)))
    }
}

/// Pure SwiftUI segmented control (renders everywhere, matches the cards).
struct Segmented: View {
    let items: [(tag: String, title: String, icon: String)]
    let selected: String
    let disabled: Bool
    let onSelect: (String) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.tag) { item in
                let on = item.tag == selected
                Button { onSelect(item.tag) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item.icon).font(.system(size: 11, weight: .semibold))
                        Text(item.title).font(.system(size: 12, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .foregroundStyle(on ? Color.white : Color.primary.opacity(disabled ? 0.4 : 0.85))
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(on && !disabled ? Color.accentColor : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(disabled)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.07)))
    }
}

// MARK: - Popover

struct PopoverView: View {
    @ObservedObject var store: Store
    let actions: PopoverActions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            killSwitchCard
            aiCard
            footer
        }
        .padding(14)
        .frame(width: 360)
    }

    // Header: the one-line answer to "can I turn the VPN off right now?"
    private var header: some View {
        let (icon, color, title): (String, Color, String) = {
            if store.direct > 0 { return ("exclamationmark.octagon.fill", .red, "Traffic bypasses the VPN") }
            if store.aiTotal > 0 { return ("cpu.fill", .orange, "AI is running") }
            return ("checkmark.shield.fill", .green, "No AI running")
        }()
        return HStack(spacing: 12) {
            ZStack {
                Circle().fill(color.opacity(0.16)).frame(width: 40, height: 40)
                Image(systemName: icon).font(.system(size: 19, weight: .semibold)).foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let w = store.working {
                ProgressView().controlSize(.small).help(w)
            }
        }
    }

    private var subtitle: String {
        if let n = store.note { return n }
        if store.direct > 0 { return "\(store.direct) connection(s) outside the VPN" }
        if store.aiTotal > 0 { return "\(store.aiTotal) processes · quit before the VPN goes off" }
        return "Safe to turn the VPN off"
    }

    // Kill switch
    private var killSwitchCard: some View {
        Card {
            SectionTitle("shield.lefthalf.filled", "Kill Switch", trailing: AnyView(KillSwitchPills(status: store.ks)))
            KillSwitchControls(store: store, disable: actions.ksDisable)
            Text(ksHelp).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            KeepProtectionBanner(store: store)
            vpnInfo
        }
    }

    // VPN client: active profile, Capture all traffic, and warnings from vpn-audit.
    // Happ and incy keep their Xray config private: only the client name is shown.
    @ViewBuilder private var vpnInfo: some View {
        let v = store.vpn
        if v.loaded {
            Divider().opacity(0.5)
            if let e = v.error {
                Label(e, systemImage: "network.slash").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "server.rack").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(v.profile.isEmpty ? (v.client.isEmpty ? "VPN" : v.client) : v.profile)
                        .font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer()
                    if v.routingAvailable {
                        Pill(text: v.captureAll ? "Capture all" : "Capture all off", color: v.captureAll ? .green : .red)
                    }
                }
                if !v.routingAvailable {
                    Text("\(v.client) does not expose its routing rules. Settings → Exit Country shows the exit.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if v.providerRouting {
                    Text("This profile uses the provider’s routing rules.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !v.aiRouteSummary.isEmpty {
                    Text("AI hosts checked (\(v.aiRouteSummary))")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(v.warnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var ksHelp: String {
        switch store.ks.state {
        case .on: return "Traffic outside the VPN is blocked, except the allowed direct routes."
        case .paused:
            if let t = store.ks.pauseUntil {
                let f = DateFormatter(); f.timeStyle = .short
                return "Paused until \(f.string(from: t)), then protection comes back on its own."
            }
            return "Protection is paused and comes back on its own."
        case .off: return store.ks.vpnUp == false ? "VPN is down and nothing blocks direct traffic." : "Direct traffic is allowed if the VPN drops."
        default: return ""
        }
    }

    // AI processes
    private var aiCard: some View {
        Card {
            SectionTitle("cpu", "AI Processes", trailing: AnyView(
                Text(store.aiTotal == 0 ? "none" : "\(store.aiTotal)").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.aiTotal == 0 ? .green : .primary)
            ))
            if store.direct > 0 {
                Label("\(store.direct) connection(s) bypass the VPN", systemImage: "exclamationmark.octagon.fill")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.red)
            }
            if store.allowedDirect > 0 {
                Label("\(store.allowedDirect) direct connection(s) with your real IP (Russian site, VPN server or direct exception)", systemImage: "arrow.up.right.circle.fill")
                    .font(.system(size: 12)).foregroundStyle(.orange)
                    .help("Allowed by the kill switch on purpose, but that server sees your real IP. Strict mode removes the Russian and VPN-server exceptions.")
            }
            if store.direct == 0, store.blocked > 0 {
                Label("\(store.blocked) connection attempt(s) blocked by the kill switch", systemImage: "hand.raised.fill")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .help("These apps try to reach the internet without the VPN. pf drops it, your IP is not exposed.")
            }
            if store.groups.isEmpty {
                Text("Nothing running. Safe to turn the VPN off.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(store.groups) { g in
                        HStack(spacing: 8) {
                            Circle().fill(g.direct > 0 ? Color.red : (g.allowed > 0 ? Color.orange : Color.secondary.opacity(0.6)))
                                .frame(width: 6, height: 6)
                            Text(g.name).font(.system(size: 12)).lineLimit(1)
                            NetLabel(group: g)
                            Spacer()
                            Text("\(g.processes)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                                .frame(width: 26, alignment: .trailing)
                            Text(formatMB(g.mb)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                                .frame(width: 58, alignment: .trailing)
                            Text(formatAge(g.age)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                                .frame(width: 50, alignment: .trailing)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                ActionButton("Sleep Orca", "moon.zzz") { actions.sleepOrca() }
                ActionButton("Turn Off All", "power", role: .destructive) { actions.turnOffAll() }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button { actions.showProcesses() } label: { Label("Details", systemImage: "list.bullet.rectangle") }
            Button { actions.cleanUp() } label: { Label("Clean Leftovers", systemImage: "sparkles") }
                .help("Stop CLI daemons (Codex app-server, OpenCode service, Claude daemon) and orphaned helpers of AI apps that are already closed. Running apps and agents are not touched.")
            Spacer()
            Button { actions.openSettings() } label: { Image(systemName: "gearshape") }.help("Settings")
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }.help("Quit AI Kill Switch")
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 2)
    }
}

/// What the popover asks the app to do (dialogs and windows live in the app delegate).
struct PopoverActions {
    /// "off", "pause:N", or nil to ask for a custom pause length.
    var ksDisable: (String?) -> Void = { _ in }
    let sleepOrca: () -> Void
    let turnOffAll: () -> Void
    let showProcesses: () -> Void
    let cleanUp: () -> Void
    let openSettings: () -> Void
}

struct KillSwitchPills: View {
    let status: KillSwitchStatus

    var body: some View {
        HStack(spacing: 6) {
            switch status.state {
            case .on: Pill(text: "On", color: .green)
            case .paused: Pill(text: "Paused", color: .orange)
            case .off: Pill(text: "Off", color: .gray)
            case .notInstalled: Pill(text: "Missing", color: .gray)
            case .unknown: Pill(text: "Unknown", color: .gray)
            }
            if let up = status.vpnUp {
                Pill(text: up ? "VPN up" : "VPN down", color: up ? .green : .red)
            }
        }
    }
}

struct KillSwitchControls: View {
    @ObservedObject var store: Store
    let disable: (String?) -> Void

    var body: some View {
        HStack(spacing: 8) {
            switch store.ks.state {
            case .on, .paused, .off:
                if store.ks.state != .on {
                    ActionButton("Turn On", "shield.fill") {
                        store.killSwitch("on", label: "Turning the kill switch on")
                    }
                }
                if store.ks.state != .off {
                    ActionButton("Turn Off", "shield.slash") { disable("off") }
                    Menu {
                        Button("5 minutes") { disable("pause:5") }
                        Button("15 minutes") { disable("pause:15") }
                        Button("30 minutes") { disable("pause:30") }
                        Button("1 hour") { disable("pause:60") }
                        Button("2 hours") { disable("pause:120") }
                        Divider()
                        Button("Custom…") { disable(nil) }
                    } label: { Label("Pause", systemImage: "pause") }
                        .menuStyle(.button).buttonStyle(.bordered).fixedSize()
                }
            case .notInstalled:
                ActionButton("Install Kill Switch…", "shield.fill") { store.installKillSwitch() }
            case .unknown:
                if store.ks.autostart != nil {
                    ActionButton("Turn On", "shield.fill") {
                        store.killSwitch("on", label: "Turning the kill switch on")
                    }
                } else {
                    Text(store.ks.detail.isEmpty ? "Checking…" : "Kill switch status unavailable.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .disabled(store.working != nil || store.checking)
    }
}

/// Trial mode after installation, or the guard service is missing: one button confirms.
struct KeepProtectionBanner: View {
    @ObservedObject var store: Store
    var body: some View {
        let trial = store.ks.trialUntil
        if trial != nil || (store.ks.state != .notInstalled && store.ks.autostart == false) {
            VStack(alignment: .leading, spacing: 6) {
                Label(trial.map { "Trial mode: protection turns off at \($0.formatted(date: .omitted, time: .shortened)). Check that your sites work, then keep it." }
                      ?? "Guard service is not running: no protection after a reboot and no self-repair.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Button("Keep Protection") { store.keepProtection() }
                    .controlSize(.small)
                    .disabled(store.working != nil || store.checking)
            }
        }
    }
}

// MARK: - Settings window

struct ToggleRow: View {
    let title: String
    @Binding var on: Bool
    init(_ title: String, _ on: Binding<Bool>) { self.title = title; self._on = on }
    var body: some View {
        HStack {
            Text(title).font(.callout).accessibilityHidden(true)
            Spacer(minLength: 12)
            Toggle(title, isOn: $on).labelsHidden()
        }
    }
}

struct SettingsView: View {
    @ObservedObject var store: Store
    let ksDisable: (String?) -> Void

    var body: some View {
        VStack(spacing: 0) {
            SettingsFeedback(store: store)
            ScrollView {
                SettingsContent(store: store, ksDisable: ksDisable)
            }
        }
        .frame(minWidth: 680, minHeight: 460)
    }
}

struct SettingsFeedback: View {
    @ObservedObject var store: Store

    var body: some View {
        if let working = store.working {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(working)
                Spacer()
            }
            .padding(.horizontal, 18).padding(.vertical, 8)
            Divider()
        } else if let error = store.commandError {
            Label(error, systemImage: "exclamationmark.circle")
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 8)
            Divider()
        }
    }
}

struct SettingsContent: View {
    @ObservedObject var store: Store
    var ksDisable: (String?) -> Void = { _ in }
    private var commandBusy: Bool { store.working != nil || store.checking }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                killSwitch
                strictMode
                russianNetworks
                subscriptionServers
            }
            VStack(alignment: .leading, spacing: 14) {
                directExceptions
                monitoring
                application
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(18)
    }

    private var killSwitch: some View {
        Card {
            SectionTitle("shield.lefthalf.filled", "Kill Switch", trailing: AnyView(KillSwitchPills(status: store.ks)))
            KeepProtectionBanner(store: store)
            valueRow("Tunnel address", tunnelAddress)
            valueRow("VPN client", store.ks.vpnClient ?? "Not connected")
            valueRow("Supported clients", supportedVPNClients)
            help("The kill switch recognizes tunnels of Xray clients with addresses in 198.18.0.0/15: Happ, OneXray and OneXraySE on macOS. For OneXray it also checks where AI traffic is routed. Other clients may work if they use the same tunnel range.")
            if !store.vpn.profile.isEmpty { valueRow("Server", store.vpn.profile) }
            valueRow("Start at boot (ks keep)", store.ks.autostart.map { $0 ? "Enabled" : "Disabled" } ?? "Unknown")
            if let until = store.ks.pauseUntil {
                valueRow("Paused until", until.formatted(date: .abbreviated, time: .shortened))
            }
            KillSwitchControls(store: store, disable: ksDisable)
            Divider()
            if store.ks.dnsGuard != nil {
                ToggleRow("Block DNS ports outside VPN", Binding(
                    get: { store.ks.dnsGuard ?? false }, set: { store.setDNSGuard($0) }
                )).disabled(commandBusy)
                help("While the kill switch is on, blocks ports 53 and 853 outside the tunnel. Without VPN, domains may stop resolving.")
                Button("Capture DNS Traffic…") { store.captureDNS() }
                    .disabled(commandBusy)
                    .help("Authorize a 4-second capture of outgoing DNS on ports 53 and 853 outside VPN interfaces.")
            }
            intervalPicker("Automatic check", selection: $store.checkInterval, options: CheckInterval.protection)
                .disabled(store.ks.strict == nil)
            HStack {
                Button("Check Now") { store.checkProtection() }
                    .disabled(commandBusy || store.ks.strict == nil)
                Button("Check DNS") { store.checkProtection(dns: true) }
                    .disabled(commandBusy || store.ks.strict == nil)
                    .help("Show macOS DNS resolvers and their routes. Without VPN, also test direct DNS.")
                Button("Exit Country") { store.checkExit() }
                    .disabled(commandBusy)
                    .help("Compare the exit country reported by Cloudflare, IPinfo and YouTube")
                if store.checking { ProgressView().controlSize(.small).accessibilityLabel("Checking protection") }
                Spacer()
                if let date = store.checkDate, let result = store.checkResult {
                    Text(date, style: .time).foregroundStyle(.secondary)
                    Pill(text: result.code == 0 ? "Completed" : "Failed", color: result.code == 0 ? .blue : .red)
                }
            }
            if let result = store.checkResult {
                let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                ScrollView {
                    Text(output.isEmpty ? "No output (exit \(result.code))." : output)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 140)
            } else {
                help("With VPN connected, the check is partial.")
            }
        }
    }

    private var tunnelAddress: String {
        if store.ks.vpnUp == true { return store.ks.tunIP ?? "Unknown" }
        if !store.vpn.tunIP.isEmpty { return "\(store.vpn.tunIP) (configured)" }
        return store.ks.vpnUp == false ? "No active tunnel" : "Unknown"
    }

    private var strictMode: some View {
        Card {
            SectionTitle("lock.shield", "Strict Mode")
            if let strict = store.ks.strict {
                ToggleRow("Russian sites without VPN", Binding(
                    get: { !(store.ks.strict ?? strict) }, set: { store.allowRussianSites($0) }
                ))
                .disabled(commandBusy)
                help(strict ? "Without VPN, apps can use LAN and direct exceptions." :
                    "The RIPE list allows Russian networks without VPN.")
            } else {
                HStack {
                    help("Update ks to enable checks, strict mode and exception editing.")
                    Spacer(minLength: 8)
                    Button("Update Kill Switch…") { store.installKillSwitch() }.font(.callout)
                }
            }
        }
    }

    private var subscriptionServers: some View {
        Card {
            SectionTitle("server.rack", "Subscription Servers")
            help("All servers of your subscription stay reachable without the VPN, so the VPN client (Happ, OneXray, OneXraySE) can speed-test any server and connect on the first try. ks downloads the list itself every 12 hours.")
            Text(store.subscriptionStatus.isEmpty ? "Loading…" : store.subscriptionStatus)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            help("Set the URL once in Terminal (copy it first): pbpaste | sudo ks subscription set")
            HStack {
                Spacer()
                Button("Refresh") { store.refreshSubscriptionServers() }
                    .disabled(commandBusy || !store.subscriptionStatus.hasPrefix("URL задан"))
            }
        }
    }

    private var russianNetworks: some View {
        Card {
            SectionTitle("globe.europe.africa", "Russian Networks")
            valueRow("Networks", store.ks.ruNetworks?.formatted() ?? "Unavailable")
            valueRow("Updated", store.ks.ruUpdated?.formatted(date: .abbreviated, time: .shortened) ?? "Unavailable")
            HStack {
                Link("RIPE NCC", destination: URL(string: "https://ftp.ripe.net/pub/stats/ripencc/")!)
                    .font(.callout)
                Spacer()
                Button("Update") { store.updateRussianNetworks() }
                    .disabled(commandBusy || store.ks.strict == nil)
            }
        }
    }

    private var directExceptions: some View {
        Card {
            SectionTitle("arrow.triangle.branch", "Direct Exceptions")
            help("Domains and IPs in /etc/ks/direct.conf can connect without VPN.")
            if let entries = store.directEntries {
                if entries.isEmpty { help("No direct exceptions.") }
                if entries.count > 4 {
                    ScrollView { directRows(entries) }.frame(height: 112)
                } else {
                    directRows(entries)
                }
            } else {
                help(store.directListError.flatMap { $0.isEmpty ? nil : $0 } ?? (store.directListError == nil ? "Loading…" : "Direct exceptions unavailable."))
            }
            HStack {
                TextField("Domain, IP, or CIDR", text: $store.directInput)
                    .onSubmit { if !commandBusy && store.directEntries != nil { store.addDirect() } }
                Button("Add") { store.addDirect() }
                    .disabled(store.directInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .disabled(commandBusy || store.directEntries == nil || store.ks.strict == nil)
        }
    }

    private func directRows(_ entries: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(entries, id: \.self) { entry in
                HStack {
                    Text(entry).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    Spacer()
                    Button { store.removeDirect(entry) } label: { Image(systemName: "minus.circle") }
                        .accessibilityLabel("Remove \(entry)")
                        .help("Remove \(entry)")
                        .disabled(commandBusy || store.ks.strict == nil)
                }
            }
        }
    }

    private var monitoring: some View {
        Card {
            SectionTitle("waveform.path", "Monitoring")
            intervalPicker("AI processes", selection: $store.aiInterval, options: CheckInterval.monitoring)
            intervalPicker("VPN configuration", selection: $store.vpnInterval, options: CheckInterval.monitoring)
            Divider()
            ForEach(MonitorAlert.allCases) { alert in
                ToggleRow(alert.title, Binding(
                    get: { store.alerts.contains(alert) }, set: { store.setAlert(alert, enabled: $0) }
                ))
            }
            if store.notificationsDenied {
                help("Allow AI Kill Switch notifications in System Settings → Notifications.")
            }
            Divider()
            ToggleRow("Clean up orphaned helpers when idle", $store.autoCleanOrphans)
            help("When no AI app is open, helpers left behind by closed apps (for example Claude Desktop's bun MCP servers) are stopped every 10 minutes at most. CLI daemons stay: a terminal may still use them.")
        }
    }

    private var application: some View {
        Card {
            SectionTitle("gearshape", "Application")
            ToggleRow("Launch at login", Binding(
                get: { store.launchAtLogin == .enabled || store.launchAtLogin == .requiresApproval }, set: { store.setLaunchAtLogin($0) }
            ))
            if store.launchAtLogin == .requiresApproval {
                help("Allow AI Kill Switch in System Settings → Login Items.")
            }
            if store.canRegisterGuard, store.startupGuard != .enabled {
                Button("Enable Protection at Startup") { store.registerStartupGuard() }
            }
            if let error = store.loginError {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.callout)
            }
            valueRow("Turn Off All shortcut", store.turnOffShortcutAvailable ? "⌃⌥⌘A" : "Unavailable")
            HStack {
                Text("Version " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Documentation") { DocsWindow.show() }.font(.callout)
            }
        }
    }

    private func valueRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
            Text(value)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .font(.callout)
    }

    private func intervalPicker(_ title: String, selection: Binding<CheckInterval>, options: [CheckInterval]) -> some View {
        HStack {
            Text(title).font(.callout).accessibilityHidden(true)
            Spacer()
            Picker(title, selection: selection) {
                ForEach(options) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func help(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Compact network state of one AI group: "VPN 3", "direct 1" (real IP, allowed), "leak 1", "blocked 2", or "no network".
struct NetLabel: View {
    let group: AIGroup
    var body: some View {
        HStack(spacing: 4) {
            if group.direct > 0 { tag("leak \(group.direct)", .red, "Connected around the VPN with your real IP") }
            if group.allowed > 0 { tag("direct \(group.allowed)", .orange, "Direct on purpose (Russian site, VPN server or direct exception): that server sees your real IP") }
            if group.vpn > 0 { tag("VPN \(group.vpn)", .secondary, "Connections through the VPN tunnel") }
            if group.blocked > 0 { tag("blocked \(group.blocked)", .secondary, "Attempts the kill switch stopped") }
            if group.direct + group.allowed + group.vpn + group.blocked == 0 {
                Text("idle").font(.system(size: 10)).foregroundStyle(.tertiary).help("No network connections right now")
            }
        }
    }
    private func tag(_ text: String, _ color: Color, _ help: String) -> some View {
        Text(text).font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundStyle(color).help(help)
    }
}
