import CoreGraphics
import XCTest
@testable import OpenComputerUseKit

/// A drag that fails after the button went down must still release it, exactly once, at the last point the target
/// received. These tests drive the pure helpers only; no event is posted.
final class MouseReleaseOnFailureTests: XCTestCase {
    private final class StepFailure: Error {}

    func testAFailingBodyReleasesOnceAndRethrowsTheSameError() {
        let failure = StepFailure()
        var releases = 0
        XCTAssertThrowsError(try InputSimulation.withMouseReleaseOnFailure(release: { releases += 1 }) {
            throw failure
        }) { error in
            XCTAssertTrue((error as? StepFailure) === failure)
        }
        XCTAssertEqual(releases, 1)
    }

    func testASucceedingBodyPostsNoExtraRelease() {
        var releases = 0
        var bodyRuns = 0
        InputSimulation.withMouseReleaseOnFailure(release: { releases += 1 }) {
            bodyRuns += 1
        }
        XCTAssertEqual(bodyRuns, 1)
        XCTAssertEqual(releases, 0)
    }

    func testAPressThatFailsOwnsNoRelease() {
        var releases = 0
        var bodyRuns = 0
        func press() throws {
            throw StepFailure()
        }
        XCTAssertThrowsError(try {
            try press()
            InputSimulation.withMouseReleaseOnFailure(release: { releases += 1 }) {
                bodyRuns += 1
            }
        }())
        XCTAssertEqual(releases, 0)
        XCTAssertEqual(bodyRuns, 0)
    }

    func testAFailedStepLeavesTheReleaseAtTheLastDeliveredPoint() {
        let points = (1...5).map { CGPoint(x: CGFloat($0) * 10, y: 0) }
        var delivered: [CGPoint] = []
        var releasePoint = CGPoint.zero
        XCTAssertThrowsError(try InputSimulation.withMouseReleaseOnFailure(release: {
            releasePoint = delivered.last ?? .zero
        }) {
            try InputSimulation.postDragSteps(points, post: { point in
                if point == points[2] {
                    throw StepFailure()
                }
            }, delivered: { delivered.append($0) })
        })
        XCTAssertEqual(delivered, [points[0], points[1]])
        XCTAssertEqual(releasePoint, points[1])
    }

    func testDragStepsDeliverEveryPointInOrder() {
        let points = (1...5).map { CGPoint(x: CGFloat($0) * 10, y: CGFloat($0)) }
        var posted: [CGPoint] = []
        var delivered: [CGPoint] = []
        InputSimulation.postDragSteps(points, post: { posted.append($0) }, delivered: { delivered.append($0) })
        XCTAssertEqual(posted, points)
        XCTAssertEqual(delivered, points)
    }
}
