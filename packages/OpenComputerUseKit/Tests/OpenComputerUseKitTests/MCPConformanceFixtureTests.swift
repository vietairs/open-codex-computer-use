import CoreFoundation
import Foundation
import XCTest
@testable import OpenComputerUseKit

/// Runs the language-neutral MCP fixtures in `tests/mcp-conformance` (format: that directory's README) through the
/// loop the `mcp` command serves stdio with: `LocalChannelRouter.run(input:output:forward:)` in front of
/// `StdioMCPServer.handle(line:)`. The Go servers run the same files, so a behaviour change on one platform shows up as
/// a fixture failure on the others.
///
/// Every case builds its own router and server with the fixture's environment only, so the developer's shell cannot
/// change the result. Nothing here reads or writes the test process's standard streams. The class is main-actor
/// isolated because `XCTContext.runActivity`, which groups each case's failures under its name, is.
@MainActor
final class MCPConformanceFixtureTests: XCTestCase {

    func testLegacyFixtures() throws {
        try runFixtureFile("legacy.json")
    }

    func testNotificationFixtures() throws {
        try runFixtureFile("notifications.json")
    }

    func testFramingFixtures() throws {
        try runFixtureFile("framing.json")
    }

    func testModernFixtures() throws {
        try runFixtureFile("modern.json")
    }

    func testKillSwitchFixtures() throws {
        try runFixtureFile("kill-switch.json")
    }

    // MARK: - Runner

    /// Five levels up from this file is the repository root:
    /// file → OpenComputerUseKitTests → Tests → OpenComputerUseKit → packages → root.
    static let fixtureDirectory: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 {
            url.deleteLastPathComponent()
        }
        return url.appendingPathComponent("tests/mcp-conformance", isDirectory: true)
    }()

    private func runFixtureFile(_ fileName: String) throws {
        let directory = Self.fixtureDirectory
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            XCTFail("MCP conformance fixture directory is missing: \(directory.path)")
            return
        }
        let url = directory.appendingPathComponent(fileName)
        let data = try Data(contentsOf: url)
        let root = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: data) as? [String: Any],
            "\(url.path) is not a JSON object"
        )
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]], "\(url.path) has no \"cases\" array")
        XCTAssertFalse(cases.isEmpty, "\(url.path) has no cases")

        var ranCases = 0
        for fixtureCase in cases {
            let name = try XCTUnwrap(fixtureCase["name"] as? String, "a case in \(fileName) has no name")
            let platforms = fixtureCase["platforms"] as? [String] ?? ["swift", "go"]
            guard platforms.contains("swift") else { continue }
            ranCases += 1
            try XCTContext.runActivity(named: name) { _ in
                try runCase(fixtureCase, name: name)
            }
        }
        XCTAssertGreaterThan(ranCases, 0, "\(fileName) has no case for the swift runner")
    }

    private func runCase(_ fixtureCase: [String: Any], name: String) throws {
        var environment: [String: String] = [:]
        if let raw = fixtureCase["environment"] {
            let values = try XCTUnwrap(raw as? [String: Any], "[\(name)] environment must be an object")
            for (key, value) in values {
                environment[key] = try XCTUnwrap(value as? String, "[\(name)] environment value for \(key) must be a string")
            }
        }
        let steps = try XCTUnwrap(fixtureCase["steps"] as? [[String: Any]], "[\(name)] has no steps")
        XCTAssertFalse(steps.isEmpty, "[\(name)] has no steps")

        let serverEnvironment = environment
        let router = LocalChannelRouter(
            environment: environment,
            makeHandlers: {
                XCTFail("[\(name)] no local tool runs in shared fixtures")
                return LocalChannelToolHandlers(environment: [:])
            }
        )
        let server = StdioMCPServer(service: ComputerUseService(), environment: { serverEnvironment })

        for (index, step) in steps.enumerated() {
            let label = "[\(name) step \(index + 1)]"
            let input = try MCPConformanceJSON.stepInput(step, label: label)
            let expectations = try XCTUnwrap(step["expect"] as? [[String: Any]], "\(label) has no expect array")

            var lines = MCPConformanceJSON.splitLines(input)[...]
            var written: [String] = []
            var downstreamReplies: [String] = []
            try router.run(
                input: { lines.popFirst() },
                output: { written.append($0) },
                forward: { line in
                    let reply = server.handle(line: line)
                    if let reply { downstreamReplies.append(reply) }
                    return reply
                }
            )

            let outputLines = MCPConformanceJSON.checkFraming(written, label: label)
            MCPConformanceJSON.assertExpectations(
                expectations,
                outputLines: outputLines,
                downstreamReplies: downstreamReplies,
                label: label
            )
        }
    }
}

/// JSON helpers shared by the MCP fixture runner and the Swift-only edge tests. Values are what `JSONSerialization`
/// produces: dictionaries, arrays, strings, `NSNumber` (booleans are the `CFBoolean` singletons) and `NSNull`.
enum MCPConformanceJSON {

    /// The input bytes of one fixture step: `send` serialized on one line plus `\n`, or `raw` as written.
    static func stepInput(_ step: [String: Any], label: String) throws -> String {
        switch (step["send"], step["raw"]) {
        case let (send?, nil):
            guard send is [String: Any] || send is [Any] else {
                throw FixtureError("\(label) send must be a JSON object or array")
            }
            return try line(send) + "\n"
        case let (nil, raw?):
            guard let raw = raw as? String else {
                throw FixtureError("\(label) raw must be a string")
            }
            return raw
        default:
            throw FixtureError("\(label) needs exactly one of send or raw")
        }
    }

