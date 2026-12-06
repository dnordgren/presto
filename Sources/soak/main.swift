import Foundation
import ExpanderCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

// Reads phys_footprint via task_info on Darwin, and RSS from /proc/self/statm on Linux.

final class Clip: ClipboardReading { func plainText() -> String { "https://example.com/clip" } }
final class NoShell: ShellRunning { func run(command: String, shell: String, timeoutMs: Int) -> ShellResult { ShellResult(stdout: "out\n", timedOut: false, terminationStatus: 0) } }

func rssKB() -> Int {
    #if canImport(Darwin)
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    guard kr == KERN_SUCCESS else { return -1 }
    return Int(info.phys_footprint / 1024)
    #else
    guard let s = try? String(contentsOfFile: "/proc/self/statm", encoding: .utf8) else { return -1 }
    let parts = s.split(separator: " ")
    return (Int(parts[1]) ?? 0) * Int(sysconf(Int32(_SC_PAGESIZE))) / 1024
    #endif
}

let args = CommandLine.arguments
let keystrokes = args.count > 1 ? Int(args[1])! : 200_000
let useRealShell = args.contains("--shell")

var rules: [MatchRule] = []
for i in 0..<500 { rules.append(MatchRule(trigger: ":t\(i)x", replace: "replacement number \(i)", word: false, propagateCase: false, vars: [])) }
rules.append(MatchRule(trigger: "teh", replace: "the", word: true, propagateCase: true, vars: []))
rules.append(MatchRule(trigger: ":dt", replace: "{{d}}", word: false, propagateCase: false, vars: [VariableDefinition(name: "d", type: "date", params: VariableParams(format: "%Y-%m-%d %H:%M:%S", offset: -3600))]))
rules.append(MatchRule(trigger: ":md", replace: "[$|$]({{c}})", word: false, propagateCase: false, vars: [VariableDefinition(name: "c", type: "clipboard")]))
rules.append(MatchRule(trigger: ":rnd", replace: "{{r}} {{g}}", word: false, propagateCase: false, vars: [VariableDefinition(name: "r", type: "random", params: VariableParams(choices: ["a","b","c"]))]))
rules.append(MatchRule(trigger: ":sh", replace: "{{o}}", word: false, propagateCase: false, vars: [VariableDefinition(name: "o", type: "shell", params: VariableParams(cmd: "echo hi"))]))
rules.append(MatchRule(trigger: ":long", replace: String(repeating: "multi\nline ", count: 50), word: false, propagateCase: false, vars: []))
let globals = [VariableDefinition(name: "g", type: "echo", params: VariableParams(echo: "G"))]
let config = LoadedConfig(settings: .defaults, globalVars: globals, index: MatchIndex(rules: rules))
let shell: ShellRunning = useRealShell ? ProcessShellRunner() : NoShell()
let session = ExpanderSession(config: config, renderer: TemplateRenderer(clipboard: Clip(), shell: shell))

let corpus = Array("the quick brown fox teh jumps Teh over :dt the lazy dog :md ünïcödé 👍🏽 :rnd text :long and :t42x more TEH words, (teh) :sh end.\r")
var expansions = 0, undos = 0
var maxNs: UInt64 = 0, totalNs: UInt64 = 0, matchNs: UInt64 = 0, nonMatch = 0
var samples: [(Int, Int)] = []
let base = Date(timeIntervalSince1970: 1_000_000)
// warmup
for c in corpus { _ = session.handle(KeyEventInput(keyCode: 0, unicode: String(c), commandHeld: false, controlHeld: false, mouseDown: false, now: base)) }
let rss0 = rssKB()
samples.append((0, rss0))
for i in 0..<keystrokes {
    let c = corpus[i % corpus.count]
    var ev = KeyEventInput(keyCode: 0, unicode: String(c), commandHeld: false, controlHeld: false, mouseDown: false, now: base.addingTimeInterval(Double(i)))
    if i % 997 == 0 { ev = KeyEventInput(keyCode: MacKeyCode.backspace, unicode: "", commandHeld: false, controlHeld: false, mouseDown: false, now: ev.now) }
    if i % 5003 == 0 { ev = KeyEventInput(keyCode: 0, unicode: "", commandHeld: false, controlHeld: false, mouseDown: true, now: ev.now) }
    if i % 7919 == 0 { session.noteFrontApp(i % 2 == 0 ? "com.a" : "com.b") }
    if i % 20011 == 0 { session.replaceConfig(config) }
    let t0 = DispatchTime.now().uptimeNanoseconds
    let a = session.handle(ev)
    let dt = DispatchTime.now().uptimeNanoseconds - t0
    switch a {
    case .none: nonMatch += 1; totalNs += dt; if dt > maxNs { maxNs = dt }
    case .expand: expansions += 1; matchNs += dt
    case .undo: undos += 1
    }
    if (i + 1) % (keystrokes / 10) == 0 { samples.append((i + 1, rssKB())) }
}
let rss1 = rssKB()
print("keystrokes=\(keystrokes) expansions=\(expansions) undos=\(undos) shell=\(useRealShell)")
print(String(format: "non-matching keystroke: mean %.2f us, max %.1f us; mean expansion (incl render) %.1f us", Double(totalNs)/Double(max(1,nonMatch))/1000, Double(maxNs)/1000, Double(matchNs)/Double(max(1,expansions))/1000))
print("RSS KB samples: " + samples.map { "\($0.0):\($0.1)" }.joined(separator: " "))
print("RSS before=\(rss0)KB after=\(rss1)KB delta=\(rss1 - rss0)KB")
