@testable import AppBundle
import AppKit

final class TestWindow: Window, CustomStringConvertible {
    private var _rect: Rect?

    @MainActor
    private init(_ id: UInt32, _ app: TestApp, _ parent: NonLeafTreeNodeObject, _ adaptiveWeight: CGFloat, _ rect: Rect?) {
        _rect = rect
        super.init(id: id, app, lastFloatingSize: nil, parent: parent, adaptiveWeight: adaptiveWeight, index: INDEX_BIND_LAST)
    }

    @discardableResult
    @MainActor
    static func new(id: UInt32, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat = 1, rect: Rect? = nil, app: TestApp = .shared) -> TestWindow {
        let wi = TestWindow(id, app, parent, adaptiveWeight, rect)
        app._windows.append(wi)
        return wi
    }

    nonisolated var description: String { "TestWindow(\(windowId))" }

    @MainActor
    override func nativeFocus() {
        let app = app as! TestApp
        appForTests = app
        app.focusedWindow = self
    }

    override func closeAxWindow() {
        unbindFromParent()
    }

    var isHiddenInCornerForTest = false
    override var isHiddenInCorner: Bool { isHiddenInCornerForTest }

    /// How many times the title was asked for: on a real window each is an AX round trip.
    @MainActor private(set) var titleReads = 0
    @MainActor override var title: String {
        titleReads += 1
        return description
    }

    /// What macOS would say about this window. `normalizeLayoutReason` is the only production path
    /// that rebinds windows on an ordinary refresh, and it is driven entirely by this pair -- so
    /// without a seam it cannot be exercised headlessly at all.
    /// nil is an app that did not answer.
    @MainActor var nativeState: (fullscreen: Bool, minimized: Bool)? = (false, false)

    @MainActor override func macosNativeState() async throws -> (fullscreen: Bool, minimized: Bool) {
        nativeState ?? nativeStateTheTreeRecords(for: self) // what `MacWindow` answers for a timed-out read
    }
    @MainActor var appHidden = false
    @MainActor override var isMacosAppHidden: Bool { appHidden }
    @MainActor var transparent = false
    @MainActor override var isTransparent: Bool { transparent }

    /// The last frame a command asked for, which a later read answers, as the app would once it moved there.
    override func setAxFrame(_ topLeft: CGPoint?, _ size: CGSize?) {
        guard let topLeft, let size else { return }
        _rect = Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: size.width, height: size.height)
    }
    @MainActor override func getAxSize() async throws -> CGSize? { _rect?.size }

    @MainActor var axRectFails = false
    @MainActor override func getAxRect() async throws -> Rect? {
        if axRectFails { throw CancellationError() }
        return _rect
    }
}
