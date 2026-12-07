import ApplicationServices
import Foundation

// Pure grading of the answers the click chain gets from accessibility. Nothing here calls accessibility; the callers
// pass in the AXError they received. The chain may try its next way only when an answer proves the app ran nothing.

/// Whether a click-chain AX action ran: true when it did, false when the answer proves the app ran nothing, so the
/// chain may try its next way. Any other answer can come after the app acted: an app busy past the AX messaging
/// timeout answers cannotComplete while the action runs, and AppKit answers AXConfirm on a table cell with
/// attributeUnsupported after it started editing. Those throw, so one click never lands a second time through
/// another way.
func clickActionRan(_ result: AXError, action: String) throws -> Bool {
    switch result {
    case .success:
        return true
    case .attributeUnsupported where action.caseInsensitiveCompare("AXOpen") == .orderedSame:
        // Legacy apps answer AXOpen with attributeUnsupported after opening the item.
        return true
    case .actionUnsupported, .illegalArgument, .notImplemented, .invalidUIElement:
        return false
    case .failure, .cannotComplete, .attributeUnsupported, .noValue:
        throw ComputerUseError.message(clickMayHaveActedMessage(what: action, result: result))
    default:
        throw ComputerUseError.message("AXUIElementPerformAction(\(action)) failed with \(result.rawValue)")
    }
}

/// The same grading for an attribute the click chain writes: a write the attribute refused never applied, so the
/// chain may go on. A generic failure or a timeout may have applied it, so the chain stops.
func clickAttributeWasSet(_ result: AXError, attribute: String) throws -> Bool {
    switch result {
    case .success:
        return true
    case .attributeUnsupported, .actionUnsupported, .illegalArgument, .noValue, .notImplemented, .invalidUIElement:
        return false
    case .failure, .cannotComplete:
        throw ComputerUseError.message(clickMayHaveActedMessage(what: "setting \(attribute)", result: result))
    default:
        throw ComputerUseError.message("AXUIElementSetAttributeValue(\(attribute)) failed with \(result.rawValue)")
    }
}

/// The grading for the one AXUIElementPerformAction that perform_secondary_action sends. It is never retried. A generic
/// failure or a timeout can come after the app ran the action (a custom close or delete action, say), so those throw
/// the click wording that says it may have run and to read the app state first. Any other answer keeps its raw text.
func checkSecondaryActionResult(_ result: AXError, action: String) throws {
    switch result {
    case .success:
        return
    case .failure, .cannotComplete:
        throw ComputerUseError.message(clickMayHaveActedMessage(what: action, result: result))
    default:
        throw ComputerUseError.message("AXUIElementPerformAction failed with \(result.rawValue)")
    }
}

/// The error for a click whose outcome is unknown. Unlike the sky_key menu note, which reports success with a note,
/// this is an error: a batch must stop here rather than run a later step (such as Send) on an unknown state.
func clickMayHaveActedMessage(what: String, result: AXError) -> String {
    let answer = result == .cannotComplete
        ? "the app did not answer in time (AXError \(result.rawValue))"
        : "the app answered AXError \(result.rawValue)"
    return "click: \(what) went out and \(answer). It may have run, so no other click method was tried. "
        + "Call get_app_state and check the app's state before clicking again; a repeat could act twice."
}

/// Sends `action` up to `repeatCount` times and grades each answer through `clickActionRan`. Returns false only when
/// the first send proves the app ran nothing, so the caller may try another way. A refusal after at least one
/// delivered press throws: a partly delivered multi-click must never restart through another click method.
func performClickActionSequence(
    action: String,
    repeatCount: Int,
    send: () throws -> AXError,
    pause: () -> Void = { Thread.sleep(forTimeInterval: 0.05) }
) throws -> Bool {
    let attempts = max(repeatCount, 1)
    for index in 0..<attempts {
        let result = try send()
        guard try clickActionRan(result, action: action) else {
            guard index == 0 else {
                throw ComputerUseError.message(
                    "click: \(action) \(index + 1) of \(attempts) was refused after \(index) went out, so no other "
                        + "click method was tried. Call get_app_state and check the app's state before clicking again."
                )
            }
            return false
        }
        // Only a legacy AXOpen reaches here without success; it already opened, so never open it again.
        if result != .success {
            return true
        }
        if index < attempts - 1 {
            pause()
        }
    }

    return true
}

/// The refusal for an element-index press on a control that says it is disabled, or nil to go ahead. AppKit answers
/// AXPress on a disabled NSButton with success and runs nothing, so without this the click reads as delivered. A
/// menu item is let through: a closed menu reports its items as they were when it last opened, and the app decides.
/// An unknown role is not exempt.
func disabledControlRefusal(enabled: Bool?, role: String?, elementIndex: String) -> String? {
    guard enabled == false, role != kAXMenuItemRole as String, role != kAXMenuBarItemRole as String else {
        return nil
    }
    return "element \(elementIndex) is disabled, so nothing was sent. Wait for it to be enabled, or act on another element."
}
