#if canImport(AppKit)
import AppKit

@main
enum PrestoMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
#else
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

@main
enum PrestoMain {
    static func main() {
        fputs("Presto is a macOS 14 menu bar app and cannot run on this platform.\n", stderr)
        exit(1)
    }
}
#endif
