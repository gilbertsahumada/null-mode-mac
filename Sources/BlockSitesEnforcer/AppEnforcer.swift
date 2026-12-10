import Foundation
import Darwin
import NullModeCore

/// Root-side app blocking. Walks the process table, and any process whose
/// executable belongs to a blocked app (by bundle path, or by the bundle id
/// of its enclosing `.app`) gets SIGTERM, then SIGKILL if it is still alive.
///
/// This is the strict layer: it runs inside the LaunchDaemon, so quitting
/// the Null Mode app does not stop it. The app does the instant part
/// (NSWorkspace launch notifications); this catches everything else within
/// `sweepInterval` seconds.
final class AppEnforcer {
    /// Seconds between sweeps while the daemon stays awake.
    static let sweepInterval: TimeInterval = 2
    /// How long one launchd run keeps sweeping. Below the 60 s
    /// `StartInterval`, so runs never overlap.
    static let runBudget: TimeInterval = 55
    /// Grace between SIGTERM and SIGKILL.
    static let killGrace: TimeInterval = 1.5

    private let apps: [BlockedApp]
    private let selfPID = getpid()
    /// Bundle path → bundle id (nil if unreadable). Bundles don't change
    /// identity mid-run, so cache for the life of the process.
    private var bundleIDCache: [String: String?] = [:]

    init(apps: [BlockedApp]) {
        self.apps = AppBlockPolicy.sanitize(apps)
    }

    var isEmpty: Bool { apps.isEmpty }

    /// Sweeps every `sweepInterval` until `runBudget` elapses or `endTime`
    /// passes. The caller handles expiry cleanup.
    func run(until endTime: Date) {
        guard !apps.isEmpty else { return }
        let deadline = min(Date().addingTimeInterval(Self.runBudget), endTime)
        repeat {
            sweep()
            Thread.sleep(forTimeInterval: Self.sweepInterval)
        } while Date() < deadline
    }

    /// One pass: TERM every matching process, wait, KILL survivors.
    func sweep() {
        let targets = matchingProcesses()
        guard !targets.isEmpty else { return }
        for (pid, app) in targets {
            if kill(pid, SIGTERM) == 0 {
                enforcerLog("Closed blocked app \(app.name) (pid \(pid))")
            }
        }
        Thread.sleep(forTimeInterval: Self.killGrace)
        for (pid, _) in targets where isAlive(pid) {
            kill(pid, SIGKILL)
        }
    }

    private func matchingProcesses() -> [(pid_t, BlockedApp)] {
        var result: [(pid_t, BlockedApp)] = []
        for pid in allPIDs() where pid > 1 && pid != selfPID {
            guard let exe = executablePath(of: pid) else { continue }
            let bundlePath = AppBlockPolicy.enclosingAppBundlePath(of: exe)
            let bundleID = bundlePath.flatMap { bundleIdentifier(atBundlePath: $0) }
            if let app = AppBlockPolicy.match(bundleID: bundleID, executablePath: exe, in: apps) {
                result.append((pid, app))
            }
        }
        return result
    }

    private func allPIDs() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        return Array(pids.prefix(Int(count)))
    }

    private func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private func bundleIdentifier(atBundlePath path: String) -> String? {
        if let cached = bundleIDCache[path] { return cached }
        let plist = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
        var id: String?
        if let data = try? Data(contentsOf: plist),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            id = dict["CFBundleIdentifier"] as? String
        }
        bundleIDCache[path] = id
        return id
    }

    private func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
