import XCTest
@testable import NullModeCore

final class AppBlockPolicyTests: XCTestCase {

    private let slack = BlockedApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", path: "/Applications/Slack.app")
    private let discord = BlockedApp(bundleID: "com.hnc.Discord", name: "Discord", path: "/Applications/Discord.app")
    private let steam = BlockedApp(bundleID: "com.valvesoftware.steam", name: "Steam", path: "/Users/me/Applications/Steam.app")

    // MARK: - Allowed / protected

    func testRegularAppsAreBlockable() {
        XCTAssertTrue(AppBlockPolicy.isBlockable(bundleID: slack.bundleID, path: slack.path))
        XCTAssertTrue(AppBlockPolicy.isBlockable(bundleID: steam.bundleID, path: steam.path))
        // Apple apps outside the system folders are fair targets.
        XCTAssertTrue(AppBlockPolicy.isBlockable(bundleID: "com.apple.Music", path: "/System/Applications/Music.app"))
        XCTAssertTrue(AppBlockPolicy.isBlockable(bundleID: "com.apple.MobileSMS", path: "/System/Applications/Messages.app"))
    }

    func testFinderIsNeverBlockable() {
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.apple.finder",
                                                path: "/System/Library/CoreServices/Finder.app"), .system)
        // Even if someone copies it somewhere else.
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.apple.Finder", path: "/Applications/Finder.app"), .system)
    }

    func testNullModeIsNeverBlockable() {
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.nullmode.mac", path: "/Applications/Null Mode.app"), .nullMode)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.monkmode.mac", path: "/Applications/MonkMode.app"), .nullMode)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.monkmode.app", path: "/Applications/MonkMode.app"), .nullMode)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.blocksites.app", path: "/Applications/BlockSites.app"), .nullMode)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.nullmode.debug", path: "/tmp/NullMode.app"), .nullMode)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "dev.custom.build", path: "/tmp/Custom.app",
                                                extraProtectedBundleIDs: ["DEV.custom.build"]), .nullMode)
    }

    func testSystemAppsAreNeverBlockable() {
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.apple.systempreferences",
                                                path: "/System/Applications/System Settings.app"), .system)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.apple.ActivityMonitor",
                                                path: "/System/Applications/Utilities/Activity Monitor.app"), .system)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.example.anything",
                                                path: "/System/Library/CoreServices/Thing.app"), .system)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.example.util",
                                                path: "/System/Applications/Utilities/Other.app"), .system)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.apple.dock", path: "/Applications/Dock.app"), .system)
    }

    func testMissingOrMalformedIdentityIsRejected() {
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "", path: "/Applications/Slack.app"), .missingIdentity)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "   ", path: "/Applications/Slack.app"), .missingIdentity)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.x", path: "Slack.app"), .missingIdentity)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.x", path: "/usr/local/bin/tool"), .missingIdentity)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.x\n", path: "/Applications/X.app"), .missingIdentity)
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.x", path: "/Applications/X\n.app"), .missingIdentity)
    }

    func testPathPrefixIsCaseInsensitive() {
        XCTAssertEqual(AppBlockPolicy.rejection(bundleID: "com.example.a",
                                                path: "/system/library/CoreServices/A.app"), .system)
    }

    // MARK: - Sanitize

    func testSanitizeDropsProtectedAndDuplicatesAndSorts() {
        let finder = BlockedApp(bundleID: "com.apple.finder", name: "Finder", path: "/System/Library/CoreServices/Finder.app")
        let me = BlockedApp(bundleID: "com.nullmode.mac", name: "Null Mode", path: "/Applications/Null Mode.app")
        let slackCopy = BlockedApp(bundleID: "COM.TINYSPECK.SLACKMACGAP", name: "Slack 2", path: "/Users/me/Slack.app")
        let result = AppBlockPolicy.sanitize([steam, finder, slack, me, slackCopy, discord])
        XCTAssertEqual(result.map(\.name), ["Discord", "Slack", "Steam"])
    }

    func testSanitizeNormalizesTrailingSlash() {
        let app = BlockedApp(bundleID: "com.x", name: "X", path: "/Applications/X.app/")
        XCTAssertEqual(AppBlockPolicy.sanitize([app]).first?.path, "/Applications/X.app")
    }

    func testSanitizeEmpty() {
        XCTAssertTrue(AppBlockPolicy.sanitize([]).isEmpty)
    }

    // MARK: - Match

    func testMatchByBundleIDCaseInsensitive() {
        XCTAssertEqual(AppBlockPolicy.match(bundleID: "com.hnc.discord", executablePath: nil, in: [slack, discord]), discord)
    }

    func testMatchByPathCatchesHelpers() {
        let helper = "/Applications/Slack.app/Contents/Frameworks/Slack Helper (Renderer).app/Contents/MacOS/Slack Helper (Renderer)"
        XCTAssertEqual(AppBlockPolicy.match(bundleID: "com.tinyspeck.slackmacgap.helper.renderer",
                                            executablePath: helper, in: [slack]), slack)
        XCTAssertEqual(AppBlockPolicy.match(bundleID: nil, executablePath: "/applications/slack.app/Contents/MacOS/Slack",
                                            in: [slack]), slack)
    }

    func testMatchDoesNotConfusePrefixSiblings() {
        // "/Applications/Slack.app" must not match "/Applications/Slack.app Beta.app".
        XCTAssertNil(AppBlockPolicy.match(bundleID: "com.other",
                                          executablePath: "/Applications/Slack.app Beta.app/Contents/MacOS/X",
                                          in: [slack]))
    }

    func testMatchMovedAppByBundleID() {
        XCTAssertEqual(AppBlockPolicy.match(bundleID: "com.tinyspeck.slackmacgap",
                                            executablePath: "/Users/me/Downloads/Slack.app/Contents/MacOS/Slack",
                                            in: [slack]), slack)
    }

    func testMatchNeverHitsProtectedProcesses() {
        // A tampered list containing Finder still never matches Finder.
        let finder = BlockedApp(bundleID: "com.apple.finder", name: "Finder", path: "/System/Library/CoreServices/Finder.app")
        XCTAssertNil(AppBlockPolicy.match(bundleID: "com.apple.finder",
                                          executablePath: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder",
                                          in: [finder]))
        XCTAssertNil(AppBlockPolicy.match(bundleID: "com.nullmode.mac", executablePath: nil,
                                          in: [BlockedApp(bundleID: "com.nullmode.mac", name: "N", path: "/Applications/N.app")]))
    }

    func testMatchEmptyListOrUnrelated() {
        XCTAssertNil(AppBlockPolicy.match(bundleID: "com.tinyspeck.slackmacgap", executablePath: nil, in: []))
        XCTAssertNil(AppBlockPolicy.match(bundleID: "com.apple.Safari",
                                          executablePath: "/Applications/Safari.app/Contents/MacOS/Safari",
                                          in: [slack, discord]))
        XCTAssertNil(AppBlockPolicy.match(bundleID: nil, executablePath: nil, in: [slack]))
    }

    // MARK: - Enclosing bundle

    func testEnclosingAppBundleIsOutermost() {
        XCTAssertEqual(AppBlockPolicy.enclosingAppBundlePath(
            of: "/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper"),
            "/Applications/Slack.app")
        XCTAssertEqual(AppBlockPolicy.enclosingAppBundlePath(of: "/Applications/Steam.app"), "/Applications/Steam.app")
        XCTAssertNil(AppBlockPolicy.enclosingAppBundlePath(of: "/usr/bin/python3"))
    }

    // MARK: - Configuration

    func testConfigurationRoundTripsApps() throws {
        let config = BlockConfiguration(sites: [], apps: [slack, discord], startTime: Date(), endTime: Date().addingTimeInterval(60))
        let decoded = try JSONDecoder().decode(BlockConfiguration.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(decoded.apps, [slack, discord])
    }

    func testLegacyConfigurationWithoutAppsDecodes() throws {
        let json = #"{"sites":["x.com"],"startTime":0,"endTime":3600}"#
        let decoded = try JSONDecoder().decode(BlockConfiguration.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.sites, ["x.com"])
        XCTAssertTrue(decoded.apps.isEmpty)
    }
}
