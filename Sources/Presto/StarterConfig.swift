#if canImport(AppKit)
import Foundation

/// Written only when `~/.config/presto` does not exist yet. Kept in sync with `Samples/`.
enum StarterConfig {
    static let settings = """
    # Presto settings. Every key is optional; omitted keys use the built-in defaults.
    disabled_apps:
      - com.1password.1password
    clipboard_threshold: 20
    paste_restore_delay_ms: 120
    undo_backspace: true
    shell_timeout_ms: 2000
    """

    static let matches = """
    # Sample Presto matches. This is a subset of Espanso's YAML match format.
    global_vars:
      - name: today
        type: date
        params:
          format: "%Y-%m-%d"

    matches:
      - trigger: ":sig"
        replace: "Best,\\nDerek"

      - triggers: [":dt", ":date"]
        replace: "{{mydate}}"
        vars:
          - name: mydate
            type: date
            params:
              format: "%Y-%m-%d"
              offset: 0

      - trigger: "teh"
        replace: "the"
        word: true
        propagate_case: true

      - trigger: ":mdlink"
        replace: "[$|$]({{clip}})"
        vars:
          - name: clip
            type: clipboard

      - trigger: ":uuid"
        replace: "{{out}}"
        vars:
          - name: out
            type: shell
            params:
              cmd: "uuidgen | tr '[:upper:]' '[:lower:]'"
              trim: true

      - trigger: ":greet"
        replace: "Hello {{name}}"
        vars:
          - name: name
            type: echo
            params:
              echo: "there"

      - trigger: ":pick"
        replace: "{{choice}}"
        vars:
          - name: choice
            type: random
            params:
              choices: ["alpha", "beta", "gamma"]
    """

    static func ensureConfigDirectory(_ directory: URL) {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory)
        let match = directory.appendingPathComponent("match", isDirectory: true)
        if !exists {
            try? fileManager.createDirectory(at: match, withIntermediateDirectories: true)
            try? settings.write(
                to: directory.appendingPathComponent("config.yml"),
                atomically: true,
                encoding: .utf8
            )
            try? matches.write(
                to: match.appendingPathComponent("base.yml"),
                atomically: true,
                encoding: .utf8
            )
        } else if !fileManager.fileExists(atPath: match.path) {
            try? fileManager.createDirectory(at: match, withIntermediateDirectories: true)
        }
    }
}
#endif
