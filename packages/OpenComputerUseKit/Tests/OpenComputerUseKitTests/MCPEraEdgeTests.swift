import Foundation
import XCTest
@testable import OpenComputerUseKit

/// Swift-only checks of the stdio edge that the shared fixtures cannot express: the relay router's patching inside
/// modern replies, agent-loss and stopped-relay replies, broken downstream replies, byte passthrough of legacy lines,
/// where the kill switch is read from, and the legacy server's own parse-error and notification handling.
///
/// Everything runs through `LocalChannelRouter.run(input:output:forward:)` with in-memory closures unless a test says
/// otherwise, so nothing reads or writes the test process's standard streams.
final class MCPEraEdgeTests: XCTestCase {

    // MARK: - Router patching inside modern replies

    func testModernDiscoverCarriesTheScriptFirstGuideWhenScriptingIsOn() throws {
        let environment = Self.scriptingEnvironment
        let server = StdioMCPServer(service: ComputerUseService(), environment: { environment })
        let router = LocalChannelRouter(environment: environment, makeHandlers: Self.failingHandlers)

        let output = try run(router, [modernLine(id: "s1", method: "server/discover")]) { server.handle(line: $0) }

        let result = try resultObject(try onlyObject(output))
        XCTAssertEqual(result["resultType"] as? String, "complete")
        let instructions = try XCTUnwrap(result["instructions"] as? String, "discover result has no instructions")
        XCTAssertTrue(instructions.contains(scriptFirstInstructionGuide), instructions)
        XCTAssertFalse(instructions.contains(appleScriptAvoidanceInstructionLine), instructions)
    }

    func testModernToolsListIncludesTheLocalToolsWhenScriptingIsOn() throws {
        let environment = Self.scriptingEnvironment
        let server = StdioMCPServer(service: ComputerUseService(), environment: { environment })
        let router = LocalChannelRouter(environment: environment, makeHandlers: Self.failingHandlers)

        let output = try run(router, [modernLine(id: 2, method: "tools/list")]) { server.handle(line: $0) }

        let result = try resultObject(try onlyObject(output))
        let names = Set((result["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String })
        XCTAssertTrue(LocalChannelToolNames.all.isSubset(of: names), "missing local tools in \(names.sorted())")
        XCTAssertEqual(result["resultType"] as? String, "complete")
        XCTAssertEqual((result["ttlMs"] as? NSNumber)?.intValue, 0)
        XCTAssertEqual(result["cacheScope"] as? String, "private")
    }

    // MARK: - Agent loss and stopped relay

    func testAgentLossRepliesAreDecoratedOrPassedThroughOnTheModernPath() throws {
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)
        var forwarded: [String] = []
        var replies: [String] = []
        let agentDown: LocalChannelRouter.Forward = { line in
            forwarded.append(line)
            let reply = AppAgentLossResponse.response(forRequestLine: line, message: AppAgentLossResponse.notDeliveredMessage)
            if let reply { replies.append(reply) }
            return reply
        }

        let callOutput = try run(router, [modernLine(id: 22, method: "tools/call", params: Self.unknownToolCallParams)], forward: agentDown)
        let call = try onlyObject(callOutput)
        XCTAssertEqual((call["id"] as? NSNumber)?.intValue, 22)
        let callResult = try resultObject(call)
        XCTAssertEqual(callResult["resultType"] as? String, "complete")
        XCTAssertEqual(callResult["isError"] as? Bool, true)

        forwarded.removeAll()
        replies.removeAll()
        let discoverOutput = try run(router, [modernLine(id: "d3", method: "server/discover")], forward: agentDown)
        XCTAssertEqual(forwarded.count, 1, "discover must send exactly one line downstream")
        let synthetic = try XCTUnwrap(forwarded.first.flatMap(MCPConformanceJSON.parseObject))
        XCTAssertEqual(synthetic["method"] as? String, "initialize", "discover must be built from a synthetic initialize")
        XCTAssertEqual(discoverOutput, replies, "an agent-loss error must reach the host unchanged")
        let discover = try onlyObject(discoverOutput)
        XCTAssertNil(discover["result"])
        XCTAssertEqual(((discover["error"] as? [String: Any])?["code"] as? NSNumber)?.intValue, -32603)
        XCTAssertEqual(discover["id"] as? String, "d3")
    }

    func testStoppedRelayAnswerToALocalToolIsDecorated() throws {
        let router = LocalChannelRouter(
            environment: Self.scriptingEnvironment,
            makeHandlers: Self.failingHandlers,
            isStopped: { true }
        )
        let params: [String: Any] = ["name": LocalChannelToolNames.runScript, "arguments": ["app": "Finder", "source": "1"]]

        let output = try run(router, [modernLine(id: 23, method: "tools/call", params: params)]) { line in
            XCTFail("a stopped relay must not forward a local tool call: \(line)")
            return nil
        }

        let result = try resultObject(try onlyObject(output))
        XCTAssertEqual(result["resultType"] as? String, "complete")
        XCTAssertEqual(result["isError"] as? Bool, true)
    }

    // MARK: - Broken downstream replies

    func testNilDownstreamReplyToAModernCallBecomesAnInternalError() throws {
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)

        let output = try run(router, [modernLine(id: 21, method: "tools/call", params: Self.unknownToolCallParams)]) { _ in nil }

        try assertInternalError(output, id: 21)
    }

    func testUnparseableDownstreamReplyToModernToolsListBecomesAnInternalError() throws {
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)

        let output = try run(router, [modernLine(id: 24, method: "tools/list")]) { _ in "not json" }

        try assertInternalError(output, id: 24)
    }

