import Foundation

public struct Substitution: Equatable, Sendable {
    public var text: String
    public var warnings: [String]

    public init(text: String, warnings: [String]) {
        self.text = text
        self.warnings = warnings
    }
}

public struct RenderedTemplate: Equatable, Sendable {
    public var text: String
    public var cursorBackSteps: Int
    public var warnings: [String]

    public init(text: String, cursorBackSteps: Int, warnings: [String]) {
        self.text = text
        self.cursorBackSteps = cursorBackSteps
        self.warnings = warnings
    }
}

/// Resolves `{{var}}` placeholders. Only variables reachable from the template are evaluated,
/// in declaration order, so a later variable can reference an earlier one and unused shell
/// commands do not run.
public struct TemplateRenderer {
    public var clipboard: any ClipboardReading
    public var shell: any ShellRunning
    public var randomIndex: (Int) -> Int
    public var now: () -> Date
    public var shellTimeoutMs: Int

    public init(
        clipboard: any ClipboardReading,
        shell: any ShellRunning,
        randomIndex: @escaping (Int) -> Int = { upper in
            upper > 0 ? Int.random(in: 0..<upper) : 0
        },
        now: @escaping () -> Date = Date.init,
        shellTimeoutMs: Int = EffectiveSettings.defaultShellTimeoutMs
    ) {
        self.clipboard = clipboard
        self.shell = shell
        self.randomIndex = randomIndex
        self.now = now
        self.shellTimeoutMs = shellTimeoutMs
    }

    public func substitute(
        template: String,
        locals: [VariableDefinition],
        globals: [VariableDefinition],
        timeoutMs: Int? = nil
    ) -> Substitution {
        let timeout = timeoutMs ?? shellTimeoutMs
        let definitions = orderedDefinitions(globals: globals, locals: locals)
        let needed = transitiveNames(in: template, definitions: definitions)
        var values: [String: String] = [:]
        var warnings: [String] = []

        for definition in definitions where needed.contains(definition.name) {
            let params = interpolate(definition.params ?? VariableParams(), with: values)
            let outcome = evaluate(definition, params: params, timeoutMs: timeout)
            values[definition.name] = outcome.value
            if let warning = outcome.warning {
                warnings.append(warning)
            }
        }

        return Substitution(text: replaceTokens(in: template, values: values), warnings: warnings)
    }

    /// Substitutes variables, applies case propagation, then strips the first `$|$`
    /// that was written in the template. A `$|$` that arrives inside a variable
    /// value is ordinary text.
    public func render(
        template: String,
        locals: [VariableDefinition],
        globals: [VariableDefinition],
        timeoutMs: Int? = nil,
        caseStyle: CaseStyle = .asDefined
    ) -> RenderedTemplate {
        let substituted = substitute(
            template: CursorMarker.protect(template),
            locals: locals,
            globals: globals,
            timeoutMs: timeoutMs
        )
        let cased = CasePropagator.apply(caseStyle, to: substituted.text)
        let extracted = CursorMarker.extract(cased)
        return RenderedTemplate(
            text: extracted.text,
            cursorBackSteps: extracted.backSteps,
            warnings: substituted.warnings
        )
    }

    private func orderedDefinitions(
        globals: [VariableDefinition],
        locals: [VariableDefinition]
    ) -> [VariableDefinition] {
        ConfigLoader.mergeVariables(globals + locals)
    }

    private func transitiveNames(in template: String, definitions: [VariableDefinition]) -> Set<String> {
        let byName = Dictionary(uniqueKeysWithValues: definitions.map { ($0.name, $0) })
        var needed = tokenNames(in: template)
        var changed = true
        var guardCount = 0
        while changed && guardCount <= definitions.count + 1 {
            changed = false
            guardCount += 1
            let snapshot = needed
            for name in snapshot {
                guard let definition = byName[name], let params = definition.params else { continue }
                let found = parameterNames(params)
                if !found.isSubset(of: needed) {
                    needed.formUnion(found)
                    changed = true
                }
            }
        }
        return needed
    }

    private func parameterNames(_ params: VariableParams) -> Set<String> {
        var names = Set<String>()
        for value in [params.format, params.echo, params.cmd, params.shell] {
            if let value {
                names.formUnion(tokenNames(in: value))
            }
        }
        for choice in params.choices ?? [] {
            names.formUnion(tokenNames(in: choice))
        }
        return names
    }

