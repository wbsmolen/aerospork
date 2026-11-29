// usage: mkdir -p .build/probes && xcrun swiftc -O script/probes/probeA.swift -o .build/probes/probeA && .build/probes/probeA
// Read-only: for running regular apps, read AXWindows twice and compare elements locally. Needs Accessibility.
import AppKit
import ApplicationServices

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ el: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

func windows(_ app: AXUIElement) -> [AXUIElement] {
    var raw: AnyObject?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw) == .success else { return [] }
    return (raw as? [AXUIElement]) ?? []
}
func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

print("trusted:", AXIsProcessTrusted())
var totalPairs = 0, equalPairs = 0, hashMatches = 0, crossEqual = 0
var eqNs: UInt64 = 0, hashNs: UInt64 = 0, getWinNs: UInt64 = 0, getWinCalls = 0
for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.5)
    let a = windows(ax), b = windows(ax)
    if a.isEmpty { continue }
    // Same element read twice
    for (i, x) in a.enumerated() where i < b.count {
        var id1 = CGWindowID(), id2 = CGWindowID()
        let t0 = now()
        _ = _AXUIElementGetWindow(x, &id1)
        getWinNs += now() - t0; getWinCalls += 1
        _ = _AXUIElementGetWindow(b[i], &id2)
        guard id1 == id2 else { continue } // order changed between reads
        totalPairs += 1
        if CFEqual(x, b[i]) { equalPairs += 1 }
        if CFHash(x) == CFHash(b[i]) { hashMatches += 1 }
    }
    // Distinct windows must not compare equal
    for i in a.indices { for j in a.indices where i < j { if CFEqual(a[i], a[j]) { crossEqual += 1 } } }
    // Timing of local ops
    let t1 = now()
    for _ in 0 ..< 10000 { for (i, x) in a.enumerated() where i < b.count { _ = CFEqual(x, b[i]) } }
    eqNs += now() - t1
    let t2 = now()
    for _ in 0 ..< 10000 { for x in a { _ = CFHash(x) } }
    hashNs += now() - t2
    print("\(app.bundleIdentifier ?? "?") windows=\(a.count)")
}
print("pairs(same id)=\(totalPairs) CFEqual=\(equalPairs) CFHash match=\(hashMatches) distinct-but-equal=\(crossEqual)")
print(String(format: "avg _AXUIElementGetWindow: %.1f us over %d calls", Double(getWinNs) / Double(max(getWinCalls, 1)) / 1000, getWinCalls))
print(String(format: "CFEqual total ns over 10k loops: %llu; CFHash total ns: %llu", eqNs, hashNs))
