import ApplicationServices
import Foundation

/// Subscribes to Accessibility notifications of one Notes process.
///
/// Notifications are registered on the application element, so they arrive for every
/// window and every note. Delivery happens on the main run loop.
@MainActor
public final class NotesObserver {
    public enum Event: Sendable {
        /// Text or selection changed in some element (often 3–6 times per keystroke).
        case textChanged(AXElement)
        /// Keyboard focus moved to another element.
        case focusChanged(AXElement)
    }

    public let pid: pid_t
    private let observer: AXObserver
    private let app: AXElement
    private let handler: @MainActor (Event) -> Void
    private var isValid = true

    private static let notifications = [
        kAXValueChangedNotification,
        kAXSelectedTextChangedNotification,
        kAXFocusedUIElementChangedNotification,
    ]

    public init(pid: pid_t, handler: @escaping @MainActor (Event) -> Void) throws {
        self.pid = pid
        self.handler = handler
        self.app = .application(pid: pid)

        var created: AXObserver?
        let callback: AXObserverCallback = { _, element, notification, refcon in
            guard let refcon else { return }
            let name = notification as String
            let el = AXElement(element)
            MainActor.assumeIsolated {
                let me = Unmanaged<NotesObserver>.fromOpaque(refcon).takeUnretainedValue()
                me.deliver(name, el)
            }
        }
        let err = AXObserverCreate(pid, callback, &created)
        guard err == .success, let created else { throw NotesAXError(err, "AXObserverCreate") }
        self.observer = created

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for n in Self.notifications {
            let e = AXObserverAddNotification(observer, app.raw, n as CFString, refcon)
            guard e == .success || e == .notificationAlreadyRegistered else {
                throw NotesAXError(e, "AXObserverAddNotification \(n)")
            }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    private func deliver(_ name: String, _ element: AXElement) {
        guard isValid else { return }
        if name == kAXFocusedUIElementChangedNotification as String {
            handler(.focusChanged(element))
        } else {
            handler(.textChanged(element))
        }
    }

    /// Stops delivery. Safe to call more than once and after Notes has quit.
    public func invalidate() {
        guard isValid else { return }
        isValid = false
        for n in Self.notifications {
            AXObserverRemoveNotification(observer, app.raw, n as CFString)
        }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    isolated deinit {
        invalidate()
    }
}
