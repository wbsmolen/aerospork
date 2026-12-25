@testable import AppBundle
import AppKit
import Common
import XCTest

final class AxSubscriptionTeardownTest: XCTestCase {
    /// If the app thread exits before MacApp.destroy's queued cleanup runs, the last
    /// reference can drop on the main actor. This used to trap in AxSubscription.deinit.
    @MainActor
    func testDroppedCleanupReleaseOnMainActorDoesNotCrash() {
        let token = AxAppThreadToken(pid: getpid(), idForDebug: "test-ax-thread")
        weak var released: AxSubscription?
        var holder: ThreadGuardedValue<[AxSubscription]>?
        $axTaskLocalAppThreadToken.withValue(token) {
            guard let obs = AXObserver.new(getpid(), { _, _, _, _ in }) else { die() }
            let subscription = AxSubscription.subscribe(obs, AXUIElementCreateSystemWide(), []).orDie()
            released = subscription
            holder = ThreadGuardedValue([subscription])
        }
        withExtendedLifetime(holder) { XCTAssertNotNil(released) }
        holder = nil
        XCTAssertNil(released)
    }

    // The observer is now shared by the app. Releasing one window's subscription on
    // its owning thread must not remove the run-loop source used by the others.
    func testOnThreadReleaseLeavesSharedObserverRunning() throws {
        let token = AxAppThreadToken(pid: getpid(), idForDebug: "test-ax-thread")
        try $axTaskLocalAppThreadToken.withValue(token) {
            let obs = try XCTUnwrap(AXObserver.new(getpid()) { _, _, _, _ in })
            let source = AXObserverGetRunLoopSource(obs)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
            defer { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .defaultMode) }
            var subscription = AxSubscription.subscribe(obs, AXUIElementCreateSystemWide(), [])
            XCTAssertNotNil(subscription)
            subscription = nil
            XCTAssertTrue(CFRunLoopContainsSource(CFRunLoopGetCurrent(), source, .defaultMode))
        }
    }
}
