import Foundation
import XCTest
@testable import OpenComputerUseKit

/// An agent launched through a symlinked path must still count as the current agent
/// for a proxy that knows the bundle by its real path, and the reverse.
final class AgentBundlePathMatchTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("agent-bundle-path-match-\(UUID().uuidString)", isDirectory: true)
        let real = root.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(
            at: real.appendingPathComponent("X.app", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: real.appendingPathComponent("Y.app", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("link"),
            withDestinationURL: real
        )
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
        root = nil
        try super.tearDownWithError()
    }

    func testSymlinkedReportedPathMatchesRealExpectedPath() {
        XCTAssertTrue(AgentBundlePathMatch.sameBundle(
            reportedPath: root.path + "/link/X.app",
            expected: URL(fileURLWithPath: root.path + "/real/X.app")
        ))
    }

    func testRealReportedPathMatchesSymlinkedExpectedPath() {
        XCTAssertTrue(AgentBundlePathMatch.sameBundle(
            reportedPath: root.path + "/real/X.app",
            expected: URL(fileURLWithPath: root.path + "/link/X.app")
        ))
    }

    func testDifferentBundlesDoNotMatch() {
        XCTAssertFalse(AgentBundlePathMatch.sameBundle(
            reportedPath: root.path + "/real/X.app",
            expected: URL(fileURLWithPath: root.path + "/real/Y.app")
        ))
    }

    func testDotSegmentsAreStandardized() {
        XCTAssertTrue(AgentBundlePathMatch.sameBundle(
            reportedPath: root.path + "/real/./X.app",
            expected: URL(fileURLWithPath: root.path + "/real/X.app")
        ))
    }
}
