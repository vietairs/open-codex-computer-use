import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

enum MouseButtonKind: String {
    case left
    case right
    case middle

    var cgButton: CGMouseButton {
        switch self {
        case .left:
            return .left
        case .right:
            return .right
        case .middle:
            return .center
        }
    }

    var downEvent: CGEventType {
        switch self {
        case .left:
            return .leftMouseDown
        case .right:
            return .rightMouseDown
        case .middle:
            return .otherMouseDown
        }
    }

    var upEvent: CGEventType {
        switch self {
        case .left:
            return .leftMouseUp
        case .right:
            return .rightMouseUp
        case .middle:
            return .otherMouseUp
        }
    }
}

enum InputSimulation {
    static let maxKeyboardUnicodeChunkLength = 64

    static func prepareAppForGlobalPointerInput(_ app: RunningAppDescriptor) {
        if raiseAppWindowViaAccessibility(pid: app.pid) {
            Thread.sleep(forTimeInterval: 0.12)
            return
        }

        _ = app.runningApplication.activate(options: [.activateAllWindows])
        Thread.sleep(forTimeInterval: 0.25)
    }

    static func clickGlobally(at point: CGPoint, button: MouseButtonKind, clickCount: Int) throws {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            throw ComputerUseError.message("Failed to create HID event source.")
        }

