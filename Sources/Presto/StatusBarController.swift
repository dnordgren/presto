#if canImport(AppKit)
import AppKit
import ServiceManagement

struct MenuModel: Equatable {
    var header: String
    var symbolName: String
    var userPaused: Bool
    var configError: String?
    var launchAtLogin: Bool
    var canTogglePause: Bool
    var skippedMatches: Int
}

@MainActor
protocol PrestoMenuDelegate: AnyObject {
    func prestoTogglePause()
    func prestoReloadConfig()
    func prestoOpenConfigFolder()
    func prestoToggleLaunchAtLogin()
    func prestoMenuWillOpen()
}

@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private weak var delegate: PrestoMenuDelegate?
    private var model = MenuModel(
        header: "Starting",
        symbolName: "text.cursor",
        userPaused: false,
        configError: nil,
        launchAtLogin: false,
        canTogglePause: false,
        skippedMatches: 0
    )

    init(delegate: PrestoMenuDelegate) {
        self.delegate = delegate
        super.init()
        menu.delegate = self
        statusItem.menu = menu
        apply(model)
    }

    func apply(_ model: MenuModel) {
        self.model = model
        if let image = NSImage(systemSymbolName: model.symbolName, accessibilityDescription: "Presto") {
            image.isTemplate = true
            statusItem.button?.image = image
            statusItem.button?.title = ""
        } else {
            statusItem.button?.image = nil
            statusItem.button?.title = "P"
        }
        rebuildMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        delegate?.prestoMenuWillOpen()
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let header = NSMenuItem(title: model.header, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if let error = model.configError, !error.isEmpty {
            let trimmed = error.count > 140 ? String(error.prefix(137)) + "..." : error
            let item = NSMenuItem(title: "Config error: \(trimmed)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        if model.skippedMatches > 0 {
            let noun = model.skippedMatches == 1 ? "match" : "matches"
            let item = NSMenuItem(
                title: "Skipped \(model.skippedMatches) unsupported \(noun)",
                action: nil,
                keyEquivalent: ""
            )
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let pauseTitle = model.userPaused ? "Resume Expansion" : "Pause Expansion"
        let pause = NSMenuItem(
            title: pauseTitle,
            action: #selector(togglePause),
            keyEquivalent: ""
        )
        pause.target = self
        pause.isEnabled = model.canTogglePause
        menu.addItem(pause)

        let reload = NSMenuItem(title: "Reload Config", action: #selector(reloadConfig), keyEquivalent: "r")
        reload.target = self
        menu.addItem(reload)

        let open = NSMenuItem(title: "Open Config Folder", action: #selector(openFolder), keyEquivalent: "o")
        open.target = self
        menu.addItem(open)

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = model.launchAtLogin ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "Quit",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quit.target = NSApp
        menu.addItem(quit)
    }

    @objc private func togglePause() {
        delegate?.prestoTogglePause()
    }

    @objc private func reloadConfig() {
        delegate?.prestoReloadConfig()
    }

    @objc private func openFolder() {
        delegate?.prestoOpenConfigFolder()
    }

    @objc private func toggleLogin() {
        delegate?.prestoToggleLaunchAtLogin()
    }

    static func launchAtLoginEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func toggleLaunchAtLogin() throws {
        let service = SMAppService.mainApp
        if service.status == .enabled {
            try service.unregister()
        } else {
            try service.register()
        }
    }
}
#endif
