// Core plumbing: scripts, kill switch control, status parsing.
import Cocoa

let home = NSHomeDirectory()
// Scripts ship inside the app bundle (Contents/Resources/bin), so the app works from any location.
let binDir = (Bundle.main.resourceURL?.appendingPathComponent("bin").path ?? "") + "/"
/// Kill switch sources inside the bundle, used by Install Kill Switch….
let bundledKS = Bundle.main.resourceURL?.appendingPathComponent("killswitch/ks").path ?? ""
/// Clients whose tunnels the kill switch recognizes. Kept in one place for Settings and docs.
let supportedVPNClients = "Happ, INCY, OneXray, OneXraySE"
let orcaID = "com.stablyai.orca"
let orcaIcon = NSImage(contentsOfFile: "/Applications/Orca.app/Contents/Resources/icon.icns")
let aiApps: Set<String> = [
    orcaID, "com.anthropic.claudefordesktop", "com.openai.codex",
    "ai.opencode.desktop", "ai.kilo.desktop", "com.google.antigravity", "com.todesktop.230313mzl4w4u92",
    "com.exafunction.windsurf", "ai.elementlabs.lmstudio", "com.electron.ollama",
]

// MARK: - Scripts

let scriptEnv: [String: String] = {
    var env = ProcessInfo.processInfo.environment
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-lc", "printf %s \"$PATH\""]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    if (try? p.run()) != nil {
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if let path = String(data: data, encoding: .utf8), !path.isEmpty { env["PATH"] = path }
    }
    env["LANG"] = "en_US.UTF-8"
    env["PYTHONDONTWRITEBYTECODE"] = "1"   // the bundle may be root-owned
    return env
}()

