import AppKit
import Observation
import Sparkle
import SwiftUI

/// Finds new versions of Yakku on GitHub, and installs them when the app quits or when asked.
/// Only does anything in a release. A build someone made themselves would otherwise be replaced by one.
@MainActor @Observable
final class Updates: NSObject {
    static let shared = Updates()

    enum Waiting {
        /// Sparkle asks the user about this one, because it could not be installed quietly.
        case available(version: String)
        case downloaded(version: String, install: () -> Void)
    }

    private(set) var waiting: Waiting?
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var isCaptioning: () -> Bool = { false }

    /// build-app.sh takes the feed out of builds that are not releases.
    static let isSupported = ["SUFeedURL", "SUPublicEDKey"].allSatisfy { Bundle.main.object(forInfoDictionaryKey: $0) != nil }

    func start(isCaptioning: @escaping () -> Bool) {
        guard Self.isSupported, controller == nil else { return }
        self.isCaptioning = isCaptioning
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        NotificationCenter.default.addObserver(self, selector: #selector(raise), name: NSWindow.didBecomeKeyNotification, object: nil)
    }

    /// Otherwise the captions would cover Sparkle's windows.
    @objc private func raise(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let owner = window.windowController,
              Bundle(for: type(of: owner)) == Bundle(for: SPUUpdater.self) else { return }
        window.level = .floating
    }

    var isAutomatic: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            controller?.updater.automaticallyChecksForUpdates = newValue
            // Sparkle's own window can turn this off by itself.
            if newValue { controller?.updater.automaticallyDownloadsUpdates = true }
        }
    }

    /// Also shows an update that is waiting for an answer.
    func check() {
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    func proceed() {
        switch waiting {
        case .available: check()
        case let .downloaded(_, install): if !isCaptioning() { install() }
        case nil: break
        }
    }
}

extension Updates: SPUUpdaterDelegate {
    func updater(
        _: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock install: @escaping () -> Void
    ) -> Bool {
        waiting = .downloaded(version: item.displayVersionString, install: install)
        return true
    }

    /// Captions may have started since the user agreed to the update.
    func updater(_: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock install: @escaping () -> Void) -> Bool {
        guard isCaptioning() else { return false }
        waiting = .downloaded(version: item.displayVersionString, install: install)
        return true
    }
}

// Sparkle calls these on the main thread, but does not say so in its headers.
extension Updates: @MainActor SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Never a window that nobody asked for, because it could cover a meeting.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_: SUAppcastItem, andInImmediateFocus _: Bool) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(_ handlesShowing: Bool, forUpdate update: SUAppcastItem, state _: SPUUserUpdateState) {
        if !handlesShowing { waiting = .available(version: update.displayVersionString) }
    }

    func standardUserDriverWillFinishUpdateSession() {
        if case .available = waiting { waiting = nil }
    }
}

/// In the menu bar menu.
struct UpdateMenuItem: View {
    let isCaptioning: Bool

    var body: some View {
        if Updates.isSupported {
            switch Updates.shared.waiting {
            case let .downloaded(version, _):
                Button("Restart to Update to \(version)") { Updates.shared.proceed() }.disabled(isCaptioning)
            case let .available(version): Button("Update to \(version)…") { Updates.shared.proceed() }
            case nil: Button("Check for Updates…") { Updates.shared.check() }
            }
        }
    }
}

/// In the start pane, only when there is an update.
struct UpdateLine: View {
    var body: some View {
        switch Updates.shared.waiting {
        case let .downloaded(version, _): line("Yakku \(version) is ready.", button: "Restart to Update")
        case let .available(version): line("Yakku \(version) is available.", button: "Update…")
        case nil: EmptyView()
        }
    }

    private func line(_ text: String, button: String) -> some View {
        HStack(spacing: 6) {
            Text(text).foregroundStyle(.secondary)
            Button(button) { Updates.shared.proceed() }.buttonStyle(.link)
        }
        .font(.callout)
    }
}