    func testModernReplyWithNullErrorBesideAResultIsDecorated() throws {
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)
        let reply = try MCPConformanceJSON.line([
            "jsonrpc": "2.0", "id": 27, "error": NSNull(),
            "result": ["content": [["type": "text", "text": "ok"]], "isError": false],
        ])

        let output = try run(router, [modernLine(id: 27, method: "tools/call", params: Self.unknownToolCallParams)]) { _ in reply }

        let result = try resultObject(try onlyObject(output))
        XCTAssertEqual(result["resultType"] as? String, "complete", "a null error must not let a result through undecorated")
        XCTAssertFalse(try onlyObject(output).keys.contains("error"), "the decorated reply must not carry an error key")
    }

    func testModernResultWithNonObjectMetaBecomesAnInternalError() throws {
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)
        let reply = try MCPConformanceJSON.line([
            "jsonrpc": "2.0", "id": 29,
            "result": ["content": [["type": "text", "text": "ok"]], "isError": false, "_meta": "not an object"],
        ])

        let output = try run(router, [modernLine(id: 29, method: "tools/call", params: Self.unknownToolCallParams)]) { _ in reply }

        try assertInternalError(output, id: 29)
    }

    func testModernResultWithNullMetaIsDecorated() throws {
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)
        let reply = try MCPConformanceJSON.line([
            "jsonrpc": "2.0", "id": 30,
            "result": ["content": [["type": "text", "text": "ok"]], "isError": false, "_meta": NSNull()],
        ])

        let output = try run(router, [modernLine(id: 30, method: "tools/call", params: Self.unknownToolCallParams)]) { _ in reply }

        let result = try resultObject(try onlyObject(output))
        XCTAssertEqual(result["resultType"] as? String, "complete")
        XCTAssertNotNil((result["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"])
    }

    func testDecoratedReplyCarriesTheRequestIdNotTheDownstreamId() throws {
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)
        let reply = try MCPConformanceJSON.line([
            "jsonrpc": "2.0", "id": "downstream-id",
            "result": ["content": [["type": "text", "text": "ok"]], "isError": false],
        ])

        let output = try run(router, [modernLine(id: 31, method: "tools/call", params: Self.unknownToolCallParams)]) { _ in reply }

        let object = try onlyObject(output)
        XCTAssertEqual((object["id"] as? NSNumber)?.intValue, 31, "got \(MCPConformanceJSON.text(object))")
        XCTAssertEqual(try resultObject(object)["resultType"] as? String, "complete")
    }

    func testModernDiscoverWithoutObjectCapabilitiesBecomesAnInternalError() throws {
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)
        // A tool-shaped result, as the legacy server's generic catch produces for a request that throws.
        let output = try run(router, [modernLine(id: 28, method: "server/discover")]) { line in
            let id = MCPConformanceJSON.parseObject(line)?["id"] ?? NSNull()
            return try MCPConformanceJSON.line([
                "jsonrpc": "2.0", "id": id,
                "result": ["content": [["type": "text", "text": "failed"]], "isError": true],
            ])
        }

        try assertInternalError(output, id: 28)
    }

    // MARK: - Legacy lines

    func testLegacyRequestsPassThroughByteForByte() throws {
        let canned = "  raw reply {not json}  "
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)
        let lines = [
            try MCPConformanceJSON.line(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]]),
            try MCPConformanceJSON.line(["jsonrpc": "2.0", "id": 2, "method": "tools/list"]),
            try MCPConformanceJSON.line(["jsonrpc": "2.0", "id": 3, "method": "ping"]),
            try MCPConformanceJSON.line(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": Self.unknownToolCallParams]),
            try MCPConformanceJSON.line([
                "jsonrpc": "2.0", "id": 5, "method": "tools/call",
                "params": Self.unknownToolCallParams.merging(["_meta": ["progressToken": "p1"]] as [String: Any]) { $1 },
            ]),
            try MCPConformanceJSON.line([
                "jsonrpc": "2.0", "id": 6, "method": "tools/list",
                "params": ["_meta": Self.modernMeta(version: "2025-11-25")],
            ]),
            try MCPConformanceJSON.line([
                "jsonrpc": "2.0", "id": 7, "method": "initialize",
                "params": ["protocolVersion": "2025-06-18", "_meta": Self.modernMeta()],
            ]),
        ]
        var forwarded: [String] = []

        let output = try run(router, lines) { line in
            forwarded.append(line)
            return canned
        }

        XCTAssertEqual(output, Array(repeating: canned, count: lines.count))
        XCTAssertEqual(forwarded, lines, "legacy lines must reach the downstream server unchanged")
    }

    func testModernDecoratedRepliesEncodeWithSortedKeysInOneByteForm() throws {
        let server = StdioMCPServer(service: ComputerUseService(), environment: { [:] })
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)
        let toolsListLine = try modernLine(id: 7, method: "tools/list")
        let discoverLine = try modernLine(id: 8, method: "server/discover")

        let lists = try run(router, Array(repeating: toolsListLine, count: 20)) { server.handle(line: $0) }
        let discovers = try run(router, [discoverLine]) { server.handle(line: $0) }

        XCTAssertEqual(lists.count, 20)
        XCTAssertEqual(Set(lists).count, 1, "20 identical tools/list requests produced more than one byte form")
        for reply in lists + discovers {
            let parsed = try XCTUnwrap(MCPConformanceJSON.parseObject(reply), "reply is not a JSON object: \(reply)")
            let sorted = try JSONSerialization.data(withJSONObject: parsed, options: [.withoutEscapingSlashes, .sortedKeys])
            XCTAssertEqual(reply, String(decoding: sorted, as: UTF8.self), "reply keys are not in sorted order")
        }
    }

    // MARK: - Kill switch and discover construction

    func testKillSwitchIsReadFromTheLaunchEnvironmentOnly() throws {
        let server = StdioMCPServer(service: ComputerUseService(), environment: { [:] })
        var meta = Self.modernMeta()
        meta[Self.killSwitchKey] = "1"
        let discover = try MCPConformanceJSON.line([
            "jsonrpc": "2.0", "id": "k1", "method": "server/discover", "params": ["_meta": meta],
        ])

        let modernRouter = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)
        let modernOutput = try run(modernRouter, [discover]) { server.handle(line: $0) }
        let result = try resultObject(try onlyObject(modernOutput))
        XCTAssertEqual(result["resultType"] as? String, "complete", "a request must not be able to turn the modern path off")

        let disabledRouter = LocalChannelRouter(environment: [Self.killSwitchKey: "1"], makeHandlers: Self.failingHandlers)
        var forwarded: [String] = []
        var replies: [String] = []
        let disabledOutput = try run(disabledRouter, [discover]) { line in
            forwarded.append(line)
            let reply = server.handle(line: line)
            if let reply { replies.append(reply) }
            return reply
        }
        XCTAssertEqual(forwarded, [discover], "with the kill switch set the line goes downstream unchanged")
        XCTAssertEqual(disabledOutput, replies)
    }

    func testModernDiscoverSendsOneSyntheticInitializeDownstream() throws {
        let server = StdioMCPServer(service: ComputerUseService(), environment: { [:] })
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)
        var forwarded: [String] = []

        _ = try run(router, [modernLine(id: "d9", method: "server/discover")]) { line in
            forwarded.append(line)
            return server.handle(line: line)
        }

        XCTAssertEqual(forwarded.count, 1, "forwarded: \(forwarded)")
        let synthetic = try XCTUnwrap(forwarded.first.flatMap(MCPConformanceJSON.parseObject), "forwarded line is not JSON")
        XCTAssertEqual(synthetic["method"] as? String, "initialize")
        XCTAssertEqual(synthetic["id"] as? String, "d9")
        XCTAssertEqual((synthetic["params"] as? [String: Any])?["protocolVersion"] as? String, "2025-11-25")
    }

    func testDiscoverServerInfoIsTheEdgeProcessOwn() throws {
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)

        let output = try run(router, [modernLine(id: "d10", method: "server/discover")]) { line in
            let id = MCPConformanceJSON.parseObject(line)?["id"] ?? NSNull()
            return try MCPConformanceJSON.line([
                "jsonrpc": "2.0", "id": id,
                "result": [
                    "protocolVersion": "2025-11-25",
                    "serverInfo": ["name": "open-computer-use", "version": "0.0.0-stale"],
                    "capabilities": ["tools": ["listChanged": false]],
                    "instructions": "stale agent",
                ],
            ])
        }

        let result = try resultObject(try onlyObject(output))
        let serverInfo = (result["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"] as? [String: Any]
        XCTAssertEqual(serverInfo?["version"] as? String, openComputerUseVersion)
        XCTAssertEqual(serverInfo?["name"] as? String, "open-computer-use")
    }

    // MARK: - Legacy server

    func testServerAnswersAMalformedLineWithAParseError() throws {
        let server = StdioMCPServer(service: ComputerUseService(), environment: { [:] })

        let reply = try XCTUnwrap(server.handle(line: "garbage"), "a malformed line must get a reply")

        let object = try XCTUnwrap(MCPConformanceJSON.parseObject(reply), reply)
        XCTAssertTrue(object["id"] is NSNull, reply)
        XCTAssertNil(object["result"], reply)
        XCTAssertEqual(((object["error"] as? [String: Any])?["code"] as? NSNumber)?.intValue, -32700, reply)
    }

    func testServerIgnoresAnIdLessToolCall() throws {
        let server = StdioMCPServer(service: ComputerUseService(), environment: { [:] })
        let line = try MCPConformanceJSON.line(["jsonrpc": "2.0", "method": "tools/call", "params": Self.unknownToolCallParams])

        XCTAssertNil(server.handle(line: line))
    }

    func testAppAgentServerNeverAnswersDiscover() throws {
        // The app agent calls the server directly, without the edge adapter, so an old relay paired with a new agent
        // keeps falling back to the legacy handshake.
        let server = StdioMCPServer(service: ComputerUseService(), environment: { [:] })

        let reply = try XCTUnwrap(server.handle(line: try modernLine(id: 14, method: "server/discover")))

        let object = try XCTUnwrap(MCPConformanceJSON.parseObject(reply), reply)
        XCTAssertNil(object["result"], reply)
        XCTAssertEqual(((object["error"] as? [String: Any])?["code"] as? NSNumber)?.intValue, -32601, reply)
    }

    // MARK: - Relay-local tools

    func testNullIdLocalToolCallRunsNothing() throws {
        let auditDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcp-era-edge-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { _ = try? FileManager.default.removeItem(at: auditDirectory) }
        let built = BuildFlag()
        let router = LocalChannelRouter(
            environment: Self.scriptingEnvironment,
            makeHandlers: {
                built.set()
                return LocalChannelToolHandlers(
                    environment: [:],
                    guard: MacSessionGuard(provider: UnlockedSessionProvider(), policy: .blockWhileLocked),
                    auditLog: ScriptAuditLog(directory: auditDirectory, standardErrorWriter: { _ in })
                )
            }
        )
        let line = try MCPConformanceJSON.line([
            "jsonrpc": "2.0", "id": NSNull(), "method": "tools/call",
            "params": ["name": LocalChannelToolNames.runScript, "arguments": [String: Any]()],
        ])

        let output = try run(router, [line]) { forwardedLine in
            XCTFail("a relay-local tool call must never be forwarded: \(forwardedLine)")
            return nil
        }

        XCTAssertEqual(output, [], "a null-id request is a notification and gets no reply")
        XCTAssertFalse(built.value, "a null-id request must not run a local tool")
    }

    // MARK: - Large results

    func testLargeModernToolResultIsDecoratedQuickly() throws {
        let router = LocalChannelRouter(environment: [:], makeHandlers: Self.failingHandlers)
        let text = String(repeating: "a", count: 6_000_000)
        func reply(id: Int) throws -> String {
            try MCPConformanceJSON.line([
                "jsonrpc": "2.0", "id": id,
                "result": ["content": [["type": "text", "text": text]], "isError": false],
            ])
        }
        let modernReply = try reply(id: 25)
        let legacyReply = try reply(id: 26)
        let modernRequest = try modernLine(id: 25, method: "tools/call", params: Self.unknownToolCallParams)
        let legacyRequest = try MCPConformanceJSON.line([
            "jsonrpc": "2.0", "id": 26, "method": "tools/call", "params": Self.unknownToolCallParams,
        ])
        let clock = ContinuousClock()
        // Only the router's read loop is timed; the framing check and parsing below are test-side work.
        func timedRun(_ request: String, reply: String) throws -> (written: [String], duration: Duration) {
            var remaining = [request][...]
            var written: [String] = []
            let duration = try clock.measure {
                try router.run(input: { remaining.popFirst() }, output: { written.append($0) }, forward: { _ in reply })
            }
            return (written, duration)
        }

        let (modernWritten, modernDuration) = try timedRun(modernRequest, reply: modernReply)
        let (legacyWritten, legacyDuration) = try timedRun(legacyRequest, reply: legacyReply)
        let modernOutput = MCPConformanceJSON.checkFraming(modernWritten, label: "modern")
        let legacyOutput = MCPConformanceJSON.checkFraming(legacyWritten, label: "legacy")

        print(
            "MCP edge timing for a 6 MB tool result: modern \(Self.milliseconds(modernDuration)) ms, "
                + "legacy \(Self.milliseconds(legacyDuration)) ms, "
                + "difference \(Self.milliseconds(modernDuration - legacyDuration)) ms"
        )
        XCTAssertLessThan(modernDuration, .seconds(1), "decorating a 6 MB result took \(modernDuration)")
        XCTAssertEqual(legacyOutput, [legacyReply])
        let result = try resultObject(try onlyObject(modernOutput))
        XCTAssertEqual(result["resultType"] as? String, "complete")
    }

    // MARK: - Helpers

    private static let killSwitchKey = "OPEN_COMPUTER_USE_DISABLE_MODERN_MCP"
    private static let scriptingEnvironment = [LocalChannelPolicy.environmentKey: "1"]

    private static var unknownToolCallParams: [String: Any] {
        ["name": "conformance_unknown_tool", "arguments": [String: Any]()]
    }

    private static func modernMeta(version: Any = "2026-07-28") -> [String: Any] {
        [
            "io.modelcontextprotocol/protocolVersion": version,
            "io.modelcontextprotocol/clientCapabilities": [String: Any](),
        ]
    }

    private static func failingHandlers() -> LocalChannelToolHandlers {
        XCTFail("no local tool may run in this test")
        return LocalChannelToolHandlers(environment: [:])
    }

    private static func milliseconds(_ duration: Duration) -> String {
        let components = duration.components
        let value = Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
        return String(format: "%.1f", value)
    }

    private struct UnlockedSessionProvider: MacSessionStateProvider {
        func currentSnapshot() -> MacSessionSnapshot {
            MacSessionSnapshot(isLocked: false, isUnknown: false, rawKeysSeen: ["CGSSessionScreenIsLocked"])
        }
    }

    private final class BuildFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var built = false

        var value: Bool {
            lock.lock()
            defer { lock.unlock() }
            return built
        }

        func set() {
            lock.lock()
            defer { lock.unlock() }
            built = true
        }
    }

    private func modernLine(id: Any, method: String, params: [String: Any] = [:]) throws -> String {
        var params = params
        params["_meta"] = Self.modernMeta()
        return try MCPConformanceJSON.line(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
    }

    /// Feeds `lines` through the router's read loop and returns the written lines without their newline, after
    /// checking each is exactly one newline-terminated line.
    private func run(
        _ router: LocalChannelRouter,
        _ lines: [String],
        file: StaticString = #filePath,
        line: UInt = #line,
        forward: LocalChannelRouter.Forward
    ) throws -> [String] {
        var remaining = lines[...]
        var written: [String] = []
        try router.run(input: { remaining.popFirst() }, output: { written.append($0) }, forward: forward)
        return MCPConformanceJSON.checkFraming(written, label: "edge", file: file, line: line)
    }

    private func onlyObject(_ output: [String], file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        XCTAssertEqual(output.count, 1, "expected exactly one output line, got \(output)", file: file, line: line)
        let text = try XCTUnwrap(output.first, "no output line", file: file, line: line)
        return try XCTUnwrap(MCPConformanceJSON.parseObject(text), "output is not a JSON object: \(text)", file: file, line: line)
    }

    private func resultObject(_ object: [String: Any], file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        try XCTUnwrap(
            object["result"] as? [String: Any],
            "expected a result, got \(MCPConformanceJSON.text(object))",
            file: file,
            line: line
        )
    }

    private func assertInternalError(_ output: [String], id: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let object = try onlyObject(output, file: file, line: line)
        XCTAssertEqual((object["id"] as? NSNumber)?.intValue, id, file: file, line: line)
        XCTAssertNil(object["result"], "an internal error carries no result", file: file, line: line)
        XCTAssertEqual(
            ((object["error"] as? [String: Any])?["code"] as? NSNumber)?.intValue,
            -32603,
            "got \(MCPConformanceJSON.text(object))",
            file: file,
            line: line
        )
    }
}
