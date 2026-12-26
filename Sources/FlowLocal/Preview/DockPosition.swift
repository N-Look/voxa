import AppKit
import ApplicationServices

/// Accessibility measures down from the top of the primary display.
/// AppKit measures up from its bottom, including on offset displays.
enum DockPosition {
    static func appKitFrame(_ frame: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
    }

    static func baseline(display: CGRect, visible: CGRect, dock: CGRect?) -> CGFloat {
        var top = max(display.minY, visible.minY)
        // The Dock list can float slightly above the edge when magnified.
        // Ignore side Docks and the Dock belonging to another display.
        if let dock, dock.width > dock.height, dock.height > 0,
           dock.midX >= display.minX, dock.midX < display.maxX,
           dock.minY <= display.minY + min(40, dock.height),
           dock.maxY > display.minY, dock.maxY < display.midY {
            top = max(top, dock.maxY)
        }
        // Leave the hot edge clear, easing to an 8 pt gap over a visible Dock.
        return (top + 2 + min(6, (top - display.minY) / 5)).rounded()
    }
}

/// The Dock doesn't post AXMoved notifications for its icon list. A single
/// AXFrame read gives its live slide position without inspecting any icons.
/// Keep all cross-process work off the dictation and UI thread.
private actor DockFrameReader {
    private var list: AXUIElement?

    func read() -> CGRect? {
        if list == nil {
            guard AXIsProcessTrusted(),
                  let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
                    .first?.processIdentifier else { return nil }
            let dock = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(dock, 0.04)
            let containers = attribute(dock, kAXChildrenAttribute) as? [AXUIElement]
            list = containers?.first {
                AXUIElementSetMessagingTimeout($0, 0.04)
                return attribute($0, kAXRoleAttribute) as? String == kAXListRole
            }
        }
        guard let list, let value = attribute(list, "AXFrame"),
              CFGetTypeID(value) == AXValueGetTypeID() else {
            self.list = nil  // Reacquire the list after a Dock restart.
            return nil
        }
        var frame = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &frame) else { return nil }
        return frame
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }
}

/// Sample at animation speed only during a slide or a visit to the hot edge.
/// Between visits, an occasional check also catches keyboard-driven reveals.
@MainActor
final class DockTracker {
    private let reader = DockFrameReader()
    private var task: Task<Void, Never>?
    private var screen: NSScreen?
    var onChange: (CGRect?) -> Void = { _ in }

    deinit { task?.cancel() }

    func watch(_ screen: NSScreen?) {
        guard self.screen !== screen else { return }
        self.screen = screen
        task?.cancel()
        task = nil
        guard let screen else { return }
        let display = screen.frame
        task = Task { [weak self, reader] in
            var lastTop: CGFloat?
            var trackingUntil = ContinuousClock.now
            var nextCheck = ContinuousClock.now
            var nearEdge = false
            var missed = 0
            while !Task.isCancelled {
                let pointer = NSEvent.mouseLocation
                let edge = display.contains(pointer) && pointer.y <= (lastTop ?? display.minY) + 8
                if edge != nearEdge { trackingUntil = .now + .milliseconds(650) }
                nearEdge = edge
                if edge || .now < trackingUntil || .now >= nextCheck {
                    let raw = await reader.read()
                    guard let self, !Task.isCancelled, let first = NSScreen.screens.first else { return }
                    missed = raw == nil ? missed + 1 : 0
                    // Don't drop the overlay for a single missed response.
                    if raw != nil || missed == 2 {
                        let dock = raw.map { DockPosition.appKitFrame($0, primaryTop: first.frame.maxY) }
                        let top = DockPosition.baseline(display: display, visible: screen.visibleFrame, dock: dock)
                        if lastTop != top {
                            if lastTop != nil { trackingUntil = .now + .milliseconds(300) }
                            lastTop = top
                            self.onChange(dock)
                        }
                    }
                    let raised = (lastTop ?? display.minY) > max(display.minY, screen.visibleFrame.minY) + 8
                    nextCheck = .now + (raised ? .milliseconds(60) : .seconds(1))
                }
                let fast = ContinuousClock.now < trackingUntil
                do { try await Task.sleep(for: .milliseconds(fast ? 15 : 80)) } catch { return }
            }
        }
    }
}
