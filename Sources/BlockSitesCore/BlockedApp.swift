import Foundation

/// An app the user chose to block, identified by bundle id and by the
/// path of its `.app` bundle when it was picked. Both are kept: the bundle
/// id still matches if the app is moved or copied, and the path catches
/// helper processes and apps whose bundle id cannot be read.
public struct BlockedApp: Codable, Hashable, Identifiable {
    public let bundleID: String
    public let name: String
    public let path: String

    public var id: String { bundleID.lowercased() }

    public init(bundleID: String, name: String, path: String) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
    }
}

/// Which apps may be blocked, and whether a running process belongs to a
/// blocked app. Pure logic, shared by the app (NSWorkspace) and the root
/// enforcer (process table), so both sides apply the same rules.
public enum AppBlockPolicy {

    /// Bundle ids of Null Mode itself, current and legacy.
    public static let ownBundleIDs: Set<String> = [
        "com.nullmode.mac",
        "com.monkmode.app",
        "com.monkmode.mac",
    ]

    /// Any bundle id under these belongs to Null Mode or a pre-rebrand
    /// build of it (MonkMode, BlockSites).
    public static let ownBundleIDPrefixes: [String] = [
        "com.nullmode.",
        "com.monkmode.",
        "com.blocksites.",
    ]

    static func isOwn(_ lowercasedID: String) -> Bool {
        ownBundleIDs.contains(lowercasedID) || ownBundleIDPrefixes.contains { lowercasedID.hasPrefix($0) }
    }

    /// Apps that must keep working: the desktop shell, the things macOS
    /// needs to stay usable, and the tools to inspect or recover the Mac.
    /// Compared lowercased.
    public static let protectedBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.loginwindow",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.spotlight",
        "com.apple.windowmanager",
        "com.apple.securityagent",
        "com.apple.coreservices.uiagent",
        "com.apple.systempreferences",
        "com.apple.settings",
        "com.apple.activitymonitor",
        "com.apple.terminal",
        "com.apple.console",
        "com.apple.diskutility",
        "com.apple.keychainaccess",
        "com.apple.installer",
        "com.apple.softwareupdate",
        "com.apple.screensaver.engine",
    ]

    /// Locations of system software. Anything inside is never blocked.
    /// `/System/Applications/` itself is not here: Music, Messages or TV
    /// are fair targets; its Utilities folder is.
    public static let protectedPathPrefixes: [String] = [
        "/System/Library/",
        "/System/Applications/Utilities/",
        "/Library/Apple/",
        "/usr/",
        "/bin/",
        "/sbin/",
        "/Library/Application Support/NullMode/",
    ]

    /// Why an app cannot be blocked, or nil if it can.
    public enum Rejection: Equatable {
        case missingIdentity
        case nullMode
        case system
    }

    /// Checks one app against the rules. `extraProtectedBundleIDs` lets the
    /// running app add its own bundle id (a debug build may differ).
    public static func rejection(bundleID: String, path: String,
                                 extraProtectedBundleIDs: Set<String> = []) -> Rejection? {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalized = normalizePath(path)
        guard !id.isEmpty, normalized.hasPrefix("/"), normalized.lowercased().hasSuffix(".app"),
              !containsControlCharacters(bundleID), !containsControlCharacters(path) else {
            return .missingIdentity
        }
        let extra = Set(extraProtectedBundleIDs.map { $0.lowercased() })
        if isOwn(id) || extra.contains(id) {
            return .nullMode
        }
        if protectedBundleIDs.contains(id) {
            return .system
        }
        let lowerPath = normalized.lowercased() + "/"
        if protectedPathPrefixes.contains(where: { lowerPath.hasPrefix($0.lowercased()) }) {
            return .system
        }
        return nil
    }

    public static func isBlockable(bundleID: String, path: String,
                                   extraProtectedBundleIDs: Set<String> = []) -> Bool {
        rejection(bundleID: bundleID, path: path, extraProtectedBundleIDs: extraProtectedBundleIDs) == nil
    }

    /// Drops apps that may not be blocked and duplicates (same bundle id,
    /// case-insensitive; first one wins), then sorts by name. Both the app
    /// before writing the config and the enforcer after reading it run
    /// this, so a hand-edited config cannot make the daemon kill Finder.
    public static func sanitize(_ apps: [BlockedApp],
                                extraProtectedBundleIDs: Set<String> = []) -> [BlockedApp] {
        var seen = Set<String>()
        var result: [BlockedApp] = []
        for app in apps {
            guard isBlockable(bundleID: app.bundleID, path: app.path,
                              extraProtectedBundleIDs: extraProtectedBundleIDs) else { continue }
            guard seen.insert(app.id).inserted else { continue }
            result.append(BlockedApp(bundleID: app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines),
                                     name: app.name,
                                     path: normalizePath(app.path)))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The blocked app a process belongs to, if any. A process matches when
    /// its bundle id equals a blocked one, or its executable sits inside a
    /// blocked `.app` (helpers such as "Slack Helper" included). A process
    /// that is itself protected never matches.
    public static func match(bundleID: String?, executablePath: String?,
                             in blocked: [BlockedApp]) -> BlockedApp? {
        guard !blocked.isEmpty else { return nil }
        if let exe = executablePath, isProtectedLocation(exe) { return nil }
        if let id = bundleID?.lowercased(), !id.isEmpty {
            if protectedBundleIDs.contains(id) || isOwn(id) { return nil }
            if let hit = blocked.first(where: { $0.id == id }) { return hit }
        }
        if let exe = executablePath {
            let lowerExe = normalizePath(exe).lowercased()
            if let hit = blocked.first(where: { lowerExe.hasPrefix(normalizePath($0.path).lowercased() + "/") }) {
                return hit
            }
        }
        return nil
    }

    /// The outermost `.app` bundle that contains `path`, e.g.
    /// `/Applications/Slack.app` for
    /// `/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper`.
    public static func enclosingAppBundlePath(of path: String) -> String? {
        let components = normalizePath(path).split(separator: "/", omittingEmptySubsequences: true)
        var built = ""
        for component in components {
            built += "/" + component
            if component.lowercased().hasSuffix(".app") {
                return built
            }
        }
        return nil
    }

    static func isProtectedLocation(_ path: String) -> Bool {
        let lower = normalizePath(path).lowercased() + "/"
        return protectedPathPrefixes.contains { lower.hasPrefix($0.lowercased()) }
    }

    static func normalizePath(_ path: String) -> String {
        var p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    private static func containsControlCharacters(_ s: String) -> Bool {
        s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}
