// usage: E2EProbe <title>...            a regular app with one window for each title. Reads commands on stdin, one a line:
//                                       `open <title>`, `close <title>` (what ⌘W does). Quits when stdin ends.
//        E2EProbe --where <window-id>...  prints `<id> main|other|off|gone`: which display holds the window's centre
//        E2EProbe --where-pid <pid>       the same for each on-screen window of a process, in the normal layer
//        E2EProbe --locked                exits 0 while the screen is locked, the test `screenIsLocked()` makes
// The throwaway app that run-e2e.sh opens, so the tier never touches anyone's own apps. script/e2e/lib.sh builds it.
import AppKit

func place(_ window: [String: Any]) -> String {
    guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
          let rect = CGRect(dictionaryRepresentation: bounds) else { return "gone" }
    let centre = CGPoint(x: rect.midX, y: rect.midY)
    if CGDisplayBounds(CGMainDisplayID()).contains(centre) { return "main" }
    var displays = [CGDirectDisplayID](repeating: 0, count: 32)
    var count: UInt32 = 0
    CGGetActiveDisplayList(32, &displays, &count)
    return displays.prefix(Int(count)).contains { CGDisplayBounds($0).contains(centre) } ? "other" : "off"
}

func windowServerWindows() -> [[String: Any]] {
    (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]) ?? []
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
    case "--locked":
        exit((CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] != nil ? 0 : 1)
    case "--where":
        let all = windowServerWindows()
        for id in args.dropFirst() {
            let window = all.first { ($0[kCGWindowNumber as String] as? Int).map(String.init) == id }
            print(id, window.map(place) ?? "gone")
        }
        exit(0)
    case "--where-pid":
        for window in windowServerWindows()
            where (window[kCGWindowOwnerPID as String] as? Int).map(String.init) == args.dropFirst().first &&
            window[kCGWindowLayer as String] as? Int == 0 && window[kCGWindowIsOnscreen as String] as? Bool == true
        {
            print(window[kCGWindowNumber as String] as? Int ?? 0, place(window))
        }
        exit(0)
    default:
        break
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
var windows: [String: NSWindow] = [:]

func open(_ title: String) {
    let window = NSWindow(
        contentRect: NSRect(x: 100 + 40 * windows.count, y: 100, width: 480, height: 320),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered,
        defer: false,
    )
    window.isReleasedWhenClosed = false
    window.title = title
    window.makeKeyAndOrderFront(nil)
    windows[title] = window
}

args.forEach(open)
app.activate()
Thread.detachNewThread {
    while let line = readLine() {
        let words = line.split(separator: " ", maxSplits: 1).map(String.init)
        DispatchQueue.main.async {
            switch (words.first, words.count) {
                case ("open", 2): open(words[1])
                case ("close", 2): windows.removeValue(forKey: words[1])?.performClose(nil)
                default: FileHandle.standardError.write(Data("unknown command: \(line)\n".utf8))
            }
        }
    }
    DispatchQueue.main.async { exit(0) }
}
app.run()