    /// Splits like `readLine(strippingNewline: true)` does: on `\n`, without the empty tail after a final `\n`, with
    /// one trailing `\r` removed from each line.
    static func splitLines(_ input: String) -> [String] {
        var parts = input.components(separatedBy: "\n")
        if parts.last == "" {
            parts.removeLast()
        }
        return parts.map { part in
            part.utf8.last == UInt8(ascii: "\r") ? String(decoding: part.utf8.dropLast(), as: UTF8.self) : part
        }
    }

    /// Checks that every written chunk is one line ending in exactly one `\n` with no other line break [SE §7], and
    /// returns the lines without it.
    static func checkFraming(
        _ written: [String],
        label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> [String] {
        written.map { chunk in
            let bytes = Array(chunk.utf8)
            let newlines = bytes.filter { $0 == UInt8(ascii: "\n") }.count
            XCTAssertEqual(bytes.last, UInt8(ascii: "\n"), "\(label) output does not end in a newline: \(chunk)", file: file, line: line)
            XCTAssertEqual(newlines, 1, "\(label) output holds an embedded newline: \(chunk)", file: file, line: line)
            XCTAssertFalse(bytes.contains(UInt8(ascii: "\r")), "\(label) output holds a carriage return: \(chunk)", file: file, line: line)
            return bytes.last == UInt8(ascii: "\n") ? String(decoding: bytes.dropLast(), as: UTF8.self) : chunk
        }
    }

    static func assertExpectations(
        _ expectations: [[String: Any]],
        outputLines: [String],
        downstreamReplies: [String],
        label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard outputLines.count == expectations.count else {
            XCTFail(
                "\(label) expected \(expectations.count) output line(s), got \(outputLines.count): \(outputLines)",
                file: file,
                line: line
            )
            return
        }
        for (index, (expectation, text)) in zip(expectations, outputLines).enumerated() {
            let lineLabel = "\(label) line \(index + 1)"
            guard let object = parseObject(text) else {
                XCTFail("\(lineLabel) is not a JSON object: \(text)", file: file, line: line)
                continue
            }
            for failure in failures(of: expectation, object: object) {
                XCTFail("\(lineLabel) \(failure); line: \(text)", file: file, line: line)
            }
            if expectation["passthrough"] as? Bool == true {
                if index < downstreamReplies.count {
                    XCTAssertEqual(
                        text,
                        downstreamReplies[index],
                        "\(lineLabel) is not the downstream reply byte for byte",
                        file: file,
                        line: line
                    )
                } else {
                    XCTFail("\(lineLabel) expects passthrough but the downstream server gave no reply", file: file, line: line)
                }
            }
        }
    }

    /// Every way `object` breaks `expectation`'s `match`, `equals`, `present` and `absent` rules.
    static func failures(of expectation: [String: Any], object: [String: Any]) -> [String] {
        var failures: [String] = []
        if let expected = expectation["match"], !isSubset(expected, of: object) {
            failures.append("does not match \(text(expected))")
        }
        for rule in expectation["equals"] as? [[String: Any]] ?? [] {
            let path = rule["path"] as? [String] ?? []
            let expected = rule["value"] ?? NSNull()
            let (found, actual) = value(at: path, in: object)
            if !found || !isEqual(expected, actual as Any) {
                failures.append("value at \(path) is \(found ? text(actual as Any) : "missing"), expected exactly \(text(expected))")
            }
        }
        for path in expectation["present"] as? [[String]] ?? [] where !value(at: path, in: object).found {
            failures.append("lacks \(path)")
        }
        for path in expectation["absent"] as? [[String]] ?? [] where value(at: path, in: object).found {
            failures.append("has \(path), which must be absent")
        }
        return failures
    }

    static func parseObject(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    static func line(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    /// Follows object keys; a key whose value is JSON `null` counts as found.
    static func value(at path: [String], in object: Any) -> (found: Bool, value: Any?) {
        var current: Any = object
        for key in path {
            guard let dictionary = current as? [String: Any], let next = dictionary[key] else {
                return (false, nil)
            }
            current = next
        }
        return (true, current)
    }

    /// Objects match as a subset (every expected key exists and matches recursively); everything else must be equal.
    static func isSubset(_ expected: Any, of actual: Any?) -> Bool {
        guard let expectedObject = expected as? [String: Any] else {
            return isEqual(expected, actual)
        }
        guard let actualObject = actual as? [String: Any] else { return false }
        return expectedObject.allSatisfy { key, value in
            guard let actualValue = actualObject[key] else { return false }
            return isSubset(value, of: actualValue)
        }
    }

    /// Exact JSON equality. Numbers compare by value; a boolean never equals a number.
    static func isEqual(_ lhs: Any, _ rhs: Any?) -> Bool {
        guard let rhs else { return false }
        switch (lhs, rhs) {
        case (is NSNull, is NSNull):
            return true
        case let (left as String, right as String):
            return left == right
        case let (left as NSNumber, right as NSNumber):
            let leftIsBool = isBoolean(left)
            guard leftIsBool == isBoolean(right) else { return false }
            return leftIsBool ? left.boolValue == right.boolValue : left.compare(right) == .orderedSame
        case let (left as [Any], right as [Any]):
            return left.count == right.count && zip(left, right).allSatisfy { isEqual($0, $1) }
        case let (left as [String: Any], right as [String: Any]):
            return Set(left.keys) == Set(right.keys) && left.allSatisfy { key, value in isEqual(value, right[key]) }
        default:
            return false
        }
    }

    static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    static func text(_ value: Any) -> String {
        if let data = try? JSONSerialization.data(
            withJSONObject: value,
            options: [.withoutEscapingSlashes, .fragmentsAllowed, .sortedKeys]
        ) {
            return String(decoding: data, as: UTF8.self)
        }
        return String(describing: value)
    }

    struct FixtureError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
