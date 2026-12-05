// Self-updater, ported from Agent Awake (no Sparkle: the app is ad-hoc signed and built without Xcode).
// latest.json holds one token made by scripts/signing/token.js:
// base64url(payload).base64url(Ed25519). Only the signed payload is trusted. The zip it names
// must match size and sha256, unpack to a valid bundle of that exact version, and be newer
// than this app. A user-writable bundle is swapped in place atomically and a helper relaunches
// it, putting the old one back if the new one does not start. A root-owned copy in /Applications
// is replaced through an administrator prompt.
import AppKit
import CryptoKit
import Darwin

struct UpdateManifest: Equatable {
    let version: String
    let build: String
    let url: URL
    let sha256: String
    let size: Int
    let minOS: String
    let notes: String
}

enum UpdateError: Error, Equatable {
    case network, signature, manifest, os(String), notNewer, size, checksum, bundle, cancelled, install
    var text: String {
        switch self {
        case .network: return "Could not reach GitHub. Try again later."
        case .signature: return "The update is not signed by the developer. Nothing was installed."
        case .manifest: return "The update description is damaged. Nothing was installed."
        case .os(let v): return "This update needs macOS \(v) or newer."
        case .notNewer: return "You have the latest version."
        case .size, .checksum: return "The download is damaged. Nothing was installed."
        case .bundle: return "The downloaded app failed the signature check. Nothing was installed."
        case .cancelled: return "Update cancelled."
        case .install: return "Could not replace the app. The current version is untouched."
        }
    }
}

enum Updater {
    static let appName = "AI Kill Switch.app"
    static let bundleID = "local.ai-kill-switch"
    static let manifestURL = URL(string: "https://github.com/mchibisov/ai-kill-switch/releases/latest/download/latest.json")!
    static let destination = URL(fileURLWithPath: "/Applications", isDirectory: true).appendingPathComponent(appName)
    static var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    static var currentBuild: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0" }
    static let supportDir = NSHomeDirectory() + "/Library/Application Support/ai-kill-switch"
    /// The new app writes its build here when it starts; the relaunch helper waits for it.
    static let launchMarker = supportDir + "/update-launched"

    // MARK: Manifest

