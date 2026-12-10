import AppKit
import NullModeCore

/// Finds the apps a user can pick in "Apps": the usual application folders,
/// one level of subfolders deep (e.g. /Applications/Adobe …/), minus
/// everything `AppBlockPolicy` protects.
enum InstalledApps {
    static var searchDirectories: [URL] {
        let fm = FileManager.default
        var dirs = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
        ]
        dirs.append(fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"))
        return dirs
    }

    /// Null Mode's own bundle id at runtime, added to the protected set.
    static var ownBundleIDs: Set<String> {
        Set([Bundle.main.bundleIdentifier].compactMap { $0 })
    }

    static func scan() -> [BlockedApp] {
        var found: [BlockedApp] = []
        for dir in searchDirectories {
            for url in appURLs(in: dir, depth: 1) {
                if let app = blockedApp(at: url) { found.append(app) }
            }
        }
        return AppBlockPolicy.sanitize(found, extraProtectedBundleIDs: ownBundleIDs)
    }

    /// Reads one `.app` bundle. Nil if it has no bundle id.
    static func blockedApp(at url: URL) -> BlockedApp? {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !id.isEmpty else { return nil }
        let info = bundle.localizedInfoDictionary ?? [:]
        let name = (info["CFBundleDisplayName"] as? String)
            ?? FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return BlockedApp(bundleID: id, name: name, path: url.standardizedFileURL.path)
    }

    private static func appURLs(in dir: URL, depth: Int) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        var urls: [URL] = []
        for item in items {
            if item.pathExtension.lowercased() == "app" {
                urls.append(item)
            } else if depth > 0, (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                urls.append(contentsOf: appURLs(in: item, depth: depth - 1))
            }
        }
        return urls
    }
}

/// Icons for app rows, cached by path.
enum AppIconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(for path: String) -> NSImage {
        if let img = cache[path] { return img }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 32, height: 32)
        cache[path] = img
        return img
    }
}
