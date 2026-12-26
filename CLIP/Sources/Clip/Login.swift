import AppKit
import ServiceManagement

/// Opening at login, and coming back after a crash. launchd does both, with one
/// small file in ~/Library/LaunchAgents. It starts CLIP again only if CLIP
/// ended by accident: after Quit it stays closed until it is opened, or until
/// the next login.
enum Login {
    private static let environment = ProcessInfo.processInfo.environment
    // A copy with data of its own, like a test, only gets this if it says under which name.
    private static let isAllowed = environment["CLIP_DATA"] == nil || environment["CLIP_AGENT"] != nil
    private static let label = environment["CLIP_AGENT"] ?? "local.clip.app.agent"
    private static let file = (environment["CLIP_AGENT_FOLDER"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")).appendingPathComponent("\(label).plist")
    private static var domain: String { "gui/\(getuid())" }

    /// launchd started this copy, and would start it again after a crash.
    static let isWatched = environment["XPC_SERVICE_NAME"] == label
    static var isOn: Bool { isAllowed && FileManager.default.fileExists(atPath: file.path) && !needsApproval }
    /// Turned off by the user in System Settings. CLIP does not argue.
    private static var needsApproval: Bool { SMAppService.statusForLegacyPlist(at: file) == .requiresApproval }

    /// Returns what there is to say, if anything. `handOver` ends this copy, for the one that launchd watches.
    static func toggle(handOver: () -> Void) -> String {
        guard isAllowed else { return "Not available in this copy." }
        if isOn {
            do { try FileManager.default.removeItem(at: file) } catch { return "Not changed: \(error.localizedDescription)" }
            // Taking its own service away would end CLIP now. It goes with the end of the session.
            if !isWatched { launchctl("bootout", "\(domain)/\(label)") }
            return ""
        }
        do { try write() } catch { return "Not changed: \(error.localizedDescription)" }
        if needsApproval { return "Allow CLIP in System Settings, under General > Login Items." }
        // The way of earlier builds, which could not recover from a crash.
        if environment["CLIP_DATA"] == nil, SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
        if !isWatched { if start() { handOver() } else { return "On from the next login." } }
        return ""
    }

    /// Opened by hand while this is on: launchd should be the one who starts CLIP. True if it did.
    static func passOn() -> Bool {
        guard isOn, !isWatched else { return false }
        // CLIP may have moved.
        try? write()
        return start()
    }

    private static func start() -> Bool {
        launchctl("bootstrap", domain, file.path)
        return launchctl("kickstart", "\(domain)/\(label)") == 0
    }

    private static func write() throws {
        guard let program = Bundle.main.executablePath else { throw CocoaError(.fileNoSuchFile) }
        var job: [String: Any] = [
            "Label": label, "ProgramArguments": [program], "AssociatedBundleIdentifiers": ["local.clip.app"],
            "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false], "ProcessType": "Interactive",
        ]
        let kept = environment.filter { ["CLIP_DATA", "CLIP_PASTEBOARD", "CLIP_AGENT", "CLIP_AGENT_FOLDER"].contains($0.key) }
        if !kept.isEmpty { job["EnvironmentVariables"] = kept }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: file, options: .atomic)
    }

    @discardableResult
    private static func launchctl(_ arguments: String...) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

/// Keeps a CLIP that fails again and again from being started for ever.
enum Restarts {
    private static func file(_ directory: URL) -> URL { directory.appendingPathComponent("starts") }
    /// False after the fifth start within five minutes without a proper end.
    static func mayGoOn(_ directory: URL, now: Date = Date()) -> Bool {
        let recent = ((try? String(contentsOf: file(directory), encoding: .utf8)) ?? "").split(separator: "\n").compactMap { Double($0) }.filter { now.timeIntervalSince1970 - $0 < 300 }
        guard recent.count < 5 else { forget(directory); return false }
        try? (recent + [now.timeIntervalSince1970]).map { String($0) }.joined(separator: "\n").write(to: file(directory), atomically: false, encoding: .utf8)
        return true
    }
    static func forget(_ directory: URL) { try? FileManager.default.removeItem(at: file(directory)) }
}
