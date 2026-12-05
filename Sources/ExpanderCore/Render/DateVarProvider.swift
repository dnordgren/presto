import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Formats dates with POSIX `strftime` and `localtime_r` so Espanso format strings
/// (`%Y`, `%m`, `%d`, `%H`, `%M`, `%S`, `%A`, `%B`, …) work without DateFormatter translation.
public enum DateVarProvider {
    public static func format(date: Date, format: String) -> String {
        tzset()
        var seconds = time_t(date.timeIntervalSince1970)
        var parts = tm()
        guard localtime_r(&seconds, &parts) != nil else {
            return ""
        }
        return render(format: format, time: &parts)
    }

    private static func render(format: String, time: inout tm) -> String {
        let cFormat = Array(format.utf8CString)
        var size = 64
        while size <= 8192 {
            var buffer = [CChar](repeating: 0, count: size)
            let written: Int = buffer.withUnsafeMutableBufferPointer { destination in
                guard let base = destination.baseAddress else { return 0 }
                return cFormat.withUnsafeBufferPointer { source in
                    guard let formatBase = source.baseAddress else { return 0 }
                    return strftime(base, destination.count, formatBase, &time)
                }
            }
            if written > 0 {
                return String(cString: buffer)
            }
            if format.isEmpty {
                return ""
            }
            size *= 2
        }
        return ""
    }
}
