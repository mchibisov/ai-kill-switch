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
            banners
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

    // One-time star offer, a new version, and a quiet hint to add the subscription.
    @ViewBuilder private var banners: some View {
        if store.showStarOffer {
            Banner(icon: "star", text: "Protection is on. AI Kill Switch is free and open source: a star helps others find it.",
                   button: "Star on GitHub", color: .yellow) {
                NSWorkspace.shared.open(repoURL)
                store.showStarOffer = false
            }
        }
        if let m = store.update {
            Banner(icon: "arrow.down.circle", text: "Version \(m.version) is available.", button: "Install", color: .blue) {
                store.onInstallUpdate?()
            }
            .disabled(store.updateBusy)
        }
        if store.needsSubscriptionHint {
            VStack(alignment: .leading, spacing: 6) {
                Label("Add your subscription so \(store.ks.vpnClient ?? "the VPN client") can ping and switch servers while protection is on.",
                      systemImage: "server.rack")
                    .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Add…") { store.settingsTab = "vpn"; actions.openSettings() }
                    Button("Not Now") { store.subscriptionHintDismissed = true }
                }
                .controlSize(.small)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.12)))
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
    // Happ keeps its Xray config private: only the client name is shown.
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
                        let name = v.client.lowercased() == "incy" ? "Kill Switch" : "Capture all"
                        Pill(text: v.captureAll ? name : "\(name) off", color: v.captureAll ? .green : .red)
                    }
                }
                if !v.routingAvailable {
                    Text("\(v.client) does not expose its routing rules. Settings → Checks → Exit Country shows the exit.")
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
                    .help("Allowed by the kill switch on purpose, but that server sees your real IP. Turning off Russian sites without VPN (Settings → Protection) removes the Russian and VPN-server exceptions.")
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
            Button { store.settingsTab = "protection"; actions.openSettings() } label: { Image(systemName: "gearshape") }.help("Settings")
            Menu {
                if let m = store.update {
                    Button("Install Update \(m.version)") { store.onInstallUpdate?() }
                } else {
                    Button("Check for Updates…") { store.onCheckUpdates?() }
                }
                Button("Documentation") { DocsWindow.show() }
                Divider()
                Button("Star on GitHub") { NSWorkspace.shared.open(repoURL) }
                Button("Support the Project (coming later)") {}.disabled(true)
                Divider()
                Button("Quit AI Kill Switch") { NSApp.terminate(nil) }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More")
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