    static func b64url(_ s: Substring) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }

    /// The payload if the token is signed by the update key, else nil.
    static func verify(_ token: String, key: String = UPDATE_PUBLIC_KEY) -> [String: Any]? {
        guard token.utf8.count <= 16384 else { return nil }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let body = b64url(parts[0]), let sig = b64url(parts[1]), sig.count == 64,
              let raw = Data(base64Encoded: key),
              let pk = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              pk.isValidSignature(sig, for: body),
              let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              o["a"] as? String == "ai-kill-switch", o["v"] as? Int == 1, o["t"] as? String == "update"
        else { return nil }
        return o
    }

    static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    static func parse(_ data: Data, key: String = UPDATE_PUBLIC_KEY) throws -> UpdateManifest {
        guard let outer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = outer["manifest"] as? String else { throw UpdateError.manifest }
        guard let p = verify(token, key: key) else { throw UpdateError.signature }
        guard let version = p["version"] as? String, matches(version, #"^\d{1,4}(\.\d{1,4}){1,2}$"#),
              let build = p["build"] as? String, matches(build, #"^\d{1,12}$"#),
              let us = p["url"] as? String, let url = URL(string: us), url.scheme == "https", url.host != nil,
              let sha = p["sha256"] as? String, matches(sha, #"^[0-9a-f]{64}$"#),
              let size = p["size"] as? Int, size > 0, size < 200_000_000,
              let minOS = p["minOS"] as? String, matches(minOS, #"^\d{1,3}(\.\d{1,3}){0,2}$"#)
        else { throw UpdateError.manifest }
        let notes = (p["notes"] as? [String: String]) ?? [:]
        return UpdateManifest(version: version, build: build, url: url, sha256: sha, size: size, minOS: minOS,
                              notes: notes["en"] ?? notes["ru"] ?? "")
    }

    /// -1, 0, 1 by numeric components (1.10 > 1.9).
    static func compare(_ a: String, _ b: String) -> Int {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        return 0
    }

    /// Strictly newer than this app (also stops a replayed old manifest).
    static func isNewer(_ m: UpdateManifest) -> Bool {
        let c = compare(m.version, currentVersion)
        if c != 0 { return c > 0 }
        return (Int(m.build) ?? 0) > (Int(currentBuild) ?? 0)
    }

    static func osSupports(_ minOS: String) -> Bool {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return compare("\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)", minOS) >= 0
    }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.urlCache = nil
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 600
        return URLSession(configuration: c)
    }()

    /// The newer update, nil when up to date. Completion on a background queue.
    static func check(completion: @escaping (Result<UpdateManifest?, UpdateError>) -> Void) {
        session.dataTask(with: manifestURL) { data, resp, _ in
            guard let data, (resp as? HTTPURLResponse)?.statusCode == 200, data.count < 65536 else {
                completion(.failure(.network)); return
            }
            do {
                let m = try parse(data)
                guard isNewer(m) else { completion(.success(nil)); return }
                guard osSupports(m.minOS) else { completion(.failure(.os(m.minOS))); return }
                completion(.success(m))
            } catch let e as UpdateError { completion(.failure(e)) } catch { completion(.failure(.manifest)) }
        }.resume()
    }

    // MARK: Download and stage

    static func sha256(of url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try? h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// The destination can be replaced without an administrator (a copy in /Applications).
    static var userWritable: Bool {
        let dest = destination, parent = dest.deletingLastPathComponent()
        return access(parent.path, W_OK) == 0 && access(dest.path, W_OK) == 0
    }

    /// `zip` is kept for the administrator path, which verifies and unpacks it again as root.
    struct Staged { let work: URL; let app: URL; let zip: URL; let manifest: UpdateManifest }

    /// Downloads, checks and unpacks the update. Blocking: call off the main thread.
    static func stage(_ m: UpdateManifest) throws -> Staged {
        guard isNewer(m) else { throw UpdateError.notNewer }
        let fm = FileManager.default
        // Same volume as the destination when we can write there (the swap is then one rename).
        let near = userWritable ? destination.deletingLastPathComponent() : fm.temporaryDirectory
        guard let work = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: near, create: true)
        else { throw UpdateError.install }
        func fail(_ e: UpdateError) -> UpdateError { try? fm.removeItem(at: work); return e }

        let zip = work.appendingPathComponent("update.zip")
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        session.downloadTask(with: m.url) { tmp, resp, err in
            if let tmp, err == nil, (resp as? HTTPURLResponse)?.statusCode == 200 {
                ok = (try? fm.moveItem(at: tmp, to: zip)) != nil
            }
            sem.signal()
        }.resume()
        sem.wait()
        guard ok else { throw fail(.network) }
        let got = ((try? fm.attributesOfItem(atPath: zip.path))?[.size] as? NSNumber)?.intValue ?? -1
        guard got == m.size else { throw fail(.size) }
        guard sha256(of: zip) == m.sha256 else { throw fail(.checksum) }

        let x = work.appendingPathComponent("x")
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, x.path]) == 0 else { throw fail(.bundle) }
        let app = x.appendingPathComponent(appName)
        guard (try? fm.contentsOfDirectory(atPath: x.path)) == [appName],
              run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0,
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleShortVersionString"] as? String == m.version,
              info["CFBundleVersion"] as? String == m.build
        else { throw fail(.bundle) }
        return Staged(work: work, app: app, zip: zip, manifest: m)
    }

    // MARK: Install

    /// Swaps the staged bundle into a user-writable destination in one rename. Afterwards
    /// `staged.app` holds the old bundle (the backup). On a failed check the swap is undone.
    static func swapIn(_ s: Staged) throws {
        let dest = destination.path
        guard renamex_np(s.app.path, dest, UInt32(RENAME_SWAP)) == 0 else { throw UpdateError.install }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", dest]) == 0 else { undo(s); throw UpdateError.install }
    }

    static func undo(_ s: Staged) {
        renamex_np(s.app.path, destination.path, UInt32(RENAME_SWAP))
        try? FileManager.default.removeItem(at: s.work)
    }

    /// Where the previous root-owned copy stays after an update (restore it by hand if needed).
    static var systemBackup: String { destination.deletingLastPathComponent().path + "/.AI Kill Switch.previous.app" }

    /// The root-owned copy. Everything the user could still change (the work folder) is checked
    /// again as root: the zip is copied into a root-only folder, its sha256 must match the signed
    /// manifest, and it is unpacked and checked there (bundle id, version, build, code signature)
    /// before it replaces the copy. The previous copy is kept at `systemBackup`.
    static func adminInstall(_ s: Staged) throws {
        let script = """
        set -eu
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        dest="$1"; zip="$2"; sha="$3"; id="$4"; ver="$5"; build="$6"; backup="$7"
        [ -L "$dest" ] && exit 1
        stage=$(mktemp -d "$(dirname "$dest")/.ai-kill-switch.XXXXXX")
        chmod 700 "$stage"
        trap 'if [ ! -e "$dest" ] && [ -e "$backup" ]; then mv "$backup" "$dest"; fi; rm -rf "$stage"' EXIT
        cp "$zip" "$stage/update.zip"
        [ "$(shasum -a 256 "$stage/update.zip" | awk '{print $1}')" = "$sha" ]
        ditto -x -k "$stage/update.zip" "$stage/x"
        [ "$(ls -A "$stage/x")" = "AI Kill Switch.app" ]
        app="$stage/x/AI Kill Switch.app"
        info="$app/Contents/Info.plist"
        [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$info")" = "$id" ]
        [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info")" = "$ver" ]
        [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info")" = "$build" ]
        chown -R root:wheel "$app"
        chmod -RN "$app"
        chmod -R go-w "$app"
        codesign --verify --deep --strict "$app"
        rm -rf "$backup"
        mv "$dest" "$backup"
        mv "$app" "$dest"
        """
        let apple = """
        on run argv
            set cmd to "/bin/bash -c " & quoted form of item 1 of argv & " update"
            repeat with i from 2 to count of argv
                set cmd to cmd & " " & quoted form of item i of argv
            end repeat
            do shell script cmd with administrator privileges
        end run
        """
        let m = s.manifest
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", apple, "--", script, destination.path, s.zip.path, m.sha256, bundleID, m.version, m.build, systemBackup]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        guard (try? p.run()) != nil else { throw UpdateError.install }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw out.contains("(-128)") ? UpdateError.cancelled : UpdateError.install }
    }

    /// After the swap: a detached shell waits for this process to exit, opens the new bundle,
    /// and waits for its launch marker. Without one in 30 s it puts the old bundle back (when
    /// there is a user-owned backup).
    static func relaunch(_ s: Staged) throws {
        try? FileManager.default.removeItem(atPath: launchMarker)
        let script = s.work.appendingPathComponent("relaunch.sh")
        let text = """
        pid=$1; dest=$2; backup=$3; marker=$4; build=$5; work=$6
        i=0; while kill -0 "$pid" 2>/dev/null && [ $i -lt 600 ]; do sleep 0.1; i=$((i+1)); done
        /usr/bin/open "$dest"
        i=0; while [ $i -lt 300 ]; do
          if [ "$(cat "$marker" 2>/dev/null)" = "$build" ]; then rm -rf "$work"; exit 0; fi
          sleep 0.1; i=$((i+1))
        done
        if [ -d "$backup" ] && [ -w "$dest" ]; then
          mv "$dest" "$work/failed.app" && mv "$backup" "$dest" && /usr/bin/open "$dest"
        fi
        rm -rf "$work"
        exit 1
        """
        do { try text.write(to: script, atomically: true, encoding: .utf8) } catch { throw UpdateError.install }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [script.path, String(getpid()), destination.path, s.app.path, launchMarker, s.manifest.build, s.work.path]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw UpdateError.install }
    }

    /// Called at every launch: tells a waiting relaunch helper that this build started.
    static func markLaunched() {
        try? FileManager.default.createDirectory(atPath: supportDir, withIntermediateDirectories: true)
        try? currentBuild.write(toFile: launchMarker, atomically: true, encoding: .utf8)
    }
}
