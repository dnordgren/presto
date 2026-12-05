#if canImport(AppKit)
import AppKit
import Carbon
import Foundation

/// Tracks the frontmost app via NSWorkspace notifications and polls secure-input
/// state only on a 5 second timer plus menu open. No window-list polling.
final class AppContextMonitor {
    private(set) var currentBundleID: String?
    private(set) var secureInputEnabled = false
    var onAppChange: (String?) -> Void = { _ in }
    var onSecureInputChange: (Bool) -> Void = { _ in }
    private var timer: DispatchSourceTimer?

    func start() {
        currentBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        onAppChange(currentBundleID)

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(appDidActivate(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in
            self?.refreshSecureInput()
        }
        timer.resume()
        self.timer = timer
        refreshSecureInput()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func refreshSecureInput() {
        let secure = IsSecureEventInputEnabled()
        guard secure != secureInputEnabled else { return }
        secureInputEnabled = secure
        onSecureInputChange(secure)
    }

    @objc private func appDidActivate(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let bundleID = app?.bundleIdentifier
        currentBundleID = bundleID
        onAppChange(bundleID)
    }
}
#endif
