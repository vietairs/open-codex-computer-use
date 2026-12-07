import ApplicationServices
import XCTest
@testable import OpenComputerUseKit

/// The click chain may try another way only when the app's answer proves it ran nothing. Any answer that can come
/// after the app acted stops the chain and throws, so one click never lands twice.
final class ClickOutcomeGradingTests: XCTestCase {
    /// Every case of the SDK `AXError` enum (AXError.h, `kAXErrorSuccess` through `kAXErrorNotEnoughPrecision`),
    /// listed by hand so the expected tables below do not depend on the switch statements under test.
    private static let allAXErrors: [AXError] = [
        .success,
        .failure,
        .illegalArgument,
        .invalidUIElement,
        .invalidUIElementObserver,
        .cannotComplete,
        .attributeUnsupported,
        .actionUnsupported,
        .notificationUnsupported,
        .notImplemented,
        .notificationAlreadyRegistered,
        .notificationNotRegistered,
        .apiDisabled,
        .noValue,
        .parameterizedAttributeUnsupported,
        .notEnoughPrecision,
    ]

    /// The intended contract for an AXPress answer: "ran", "refused" (the app ran nothing, try another way) or
    /// "stop" (the app may have acted, or the answer is not understood).
    private static let pressContract: [AXError: String] = [
        .success: "ran",
        .failure: "stop",
        .illegalArgument: "refused",
        .invalidUIElement: "refused",
        .invalidUIElementObserver: "stop",
        .cannotComplete: "stop",
        .attributeUnsupported: "stop",
        .actionUnsupported: "refused",
        .notificationUnsupported: "stop",
        .notImplemented: "refused",
        .notificationAlreadyRegistered: "stop",
        .notificationNotRegistered: "stop",
        .apiDisabled: "stop",
        .noValue: "stop",
        .parameterizedAttributeUnsupported: "stop",
        .notEnoughPrecision: "stop",
    ]

    /// AXOpen differs from AXPress in one place: legacy apps answer attributeUnsupported after opening.
    private static let openContract: [AXError: String] = {
        var table = pressContract
        table[.attributeUnsupported] = "ran"
        return table
    }()

    /// The intended contract for an attribute the click chain writes: "set", "refused" (never applied) or "stop".
    private static let attributeContract: [AXError: String] = [
        .success: "set",
        .failure: "stop",
        .illegalArgument: "refused",
        .invalidUIElement: "refused",
        .invalidUIElementObserver: "stop",
        .cannotComplete: "stop",
        .attributeUnsupported: "refused",
        .actionUnsupported: "refused",
        .notificationUnsupported: "stop",
        .notImplemented: "refused",
        .notificationAlreadyRegistered: "stop",
        .notificationNotRegistered: "stop",
        .apiDisabled: "stop",
        .noValue: "refused",
        .parameterizedAttributeUnsupported: "stop",
        .notEnoughPrecision: "stop",
    ]

    private func ran(_ result: AXError, _ action: String = kAXPressAction) -> String {
        do {
            return try clickActionRan(result, action: action) ? "ran" : "refused"
        } catch {
            return "stop"
        }
    }

    private func set(_ result: AXError) -> String {
        do {
            return try clickAttributeWasSet(result, attribute: kAXSelectedChildrenAttribute) ? "set" : "refused"
        } catch {
            return "stop"
        }
    }

    private func message(of body: () throws -> Any) -> String? {
        do {
            _ = try body()
            return nil
        } catch {
            return (error as? ComputerUseError)?.errorDescription
        }
    }

    func testClickSequenceNeverFallsBackAfterPartialDelivery() throws {
        let throwingOutcomes: [[AXError]] = [[.success, .actionUnsupported], [.success, .cannotComplete], [.cannotComplete]]
        for outcomes in throwingOutcomes {
            var calls = 0
            XCTAssertThrowsError(try performClickActionSequence(action: "AXPress", repeatCount: 3, send: {
                defer { calls += 1 }
                return outcomes[calls]
            }, pause: {}), "\(outcomes.map(\.rawValue))")
            XCTAssertEqual(calls, outcomes.count, "\(outcomes.map(\.rawValue))")
        }

        var calls = 0
        XCTAssertFalse(try performClickActionSequence(action: "AXPress", repeatCount: 2, send: {
            calls += 1
            return .actionUnsupported
        }, pause: {}))
        XCTAssertEqual(calls, 1)

        calls = 0
        XCTAssertTrue(try performClickActionSequence(action: "AXPress", repeatCount: 2, send: {
            calls += 1
            return .success
        }, pause: {}))
        XCTAssertEqual(calls, 2)

        calls = 0
        XCTAssertTrue(try performClickActionSequence(action: "AXOpen", repeatCount: 2, send: {
            calls += 1
            return .attributeUnsupported
        }, pause: {}))
        XCTAssertEqual(calls, 1, "an AXOpen that answered attributeUnsupported already opened; it must not open twice")
    }

    func testPausesOnlyBetweenDeliveredPresses() throws {
        var pauses = 0
        XCTAssertTrue(try performClickActionSequence(action: "AXPress", repeatCount: 3, send: { .success }, pause: {
            pauses += 1
        }))
        XCTAssertEqual(pauses, 2)
    }