struct ScriptResult {
    let code: Int32
    let output: String
    var json: [String: Any]? {
        guard let data = output.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

/// Runs an executable (absolute path, or a name inside bin/) off the main thread.
func runTool(_ path: String, _ args: [String] = [], done: @escaping (ScriptResult) -> Void) {
    let exe = path.hasPrefix("/") ? path : binDir + path
    DispatchQueue.global(qos: .userInitiated).async {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = scriptEnv
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        var result = ScriptResult(code: -1, output: "could not start \((exe as NSString).lastPathComponent)")
        if FileManager.default.isExecutableFile(atPath: exe), (try? p.run()) != nil {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            result = ScriptResult(code: p.terminationStatus, output: String(data: data, encoding: .utf8) ?? "")
        }
        DispatchQueue.main.async { done(result) }
    }
}

// MARK: - Kill switch

enum KillSwitch {
    static let path = "/usr/local/bin/ks"

    enum Authorization { case passwordless, administrator }

    static func run(_ args: [String], authorization: Authorization, done: @escaping (Int32, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result: (Int32, String)
            switch authorization {
            case .passwordless:
                result = exec("/usr/bin/sudo", ["-kn", "--", path] + args)
            case .administrator:
                result = touchID(args) ?? adminDialog(args)
            }
            DispatchQueue.main.async { done(result.0, result.1) }
        }
    }

    /// A dedicated pseudo terminal lets pam_tid prompt without reusing a cached sudo credential.
    private static func touchID(_ args: [String]) -> (Int32, String)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        p.arguments = ["-q", "/dev/null", "/usr/bin/sudo", "-k", "-p", "KS_PASSWORD_PROMPT:", "--", path] + args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = Pipe()
        guard (try? p.run()) != nil else { return nil }
        var output = Data()
        let prompt = Data("KS_PASSWORD_PROMPT:".utf8)
        while true {
            let data = pipe.fileHandleForReading.availableData
            if data.isEmpty { break }
            output.append(data)
            if output.range(of: prompt) != nil {
                if p.isRunning { p.terminate() }
                break
            }
        }
        p.waitUntilExit()
        if output.range(of: prompt) != nil { return nil }
        let message = String(decoding: output, as: UTF8.self).replacingOccurrences(of: "\r", with: "")
        return (p.terminationStatus, message)
    }

    /// Installs ks from the app bundle (trial mode: protection turns itself off after 3 minutes
    /// unless the user confirms with Keep Protection).
    static func installFromBundle(done: @escaping (Int32, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = adminDialog(["install"], executable: bundledKS)
            DispatchQueue.main.async { done(result.0, result.1) }
        }
    }

    private static func adminDialog(_ args: [String], executable: String = path) -> (Int32, String) {
        let script = """
        on run argv
            set commandText to ""
            repeat with arg in argv
                set commandText to commandText & " " & quoted form of (contents of arg)
            end repeat
            do shell script commandText with administrator privileges
        end run
        """
        let result = exec("/usr/bin/osascript", ["-e", script, "--", executable] + args)
        return result.1.contains("(-128)") ? (1, "Cancelled") : result
    }

    private static func exec(_ exe: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        guard (try? p.run()) != nil else { return (-1, "could not start \(exe)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}

struct KillSwitchStatus {
    enum State { case unknown, notInstalled, on, off, paused }
    var state: State = .unknown
    var vpnUp: Bool? = nil
    var pauseUntil: Date? = nil
    var trialUntil: Date? = nil
    var detail = ""
    var tunIP: String?
    var vpnClient: String?
    var autostart: Bool?
    var strict: Bool?
    var dnsGuard: Bool?
    var ruNetworks: Int?
    var ruUpdated: Date?

    /// Accepts `ks status --json` ({"enabled":bool,"paused":bool,"vpn":bool,...}) or the text form.
    static func parse(_ r: ScriptResult) -> KillSwitchStatus {
        if r.code == -1 { return KillSwitchStatus(state: .notInstalled, vpnUp: nil, detail: "ks is not installed") }
        if let j = r.json {
            var s = KillSwitchStatus()
            let enabled = (j["enabled"] as? Bool) ?? ((j["state"] as? String) == "on")
            let paused = (j["paused"] as? Bool) ?? ((j["state"] as? String) == "paused")
            switch j["state"] as? String {
            case "not_installed": s.state = j["installed"] as? Bool == true ? .off : .notInstalled
            case "error": s.state = .unknown
            default: s.state = paused ? .paused : (enabled ? .on : .off)
            }
            s.vpnUp = (j["vpn"] as? Bool) ?? (j["vpn_up"] as? Bool)
            s.tunIP = j["tun_ip"] as? String
            s.vpnClient = (j["vpn_client"] as? String).flatMap { $0.isEmpty ? nil : ($0.lowercased() == "incy" ? "INCY" : $0) }
            s.autostart = j["autostart"] as? Bool
            s.strict = j["strict"] as? Bool
            s.dnsGuard = j["dns_guard"] as? Bool
            s.ruNetworks = j["ru_file_networks"] as? Int
            if let t = j["ru_updated"] as? Double { s.ruUpdated = Date(timeIntervalSince1970: t) }
            s.detail = (j["detail"] as? String) ?? ""
            if let t = j["pause_until"] as? Double { s.pauseUntil = Date(timeIntervalSince1970: t) }
            if let t = j["trial_until"] as? Double { s.trialUntil = Date(timeIntervalSince1970: t) }
            return s
        }
        let t = r.output.lowercased()
        var s = KillSwitchStatus()
        if let line = t.split(separator: "\n").first(where: { $0.contains("kill switch") }) {
            if line.contains("пауз") || line.contains("pause") { s.state = .paused }
            else if line.contains("выкл") || line.contains(" off") { s.state = .off }
            else if line.contains("вкл") || line.contains(" on") { s.state = .on }
        }
        if let line = t.split(separator: "\n").first(where: { $0.hasPrefix("vpn") }) {
            s.vpnUp = !(line.contains("не ") || line.contains("отключ") || line.contains("down") || line.contains("off"))
        }
        s.detail = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return s
    }
}

// MARK: - VPN config audit (bin/vpn-audit --json)

struct VPNAudit {
    var loaded = false
    var error: String? = nil
    var profile = ""
    var client = ""
    var routingAvailable = true   // false for Happ, incy: their Xray config is not readable
    var captureAll = false
    var tunIP = ""
    var providerRouting = false
    var warnings: [String] = []
    var aiRouteSummary = ""

    static func parse(_ r: ScriptResult) -> VPNAudit {
        guard let j = r.json else { return VPNAudit(loaded: true, error: "vpn-audit gave no answer") }
        var a = VPNAudit(loaded: true)
        a.error = j["error"] as? String
        a.profile = j["profile"] as? String ?? ""
        a.client = j["client"] as? String ?? ""
        a.routingAvailable = j["routing_available"] as? Bool ?? true
        a.captureAll = j["capture_all"] as? Bool ?? false
        a.tunIP = j["tun_ip"] as? String ?? ""
        a.providerRouting = j["provider_routing"] as? Bool ?? false
        a.warnings = a.error == nil ? (j["warnings"] as? [String] ?? []) : []
        if let routes = j["ai_routes"] as? [[String: Any]], !routes.isEmpty {
            let counts = routes.reduce(into: [String: Int]()) { counts, route in
                counts[route["status"] as? String ?? "unknown", default: 0] += 1
            }
            let outcomes = [("proxy", "via proxy"), ("blocked", "blocked"), ("direct", "direct"), ("unknown", "unverified")]
            a.aiRouteSummary = outcomes.compactMap { status, label in
                counts[status].map { "\($0) \(label)" }
            }.joined(separator: ", ")
        }
        return a
    }
}

// MARK: - AI processes

struct AIGroup: Identifiable {
    var id: String { name }
    let name: String
    let processes: Int
    let mb: Int
    let age: Int
    let direct: Int
    var vpn = 0       // connections through the tunnel
    var allowed = 0   // RU, direct.conf, VPN server: allowed without VPN by design (real IP seen)
    var blocked = 0   // attempts the kill switch stops
}

func formatAge(_ s: Int) -> String {
    if s >= 86400 { return "\(s / 86400)d \(s % 86400 / 3600)h" }
    if s >= 3600 { return "\(s / 3600)h \(s % 3600 / 60)m" }
    return s >= 60 ? "\(s / 60)m" : "<1m"
}

func formatMB(_ mb: Int) -> String { mb >= 1024 ? String(format: "%.1f GB", Double(mb) / 1024) : "\(mb) MB" }