    private func interpolate(_ params: VariableParams, with values: [String: String]) -> VariableParams {
        var copy = params
        copy.format = params.format.map { replaceTokens(in: $0, values: values) }
        copy.echo = params.echo.map { replaceTokens(in: $0, values: values) }
        copy.cmd = params.cmd.map { replaceTokens(in: $0, values: values) }
        copy.shell = params.shell.map { replaceTokens(in: $0, values: values) }
        copy.choices = params.choices?.map { replaceTokens(in: $0, values: values) }
        return copy
    }

    private func evaluate(
        _ definition: VariableDefinition,
        params: VariableParams,
        timeoutMs: Int
    ) -> (value: String, warning: String?) {
        switch definition.type {
        case "date":
            let format = params.format ?? "%Y-%m-%d"
            let offset = params.offset ?? 0
            let date = now().addingTimeInterval(Double(offset))
            return (DateVarProvider.format(date: date, format: format), nil)
        case "clipboard":
            return (clipboard.plainText(), nil)
        case "echo":
            return (params.echo ?? "", nil)
        case "random":
            let choices = params.choices ?? []
            guard !choices.isEmpty else {
                return ("", "random variable '\(definition.name)' has no choices")
            }
            var index = randomIndex(choices.count)
            if index < 0 || index >= choices.count {
                index = 0
            }
            return (choices[index], nil)
        case "shell":
            let command = params.cmd ?? ""
            let shellPath = params.shell.flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/sh"
            let result = shell.run(command: command, shell: shellPath, timeoutMs: timeoutMs)
            let stdout = (params.trim ?? true) ? trimTrailingNewlines(result.stdout) : result.stdout
            if result.timedOut {
                return (stdout, "shell variable '\(definition.name)' timed out")
            }
            if result.terminationStatus == -1 {
                return (stdout, "shell variable '\(definition.name)' failed to launch")
            }
            if result.terminationStatus != 0 {
                return (stdout, "shell variable '\(definition.name)' exited with status \(result.terminationStatus)")
            }
            return (stdout, nil)
        default:
            return ("", "unknown variable type '\(definition.type)' for '\(definition.name)'")
        }
    }

    func replaceTokens(in text: String, values: [String: String]) -> String {
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "{",
               let second = text.index(index, offsetBy: 1, limitedBy: text.endIndex),
               second < text.endIndex,
               text[second] == "{" {
                if let token = parseToken(in: text, openBrace: index) {
                    if let value = values[token.name] {
                        result.append(value)
                    } else {
                        result.append(contentsOf: text[token.range])
                    }
                    index = token.range.upperBound
                    continue
                }
            }
            result.append(text[index])
            index = text.index(after: index)
        }
        return result
    }

    func tokenNames(in text: String) -> Set<String> {
        var names = Set<String>()
        var index = text.startIndex
        while index < text.endIndex {
            if let token = parseToken(in: text, openBrace: index) {
                names.insert(token.name)
                index = token.range.upperBound
            } else {
                index = text.index(after: index)
            }
        }
        return names
    }

    private func parseToken(in text: String, openBrace: String.Index) -> (name: String, range: Range<String.Index>)? {
        guard openBrace < text.endIndex, text[openBrace] == "{" else { return nil }
        let second = text.index(after: openBrace)
        guard second < text.endIndex, text[second] == "{" else { return nil }
        var cursor = text.index(after: second)
        while cursor < text.endIndex, text[cursor] == " " || text[cursor] == "\t" {
            cursor = text.index(after: cursor)
        }
        guard cursor < text.endIndex else { return nil }
        let nameStart = cursor
        let first = text[cursor]
        guard isNameStart(first) else { return nil }
        cursor = text.index(after: cursor)
        while cursor < text.endIndex, isNameContinue(text[cursor]) {
            cursor = text.index(after: cursor)
        }
        let nameEnd = cursor
        while cursor < text.endIndex, text[cursor] == " " || text[cursor] == "\t" {
            cursor = text.index(after: cursor)
        }
        guard cursor < text.endIndex, text[cursor] == "}" else { return nil }
        let close = text.index(after: cursor)
        guard close < text.endIndex, text[close] == "}" else { return nil }
        let end = text.index(after: close)
        let name = String(text[nameStart..<nameEnd])
        return (name, openBrace..<end)
    }

    private func isNameStart(_ character: Character) -> Bool {
        guard let ascii = character.asciiValue else { return false }
        return (ascii >= 65 && ascii <= 90) || (ascii >= 97 && ascii <= 122) || ascii == 95
    }

    private func isNameContinue(_ character: Character) -> Bool {
        guard let ascii = character.asciiValue else { return false }
        return isNameStart(character) || (ascii >= 48 && ascii <= 57)
    }
}