    func testClickChainTriesAnotherWayOnlyWhenTheAppRanNothing() {
        XCTAssertEqual(ran(.success), "ran")
        for refused: AXError in [.actionUnsupported, .illegalArgument, .notImplemented, .invalidUIElement] {
            XCTAssertEqual(ran(refused), "refused", "\(refused.rawValue)")
        }
        // An app busy past the AX timeout answers cannotComplete while the press runs.
        for mayHaveActed: AXError in [.failure, .cannotComplete, .attributeUnsupported, .noValue, .apiDisabled] {
            XCTAssertEqual(ran(mayHaveActed), "stop", "\(mayHaveActed.rawValue)")
        }
        XCTAssertEqual(ran(.attributeUnsupported, "AXOpen"), "ran")

        XCTAssertEqual(set(.success), "set")
        for refused: AXError in [.attributeUnsupported, .actionUnsupported, .illegalArgument, .noValue, .notImplemented, .invalidUIElement] {
            XCTAssertEqual(set(refused), "refused", "\(refused.rawValue)")
        }
        for mayHaveApplied: AXError in [.failure, .cannotComplete] {
            XCTAssertEqual(set(mayHaveApplied), "stop", "\(mayHaveApplied.rawValue)")
        }
    }

    func testEveryAXErrorIsGradedByTheStatedContract() throws {
        XCTAssertEqual(Self.allAXErrors.count, 16)
        XCTAssertEqual(Set(Self.allAXErrors.map(\.rawValue)).count, 16)
        for result in Self.allAXErrors {
            let press = try XCTUnwrap(Self.pressContract[result], "\(result.rawValue)")
            let open = try XCTUnwrap(Self.openContract[result], "\(result.rawValue)")
            let attribute = try XCTUnwrap(Self.attributeContract[result], "\(result.rawValue)")
            XCTAssertEqual(ran(result), press, "AXPress \(result.rawValue)")
            XCTAssertEqual(ran(result, "AXOpen"), open, "AXOpen \(result.rawValue)")
            XCTAssertEqual(set(result), attribute, "attribute \(result.rawValue)")

            for (action, expected) in [(kAXPressAction, press), ("AXOpen", open)] {
                let sequence: String
                do {
                    sequence = try performClickActionSequence(action: action, repeatCount: 1, send: { result }, pause: {})
                        ? "ran" : "refused"
                } catch {
                    sequence = "stop"
                }
                XCTAssertEqual(sequence, expected, "sequence \(action) \(result.rawValue)")
            }
        }
    }

    func testMayHaveActedMessagesUseTheForkWording() {
        XCTAssertEqual(
            message { try clickActionRan(.cannotComplete, action: kAXPressAction) },
            "click: AXPress went out and the app did not answer in time (AXError -25204). It may have run, so no other "
                + "click method was tried. Call get_app_state and check the app's state before clicking again; a repeat "
                + "could act twice."
        )
        XCTAssertEqual(
            message { try clickActionRan(.failure, action: kAXPressAction) },
            "click: AXPress went out and the app answered AXError -25200. It may have run, so no other click method was "
                + "tried. Call get_app_state and check the app's state before clicking again; a repeat could act twice."
        )

        var calls = 0
        let outcomes: [AXError] = [.success, .actionUnsupported]
        XCTAssertEqual(
            message {
                try performClickActionSequence(action: kAXPressAction, repeatCount: 3, send: {
                    defer { calls += 1 }
                    return outcomes[calls]
                }, pause: {})
            },
            "click: AXPress 2 of 3 was refused after 1 went out, so no other click method was tried. Call get_app_state "
                + "and check the app's state before clicking again."
        )
    }

    func testEveryStopMessageTellsTheCallerToReadStateFirst() throws {
        var messages: [String] = []
        for result: AXError in [.failure, .cannotComplete, .attributeUnsupported, .noValue] {
            messages.append(try XCTUnwrap(message { try clickActionRan(result, action: kAXPressAction) }))
        }
        for result: AXError in [.failure, .cannotComplete] {
            messages.append(try XCTUnwrap(message {
                try clickAttributeWasSet(result, attribute: kAXSelectedChildrenAttribute)
            }))
        }
        for outcomes: [AXError] in [[.success, .actionUnsupported], [.success, .cannotComplete], [.success, .success, .illegalArgument]] {
            var calls = 0
            messages.append(try XCTUnwrap(message {
                try performClickActionSequence(action: kAXPressAction, repeatCount: 3, send: {
                    defer { calls += 1 }
                    return outcomes[calls]
                }, pause: {})
            }))
        }

        for text in messages {
            XCTAssertTrue(text.contains("may have run") || text.contains("went out"), text)
            XCTAssertTrue(text.contains("get_app_state"), text)
        }
    }

    func testUnknownAnswersKeepTheirRawErrorText() {
        XCTAssertEqual(
            message { try clickActionRan(.apiDisabled, action: kAXPressAction) },
            "AXUIElementPerformAction(AXPress) failed with -25211"
        )
        XCTAssertEqual(
            message { try clickAttributeWasSet(.apiDisabled, attribute: kAXSelectedChildrenAttribute) },
            "AXUIElementSetAttributeValue(AXSelectedChildren) failed with -25211"
        )
    }

    /// A secondary action is sent once and never retried. Failure and cannotComplete can come after the app ran it,
    /// so they report that it may have run, naming the action; every other answer keeps its earlier raw text.
    func testSecondaryActionAnswersThatMayComeAfterTheActionSayItMayHaveRun() throws {
        let action = "AXCloseTab"
        for result in Self.allAXErrors {
            let text = message {
                try checkSecondaryActionResult(result, action: action)
                return true
            }
            switch result {
            case .success:
                XCTAssertNil(text)
            case .failure, .cannotComplete:
                XCTAssertEqual(text, clickMayHaveActedMessage(what: action, result: result), "\(result.rawValue)")
                XCTAssertTrue(text?.contains(action) == true, "\(result.rawValue)")
                XCTAssertTrue(text?.contains("get_app_state") == true, "\(result.rawValue)")
            default:
                XCTAssertEqual(text, "AXUIElementPerformAction failed with \(result.rawValue)")
            }
        }
    }
}
