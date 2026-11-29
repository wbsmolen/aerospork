// usage: mkdir -p .build/probes && xcrun swiftc -O script/probes/probeC.swift -o .build/probes/probeC && .build/probes/probeC <pid> [seconds, default 30]
// Read-only, for another app: poll its AXWindows every 5 ms while it closes and opens windows, and check whether a
// new window's AXUIElement ever compares equal to a window that came before it. probeB does this for AppKit in its
// own process; this one is for AX servers that are not plain AppKit (Java, Qt). Needs Accessibility.
import AppKit
import ApplicationServices

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ el: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

let args = CommandLine.arguments
guard args.count > 1, let pid = pid_t(args[1]) else { print("usage: probeC <pid> [seconds]"); exit(2) }
let seconds = Double(args.count > 2 ? args[2] : "30") ?? 30
let ax = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(ax, 1)

print("trusted:", AXIsProcessTrusted())
var seen: [(el: AXUIElement, id: CGWindowID)] = []
var reads = 0, reusedElement = 0, idChanged = 0, hashCollisions = 0
let end = Date().addingTimeInterval(seconds)
while Date() < end {
    var raw: AnyObject?
    guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &raw) == .success,
          let els = raw as? [AXUIElement] else { usleep(5000); continue }
    reads += 1
    for el in els {
        var id = CGWindowID()
        guard _AXUIElementGetWindow(el, &id) == .success, id != 0 else { continue }
        if let old = seen.first(where: { CFEqual($0.el, el) }) {
            // The element that AeroSpork matches by CFEqual now names another window.
            if old.id != id {
                reusedElement += 1
                if reusedElement <= 5 { print("element of window \(old.id) now names window \(id)") }
            }
            continue
        }
        if seen.contains(where: { $0.id == id }) { idChanged += 1 } // the same window behind a new element
        if seen.contains(where: { CFHash($0.el) == CFHash(el) }) { hashCollisions += 1 }
        seen.append((el, id))
    }
    usleep(5000)
}
print("reads=\(reads) windowsSeen=\(Set(seen.map(\.id)).count) elements=\(seen.count) reusedElement=\(reusedElement) newElementForSameWindow=\(idChanged) hashCollisions=\(hashCollisions)")
