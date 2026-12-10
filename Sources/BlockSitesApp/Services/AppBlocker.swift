import AppKit
import SwiftUI
import NullModeCore

/// In-app layer of app blocking. While a session runs, any blocked app
/// that launches is closed at once (NSWorkspace launch notification), the
/// ones already open when the session starts are closed too, and a short
/// Null Mode notice says until when the app stays blocked.
///
/// The root enforcer does the same from the LaunchDaemon, so quitting this
/// app does not lift the block; this side only makes it instant.
///
/// Main thread only (NSWorkspace posts its notifications there).
final class AppBlocker {
    static let shared = AppBlocker()

    /// Fallback sweep, for anything the launch notification missed.
    private static let sweepInterval: TimeInterval = 2
    /// Grace between a polite quit and a force quit.
    private static let forceQuitDelay: TimeInterval = 1.5

    private(set) var apps: [BlockedApp] = []
    private var endTime: Date?
    private var observer: NSObjectProtocol?
    private var sweepTimer: Timer?
    /// pids already being closed, so a sweep doesn't re-announce them.
    private var closing: Set<pid_t> = []

    var isActive: Bool { observer != nil }

    /// Starts (or updates) blocking `apps` until `endTime`.
    func start(apps: [BlockedApp], until endTime: Date) {
        let sanitized = AppBlockPolicy.sanitize(apps, extraProtectedBundleIDs: InstalledApps.ownBundleIDs)
        guard !sanitized.isEmpty, endTime > Date() else {
            stop()
            return
        }
        self.apps = sanitized
        self.endTime = endTime

        if observer == nil {
            observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.closeIfBlocked(app)
            }
        }
        sweepTimer?.invalidate()
        sweepTimer = Timer.scheduledTimer(withTimeInterval: Self.sweepInterval, repeats: true) { [weak self] _ in
            self?.sweep()
        }
        sweep()
    }

    func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        sweepTimer?.invalidate()
        sweepTimer = nil
        apps = []
        endTime = nil
        closing = []
    }

    private func sweep() {
        if let endTime, Date() >= endTime {
            stop()
            return
        }
        for app in NSWorkspace.shared.runningApplications {
            closeIfBlocked(app)
        }
    }

    private func closeIfBlocked(_ running: NSRunningApplication) {
        guard let endTime, !running.isTerminated else { return }
        let pid = running.processIdentifier
        guard pid != ProcessInfo.processInfo.processIdentifier, !closing.contains(pid) else { return }
        guard let blocked = AppBlockPolicy.match(bundleID: running.bundleIdentifier,
                                                 executablePath: running.executableURL?.path ?? running.bundleURL?.path,
                                                 in: apps) else { return }
        closing.insert(pid)
        if !running.terminate() {
            running.forceTerminate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.forceQuitDelay) { [weak self] in
            if !running.isTerminated { running.forceTerminate() }
            self?.closing.remove(pid)
        }
        // Helpers (no UI) get closed silently; announce only real apps.
        if running.activationPolicy == .regular {
            AppBlockedNotice.shared.show(appName: blocked.name, path: blocked.path, until: endTime)
        }
    }
}

// MARK: - Notice

/// Brief notice near the top of the screen: "Slack está bloqueada ·
/// Hasta las 18:40". Non-activating, ignores clicks, fades out on its own.
final class AppBlockedNotice {
    static let shared = AppBlockedNotice()

    private static let visibleFor: TimeInterval = 3.5
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(appName: String, path: String, until endTime: Date) {
        let content = AppBlockedNoticeView(appName: appName,
                                           icon: AppIconCache.icon(for: path),
                                           endTime: TimeFormatterBridge.clock(endTime))
        let host = NSHostingView(rootView: content)
        host.frame.size = host.fittingSize

        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: visible.midX - host.fittingSize.width / 2,
                                         y: visible.maxY - host.fittingSize.height - 18))
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1
        }
        NSAccessibility.post(element: host, notification: .announcementRequested,
                             userInfo: [.announcement: "\(appName) está bloqueada hasta las \(TimeFormatterBridge.clock(endTime))",
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])

        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.visibleFor, execute: work)
    }

    private func hide() {
        guard let panel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return panel
    }
}

/// The notice itself: app icon with the ∅ over it, the app name, and the
/// time the block ends. Same dark surface and metal as the floating widget.
struct AppBlockedNoticeView: View {
    let appName: String
    let icon: NSImage
    let endTime: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 30, height: 30)
                    .saturation(0)
                    .opacity(0.55)
                NullGlyph()
                    .stroke(Theme.foreground, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .frame(width: 15, height: 15)
                    .background(Circle().fill(Theme.surfaceRaised).frame(width: 15, height: 15))
                    .offset(x: 4, y: 4)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(appName) está bloqueada")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(1)
                MetaLabel("lock", "Hasta las \(endTime)", color: Theme.mist)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 18)
        .frame(height: 52)
        .background(Capsule().fill(Theme.surfaceRaised))
        .overlay(Capsule().stroke(Theme.borderStrong))
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        .padding(20) // room for the shadow inside the panel
        .preferredColorScheme(.dark)
    }
}