        for _ in 0..<max(clickCount, 1) {
            try postMouseEvent(type: .mouseMoved, source: source, point: point, button: button.cgButton, clickState: clickCount)
            try postMouseEvent(type: button.downEvent, source: source, point: point, button: button.cgButton, clickState: clickCount)
            try postMouseEvent(type: button.upEvent, source: source, point: point, button: button.cgButton, clickState: clickCount)
        }
    }

    static func clickTargeted(at point: CGPoint, button: MouseButtonKind, clickCount: Int, pid: pid_t) throws {
        guard let source = CGEventSource(stateID: .combinedSessionState) else {
            throw ComputerUseError.message("Failed to create app-post event source.")
        }

        for _ in 0..<max(clickCount, 1) {
            try postMouseEventToPid(type: .mouseMoved, source: source, point: point, button: button.cgButton, clickState: clickCount, pid: pid)
            try postMouseEventToPid(type: button.downEvent, source: source, point: point, button: button.cgButton, clickState: clickCount, pid: pid)
            try postMouseEventToPid(type: button.upEvent, source: source, point: point, button: button.cgButton, clickState: clickCount, pid: pid)
        }
    }

    // CGEventSetWindowLocation routes events to an off-screen window (Stage Manager background).
    // Resolved at runtime so the binary distributes without linking private frameworks.
    private typealias CGEventSetWindowLocationFn = @convention(c) (CGEvent, CGPoint) -> Void

    static func clickBackgrounded(
        at screenPoint: CGPoint,
        windowID: CGWindowID,
        windowBounds: CGRect,
        button: MouseButtonKind,
        clickCount: Int,
        pid: pid_t
    ) throws {
        // RTLD_DEFAULT is a C macro ((void*)-2) and can't be imported; use the bitpattern directly.
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") else {
            try clickTargeted(at: screenPoint, button: button, clickCount: clickCount, pid: pid)
            return
        }
        let setWindowLocation = unsafeBitCast(sym, to: CGEventSetWindowLocationFn.self)

        guard let source = CGEventSource(stateID: .combinedSessionState) else {
            throw ComputerUseError.message("Failed to create targeted event source.")
        }

        let localPoint = CGPoint(
            x: screenPoint.x - windowBounds.origin.x,
            y: screenPoint.y - windowBounds.origin.y
        )
        let windowIDValue = Int64(windowID)

        for _ in 0..<max(clickCount, 1) {
            guard let down = CGEvent(mouseEventSource: source, mouseType: button.downEvent,
                                     mouseCursorPosition: screenPoint, mouseButton: button.cgButton),
                  let up = CGEvent(mouseEventSource: source, mouseType: button.upEvent,
                                   mouseCursorPosition: screenPoint, mouseButton: button.cgButton) else {
                throw ComputerUseError.message("Failed to create background mouse events.")
            }

            // Fields 91/92: window-under-pointer and event-target-window.
            down.setIntegerValueField(CGEventField(rawValue: 91)!, value: windowIDValue)
            down.setIntegerValueField(CGEventField(rawValue: 92)!, value: windowIDValue)
            up.setIntegerValueField(CGEventField(rawValue: 91)!, value: windowIDValue)
            up.setIntegerValueField(CGEventField(rawValue: 92)!, value: windowIDValue)

            setWindowLocation(down, localPoint)
            setWindowLocation(up, localPoint)

            down.postToPid(pid)
            Thread.sleep(forTimeInterval: 0.03)
            up.postToPid(pid)
            Thread.sleep(forTimeInterval: 0.03)
        }
    }

    static func clickWithSkyLight(
        at screenPoint: CGPoint,
        windowPoint: CGPoint,
        windowBounds: CGRect,
        windowID: CGWindowID,
        clickCount: Int,
        pid: pid_t
    ) throws {
        try SkyClickDispatcher.click(
            target: SkyClickTarget(
                screenPoint: screenPoint,
                windowPoint: windowPoint,
                windowBounds: windowBounds,
                windowID: windowID,
                pid: pid
            ),
            clickCount: clickCount
        )
    }

    @discardableResult
    static func typeTextWithSkyLight(_ text: String, windowID: CGWindowID, pid: pid_t) throws -> SkyKeyboardDelivery {
        try SkyKeyboardDispatcher.typeText(
            target: SkyKeyboardTarget(windowID: windowID, pid: pid),
            text: text
        )
    }

    @discardableResult
    static func pressKeyWithSkyLight(_ specification: String, windowID: CGWindowID, pid: pid_t) throws -> SkyKeyboardDelivery {
        try SkyKeyboardDispatcher.pressKey(
            target: SkyKeyboardTarget(windowID: windowID, pid: pid),
            key: specification
        )
    }

    static func scrollTargeted(at point: CGPoint, direction: String, pages: Double, pid: pid_t) throws {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: wheel1(direction: direction, pages: pages), wheel2: wheel2(direction: direction, pages: pages), wheel3: 0) else {
            throw ComputerUseError.message("Failed to create scroll event.")
        }

        event.location = point
        event.postToPid(pid)
        Thread.sleep(forTimeInterval: 0.1)
    }

    static func scrollGlobally(at point: CGPoint, direction: String, pages: Double) throws {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: wheel1(direction: direction, pages: pages), wheel2: wheel2(direction: direction, pages: pages), wheel3: 0) else {
            throw ComputerUseError.message("Failed to create scroll event.")
        }

        event.location = point
        event.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.1)
    }

    static func dragTargeted(from start: CGPoint, to end: CGPoint, pid: pid_t) throws {
        guard let source = CGEventSource(stateID: .combinedSessionState) else {
            throw ComputerUseError.message("Failed to create targeted event source.")
        }

        let release = try preparedMouseRelease(source: source, point: start)
        try postMouseEventToPid(type: .mouseMoved, source: source, point: start, button: .left, clickState: 1, pid: pid)
        try postMouseEventToPid(type: .leftMouseDown, source: source, point: start, button: .left, clickState: 1, pid: pid)

        try withMouseReleaseOnFailure(release: { postPreparedRelease(release, pid: pid) }) {
            let points = (1...10).map { step -> CGPoint in
                let progress = CGFloat(step) / 10
                return CGPoint(
                    x: start.x + ((end.x - start.x) * progress),
                    y: start.y + ((end.y - start.y) * progress)
                )
            }
            try postDragSteps(points, post: { point in
                try postMouseEventToPid(type: .leftMouseDragged, source: source, point: point, button: .left, clickState: 1, pid: pid)
            }, delivered: { release.location = $0 })

            try postMouseEventToPid(type: .leftMouseUp, source: source, point: end, button: .left, clickState: 1, pid: pid)
        }
    }

    static func dragGlobally(from start: CGPoint, to end: CGPoint) throws {
        // A nil (default) event source posted to the HID tap, with per-step deltas and
        // no timestamp override. This is what lets macOS recognize the synthetic
        // sequence as a real window-server drag on current releases.
        let gesture = dragGestureEventNumber()
        let release = try preparedMouseRelease(source: nil, point: start, eventNumber: gesture)
        try postMouseEvent(type: .mouseMoved, source: nil, point: start, button: .left, clickState: 1)
        try postMouseEvent(type: .leftMouseDown, source: nil, point: start, button: .left, clickState: 1, eventNumber: gesture)

        try withMouseReleaseOnFailure(release: { postPreparedRelease(release) }) {
            // Clear the OS drag threshold before motion, or the gesture reads as a click.
            Thread.sleep(forTimeInterval: 0.05)

            var previous = start
            let steps = dragStepCount(from: start, to: end)
            let points = (1...steps).map { step -> CGPoint in
                let progress = CGFloat(step) / CGFloat(steps)
                return CGPoint(
                    x: start.x + ((end.x - start.x) * progress),
                    y: start.y + ((end.y - start.y) * progress)
                )
            }
            try postDragSteps(points, post: { point in
                let delta = CGSize(width: point.x - previous.x, height: point.y - previous.y)
                try postMouseEvent(type: .leftMouseDragged, source: nil, point: point, button: .left, clickState: 1, delta: delta, eventNumber: gesture)
                previous = point
            }, delivered: { release.location = $0 })

            try postMouseEvent(type: .leftMouseUp, source: nil, point: end, button: .left, clickState: 1, eventNumber: gesture)
        }
    }

    /// Runs `body` after the mouse button went down and posts `release` only when `body` throws, so a drag that
    /// fails partway never leaves the button held. On success `body` posted its own release and nothing extra goes
    /// out. The press itself stays outside: a press that failed owns no release.
    static func withMouseReleaseOnFailure(release: () -> Void, body: () throws -> Void) rethrows {
        var finished = false
        defer {
            if !finished {
                release()
            }
        }
        try body()
        finished = true
    }

    /// Posts each drag step in order and reports each point the target received, so a release after a failed step
    /// lands where the pointer last was, not at a point that never went out.
    static func postDragSteps(_ points: [CGPoint], post: (CGPoint) throws -> Void, delivered: (CGPoint) -> Void) rethrows {
        for point in points {
            try post(point)
            delivered(point)
        }
    }

    /// The left-button release a drag posts if it fails, created before the press so that posting it later cannot
    /// fail. It carries the same click state and gesture number as the drag's own events.
    private static func preparedMouseRelease(source: CGEventSource?, point: CGPoint, eventNumber: Int64? = nil) throws -> CGEvent {
        guard let event = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
            throw ComputerUseError.message("Failed to prepare mouse release before pressing.")
        }
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        applyDragMotionFields(to: event, delta: nil, eventNumber: eventNumber)
        return event
    }

    private static func postPreparedRelease(_ event: CGEvent, pid: pid_t? = nil) {
        // The event was created before the press; delivery must carry the current time.
        event.timestamp = DispatchTime.now().uptimeNanoseconds
        if let pid {
            event.postToPid(pid)
        } else {
            event.post(tap: .cghidEventTap)
        }
        Thread.sleep(forTimeInterval: 0.03)
    }

    static func typeText(_ text: String, pid: pid_t) throws {
        for chunk in keyboardUnicodeChunks(for: text) {
            var mutableChunk = chunk
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
                throw ComputerUseError.message("Failed to create keyboard event.")
            }

            mutableChunk.withUnsafeMutableBufferPointer { buffer in
                guard let baseAddress = buffer.baseAddress else {
                    return
                }

                down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: baseAddress)
                up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: baseAddress)
            }
            down.postToPid(pid)
            up.postToPid(pid)
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    static func keyboardUnicodeChunks(for text: String, maxUTF16Units: Int = maxKeyboardUnicodeChunkLength) -> [[UniChar]] {
        precondition(maxUTF16Units > 0, "maxUTF16Units must be positive")

        var chunks: [[UniChar]] = []
        var current: [UniChar] = []

        for character in text {
            let units = Array(String(character).utf16)
            if !current.isEmpty, current.count + units.count > maxUTF16Units {
                chunks.append(current)
                current.removeAll(keepingCapacity: true)
            }

            current.append(contentsOf: units)
        }

        if !current.isEmpty {
            chunks.append(current)
        }

        return chunks
    }

    static func pressKey(_ specification: String, pid: pid_t) throws {
        let parsed = try KeyPressParser.parse(specification)
        var activeFlags: CGEventFlags = []

        for modifier in parsed.modifiers {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: modifier.keyCode, keyDown: true) else {
                throw ComputerUseError.message("Failed to create modifier key down event.")
            }

            activeFlags.insert(modifier.flag)
            event.flags = activeFlags
            event.postToPid(pid)
        }

        guard let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: parsed.keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: parsed.keyCode, keyDown: false) else {
            throw ComputerUseError.message("Failed to create key event.")
        }

        keyDown.flags = activeFlags
        keyUp.flags = activeFlags
        keyDown.postToPid(pid)
        keyUp.postToPid(pid)

        for modifier in parsed.modifiers.reversed() {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: modifier.keyCode, keyDown: false) else {
                throw ComputerUseError.message("Failed to create modifier key up event.")
            }

            event.flags = activeFlags
            event.postToPid(pid)
            activeFlags.remove(modifier.flag)
        }

        Thread.sleep(forTimeInterval: 0.1)
    }

    private static func postMouseEvent(type: CGEventType, source: CGEventSource?, point: CGPoint, button: CGMouseButton, clickState: Int, delta: CGSize? = nil, eventNumber: Int64? = nil) throws {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else {
            throw ComputerUseError.message("Failed to create mouse event \(type.rawValue).")
        }

        event.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
        applyDragMotionFields(to: event, delta: delta, eventNumber: eventNumber)
        // Nothing that can throw may follow the post, or a failed drag would release the button twice.
        event.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.03)
    }

    /// A synthetic macOS drag registers only when each dragged event carries the
    /// per-step movement delta: macOS reads kCGMouseEventDeltaX/Y (both the integer
    /// and double fields), not the absolute position, to decide the pointer moved.
    /// Applied only to drag events (delta != nil); clicks are unchanged.
    private static func applyDragMotionFields(to event: CGEvent, delta: CGSize?, eventNumber: Int64? = nil) {
        if eventNumber != nil || delta != nil {
            event.flags = []
        }
        if let eventNumber {
            event.setIntegerValueField(.mouseEventNumber, value: eventNumber)
        }
        guard let delta else { return }
        // Non-trapping: a non-finite or huge delta clamps instead of crashing the agent.
        let dx = Int64(renderedInt(delta.width.rounded()))
        let dy = Int64(renderedInt(delta.height.rounded()))
        event.setIntegerValueField(.mouseEventDeltaX, value: dx)
        event.setIntegerValueField(.mouseEventDeltaY, value: dy)
        event.setDoubleValueField(.mouseEventDeltaX, value: Double(dx))
        event.setDoubleValueField(.mouseEventDeltaY, value: Double(dy))
    }

    /// Whether synthetic drag events need a matching gesture event number. Older
    /// macOS ignores it; recent releases require it (codex#43047 reports 26/27).
    static func needsDragEventNumber(majorVersion: Int) -> Bool { majorVersion >= 26 }

    /// A gesture identity shared by the down/dragged/up sequence, seeded above the
    /// system's last event number so recent macOS treats the sequence as one drag.
    private static func dragGestureEventNumber() -> Int64? {
        guard needsDragEventNumber(majorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion) else { return nil }
        let hid = CGEventSourceStateID.hidSystemState
        let base = Int64(CGEventSource.counterForEventType(hid, eventType: .leftMouseDown))
            + Int64(CGEventSource.counterForEventType(hid, eventType: .rightMouseDown))
            + Int64(CGEventSource.counterForEventType(hid, eventType: .otherMouseDown))
        return base + 1
    }

    /// Coarse interpolation makes large per-event jumps that macOS drag recognition
    /// can miss, so scale step count with distance (~4px/step) within a sane range.
    static func dragStepCount(from start: CGPoint, to end: CGPoint) -> Int {
        let distance = hypot(end.x - start.x, end.y - start.y)
        return min(max(renderedInt((distance / 4).rounded(.up)), 10), 60)
    }

    private static func postMouseEventToPid(type: CGEventType, source: CGEventSource, point: CGPoint, button: CGMouseButton, clickState: Int, pid: pid_t) throws {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else {
            throw ComputerUseError.message("Failed to create mouse event \(type.rawValue).")
        }

        event.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
        // Nothing that can throw may follow the post, or a failed drag would release the button twice.
        event.postToPid(pid)
        Thread.sleep(forTimeInterval: 0.03)
    }

    private static func raiseAppWindowViaAccessibility(pid: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        guard let window = preferredWindow(for: appElement) else {
            return false
        }

        if performAction(named: kAXRaiseAction as String, on: window) {
            return true
        }

        if setBoolAttribute(named: kAXMainAttribute as String, on: window) {
            return true
        }

        if setBoolAttribute(named: kAXFocusedAttribute as String, on: window) {
            return true
        }

        return false
    }

    private static func preferredWindow(for appElement: AXUIElement) -> AXUIElement? {
        copyElement(appElement, attribute: kAXFocusedWindowAttribute)
            ?? copyArray(appElement, attribute: kAXWindowsAttribute)?.first
    }

    private static func performAction(named action: String, on element: AXUIElement) -> Bool {
        guard availableActions(for: element).contains(where: { $0.caseInsensitiveCompare(action) == .orderedSame }) else {
            return false
        }

        return AXUIElementPerformAction(element, action as CFString) == .success
    }

    private static func setBoolAttribute(named attribute: String, on element: AXUIElement) -> Bool {
        guard isSettable(element: element, attribute: attribute) else {
            return false
        }

        return AXUIElementSetAttributeValue(element, attribute as CFString, kCFBooleanTrue) == .success
    }

    private static func isSettable(element: AXUIElement, attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        let result = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
        return result == .success && settable.boolValue
    }

    private static func availableActions(for element: AXUIElement) -> [String] {
        var actions: CFArray?
        let result = AXUIElementCopyActionNames(element, &actions)
        guard result == .success, let actions else {
            return []
        }

        return actions as? [String] ?? []
    }

    private static func copyElement(_ element: AXUIElement, attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard result == .success, let value else {
            return nil
        }

        return (value as! AXUIElement)
    }

    private static func copyArray(_ element: AXUIElement, attribute: String) -> [AXUIElement]? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard result == .success, let value else {
            return nil
        }

        return value as? [AXUIElement]
    }

    private static func wheel1(direction: String, pages: Double) -> Int32 {
        switch direction {
        case "up":
            return scrollWheelDelta(for: pages)
        case "down":
            return -scrollWheelDelta(for: pages)
        default:
            return 0
        }
    }

    private static func wheel2(direction: String, pages: Double) -> Int32 {
        switch direction {
        case "left":
            return scrollWheelDelta(for: pages)
        case "right":
            return -scrollWheelDelta(for: pages)
        default:
            return 0
        }
    }

    private static func scrollWheelDelta(for pages: Double) -> Int32 {
        let rawValue = (12.0 * pages).rounded(.toNearestOrAwayFromZero)
        let clamped = min(Double(Int32.max), max(1, rawValue))
        return Int32(clamped)
    }
}
