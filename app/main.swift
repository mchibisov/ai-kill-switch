// Entry point. Everything else: App.swift (menu bar, dialogs, Orca), Store.swift (state),
// Views.swift (popover), Settings.swift, Updater.swift, Core.swift (scripts, kill switch, parsing).
//   AIKillSwitch --snapshot <dir>   render the popover, settings and docs to PNG (light and dark), then exit
import Cocoa
import SwiftUI

let args = CommandLine.arguments
if args.dropFirst().elementsEqual(["--guard"]) {
    guard getuid() == 0 else { exit(1) }
    let child = Process()
    child.executableURL = URL(fileURLWithPath: KillSwitch.path)
    child.arguments = ["check"]
    do {
        try child.run()
        child.waitUntilExit()
        exit(child.terminationStatus)
    } catch {
        fputs("Could not run ks check: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}
if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let store = Store(live: false)
    store.refreshAll()
    store.refreshDirect()
    store.refreshSubscription()
    store.refreshAppSettings()
    // Let the async reads finish before laying out the native controls.
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let noop = PopoverActions(sleepOrca: {}, turnOffAll: {}, showProcesses: {}, cleanUp: {}, openSettings: {})
            for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
                let views: [(String, AnyView)] = [
                    ("popover", AnyView(PopoverView(store: store, actions: noop))),
                    ("settings", AnyView(SettingsTab(store: store, tab: "protection").padding(16).frame(width: 560))),
                    ("settings-vpn", AnyView(SettingsTab(store: store, tab: "vpn").padding(16).frame(width: 560))),
                    ("settings-monitoring", AnyView(SettingsTab(store: store, tab: "monitoring").padding(16).frame(width: 560))),
                    ("settings-about", AnyView(SettingsTab(store: store, tab: "about").padding(16).frame(width: 560))),
                    ("docs", AnyView(DocsView(blocks: DocBlock.parse(
                        DocsWindow.manualURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""), scrolls: false).frame(width: 680))),
                ]
                for (kind, view) in views {
                    let content = view.environment(\.colorScheme, scheme)
                        .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.96))
                    let host = NSHostingView(rootView: content)
                    host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    host.frame.size = host.fittingSize
                    host.layoutSubtreeIfNeeded()
                    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    guard let png = bitmap.representation(using: .png, properties: [:]) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    try png.write(to: dir.appendingPathComponent("\(kind)-\(name).png"))
                }
            }
            exit(0)
        } catch {
            fputs("Snapshot failed: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
    app.run()
}

let app = NSApplication.shared
let bundlePath = Bundle.main.bundleURL.resolvingSymlinksInPath().path
let installPath = Updater.destination.path
if bundlePath != installPath {
    let alert = NSAlert()
    alert.messageText = "Install AI Kill Switch in Applications"
    alert.informativeText = bundlePath.hasPrefix("/Library/")
        ? "Run the release installer to move this copy to \(installPath)."
        : "Move AI Kill Switch.app to /Applications, then open it there."
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Installation Guide")
    raise(alert)
    if alert.runModal() == .alertSecondButtonReturn {
        NSWorkspace.shared.open(URL(string: "https://github.com/mchibisov/ai-kill-switch/releases/latest")!)
    }
    exit(0)
}

// One instance only: a second copy (login item plus a manual start) quits at once.
// The old build (AIControl, bundle id local.ai-control, until 01.12.2026) is closed too.
for old in NSRunningApplication.runningApplications(withBundleIdentifier: "local.ai-control") {
    old.terminate()
}
let me = ProcessInfo.processInfo.processIdentifier
if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != me }) {
    exit(0)
}

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
