import AppKit
import Common

/// One element's notifications on its app's observer. Active as long as you keep this class in memory.
class AxSubscription {
    let obs: AXObserver
    let ax: AXUIElement
    let axThreadToken: AxAppThreadToken = axTaskLocalAppThreadToken ?? dieT("axTaskLocalAppThreadToken is not initialized")
    var notifKeys: Set<String> = []

    private init(obs: AXObserver, ax: AXUIElement) {
        axThreadToken.checkEquals(axTaskLocalAppThreadToken)
        self.obs = obs
        self.ax = ax
    }

    /// All of `keys`, or nil. Partly subscribed, `deinit` takes back what did succeed. A window's
    /// notifications carry its `windowId` as their refcon (`axRefcon`).
    ///
    /// "Already registered" is success. An add that waits out `axMessagingTimeout` is still carried out once the
    /// app answers again, and a remove can get lost the same way. macOS then refuses every later add for that
    /// element, but goes on delivering, with the refcon of the first add, which is the same window's id. Taken for
    /// a failure, the window stayed unmanaged until the app or AeroSpork restarted (#97).
    static func subscribe(
        _ obs: AXObserver,
        _ ax: AXUIElement,
        _ keys: [String],
        windowId: UInt32? = nil,
        add: (AXObserver, AXUIElement, CFString, UnsafeMutableRawPointer?) -> AXError = AXObserverAddNotification,
    ) -> AxSubscription? {
        let subscription = AxSubscription(obs: obs, ax: ax)
        var adopted = 0
        for key in keys {
            let error = add(obs, ax, key as CFString, axRefcon(windowId: windowId))
            guard error == .success || error == .notificationAlreadyRegistered else {
                debugLog("AX: could not subscribe window \(windowId ?? 0) to \(key), AX result \(error.rawValue)")
                return nil
            }
            if error == .notificationAlreadyRegistered { adopted += 1 }
            subscription.notifKeys.insert(key)
        }
        if adopted > 0 {
            AppLog.session.notice("window \(windowId ?? 0, privacy: .public): macOS already had \(adopted, privacy: .public) of its \(keys.count, privacy: .public) notifications registered, from an attempt the app answered late")
        }
        return subscription
    }

    deinit {
        // If the app's run loop exited before MacApp.destroy ran, the last reference can
        // drop on the main actor. Never unregister notifications from a foreign thread.
        guard axThreadToken == axTaskLocalAppThreadToken else {
            debugLog("AxSubscription released after its AX thread exited")
            return
        }
        for notifKey in notifKeys {
            AXObserverRemoveNotification(obs, ax, notifKey as CFString)
        }
    }
}

/// A window's id as the refcon of its notifications, so a move or resize during a drag names its window
/// without an `_AXUIElementGetWindow` IPC per event. The id itself, never a pointer to an object: a
/// notification AX had already queued when the subscription went away then carries a number, not a freed
/// object, and a crash here takes the window manager down. Window ids are never 0, so nil still means none.
func axRefcon(windowId: UInt32?) -> UnsafeMutableRawPointer? {
    windowId.flatMap { UnsafeMutableRawPointer(bitPattern: UInt($0)) }
}

func axRefconWindowId(_ refcon: UnsafeMutableRawPointer?) -> UInt32? {
    refcon.map { UInt32(truncatingIfNeeded: UInt(bitPattern: $0)) }
}

/// The one callback of every app's one observer.
func axNotified(_ obs: AXObserver, ax: AXUIElement, notif: CFString, data: UnsafeMutableRawPointer?) {
    switch notif as String {
        case kAXMovedNotification:
            noteFrameNotification(data)
            movedObs(obs, ax: ax, notif: notif, data: data)
        case kAXResizedNotification:
            noteFrameNotification(data)
            resizedObs(obs, ax: ax, notif: notif, data: data)
        default: refreshObs(obs, ax: ax, notif: notif, data: data)
    }
}
