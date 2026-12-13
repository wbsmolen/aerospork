@testable import AppBundle
import AppKit

/// A window (or app) element that answers AX reads and can misbehave on AX writes.
///
/// Reference semantics on purpose: the code under test takes the element as a parameter, and with a
/// struct every write the production path made would be discarded before the test could see it.
final class FakeAxElement: AxUiElementMock {
    /// What the app does with a write. These are the four behaviours seen in production, not
    /// hypotheticals -- see the individual cases.
    enum WriteOutcome {
        /// Well-behaved app: the write lands and a subsequent read observes it.
        case accept
        /// `AXUIElementSetAttributeValue` reports success and the window does not move. Chromium /
        /// Electron with `AXEnhancedUserInterface` on, and apps that re-run their own layout.
        case ignore
        /// The app accepts the write but substitutes a value of its own: a minimum window size, or
        /// a position snapped back onto a screen. The stored value is the *clamped* one.
        case clamp(AnyObject)
        /// The AX message never landed (wedged app hitting `AXUIElementSetMessagingTimeout`).
        case timeout
    }

    private let windowId: CGWindowID
    private var attrs: [String: AnyObject]

    init(windowId: CGWindowID = 1, attributes: [String: AnyObject] = [:]) {
        self.windowId = windowId
        attrs = attributes
    }

    /// AX attribute key of every attempted write, in order.
    private(set) var writes: [String] = []
    /// AX attribute key of every read. Recorded because the no-op guard's whole point is trading
    /// writes for reads -- a guard that reads attributes it does not need is also a regression.
    private(set) var reads: [String] = []
    var onWrite: (String) -> WriteOutcome = { _ in .accept }

    /// Install a value as if the app already had it, bypassing `onWrite` and the counters.
    func seed<Attr: WritableAttr>(_ attr: Attr, _ value: Attr.T) {
        attrs[attr.key] = attr.setter(value)
    }

    func get<Attr: ReadableAttr>(_ attr: Attr) -> Attr.T? {
        reads.append(attr.key)
        return attrs[attr.key].flatMap { attr.getter($0) }
    }

    @discardableResult func set<Attr: WritableAttr>(_ attr: Attr, _ value: Attr.T) -> Bool {
        writes.append(attr.key)
        switch onWrite(attr.key) {
            case .accept:
                attrs[attr.key] = attr.setter(value)
                return true
            case .ignore:
                return true // success reported, nothing moved
            case .clamp(let clamped):
                attrs[attr.key] = clamped
                return true
            case .timeout:
                return false
        }
    }

    /// The batch, recorded as ONE read under its own key. Implemented here rather than inherited, so a
    /// `getFrame` that is no longer a protocol requirement shows up as two single reads instead.
    func getFrame() -> (topLeft: CGPoint?, size: CGSize?) {
        reads.append(FakeAxElement.frameRead)
        return (attrs[Ax.topLeftCornerAttr.key].flatMap(Ax.topLeftCornerAttr.getter), attrs[Ax.sizeAttr.key].flatMap(Ax.sizeAttr.getter))
    }

    static let frameRead = "getFrame"

    /// The same, for the fullscreen and minimized batch.
    func getNativeFlags() -> (fullscreen: Bool?, minimized: Bool?) {
        reads.append(FakeAxElement.nativeFlagsRead)
        return (attrs[Ax.isFullscreenAttr.key].flatMap(Ax.isFullscreenAttr.getter), attrs[Ax.minimizedAttr.key].flatMap(Ax.minimizedAttr.getter))
    }

    static let nativeFlagsRead = "getNativeFlags"

    func containingWindowId() -> CGWindowID? { windowId }

    func resetCounters() {
        writes = []
        reads = []
    }
}
