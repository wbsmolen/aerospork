// usage: mkdir -p .build/probes && xcrun swiftc -O script/probes/probeB.swift -o .build/probes/probeB && .build/probes/probeB [rounds, default 300]
// Own-process only: create and destroy offscreen, transparent windows in an accessory app (never activated,
// never key) and check whether a new window's AXUIElement ever compares equal to a dead window's.
import AppKit
import ApplicationServices

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ el: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let pid = getpid()
let rounds = Int(CommandLine.arguments.dropFirst().first ?? "300") ?? 300

func listed(_ ax: AXUIElement) -> [AXUIElement] {
    var raw: AnyObject?
    guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &raw) == .success else { return [] }
    return (raw as? [AXUIElement]) ?? []
}

var current: NSWindow?
func onMain(_ f: @escaping () -> Void) { DispatchQueue.main.sync(execute: f) }

Thread.detachNewThread {
    let axApp = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(axApp, 2)
    var seen: [(el: AXUIElement, id: CGWindowID)] = []
    var reused = 0, notListed = 0, idChanged = 0
    for r in 0 ..< rounds {
        onMain {
            let w = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 50, height: 50), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.alphaValue = 0
            w.ignoresMouseEvents = true
            w.orderBack(nil)
            current = w
        }
        let els = listed(axApp)
        guard let el = els.first else { notListed += 1; onMain { current?.close(); current = nil }; continue }
        var id = CGWindowID()
        _ = _AXUIElementGetWindow(el, &id)
        if let hit = seen.first(where: { CFEqual($0.el, el) }) {
            reused += 1
            if reused <= 5 { print("round \(r): new window id \(id) element equals dead window id \(hit.id)") }
        }
        // Same element read again: same id?
        if let again = listed(axApp).first { var id2 = CGWindowID(); _ = _AXUIElementGetWindow(again, &id2); if id2 != id { idChanged += 1 } }
        seen.append((el, id))
        onMain { current?.close(); current = nil }
        if r % 50 == 0 { usleep(20000) }
    }
    print("rounds=\(rounds) notListed=\(notListed) reusedElement=\(reused) idChangedOnReread=\(idChanged)")
    exit(0)
}
app.run()
