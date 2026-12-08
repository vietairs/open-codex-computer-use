import Foundation

/// Hosts cut server instructions at 2048 characters (Claude Code did until 2.1.296, which raised its default to 4096),
/// and the relay may swap the AppleScript line for the longer script-first guide, so this text keeps headroom below the
/// lower limit. The advisory tool's cascade guide lives in that tool's own description instead. The newest tools lead
/// so their guidance is read first. Tool behavior already in a tool's own description is not repeated here.
let baseComputerUseServerInstructions = """
Use `perform_actions` for any short sequence you can fully specify; put externally visible steps such as Send in their own call, after you confirm them.
To act on one control without reading the whole tree, call `find_elements` with a role, label or identifier; its indices work in actions and `perform_actions` until the next refresh.
The available tools are list_apps, get_app_state, find_elements, click, perform_secondary_action, scroll, drag, type_text, press_key, set_value, and perform_actions. If any are missing, surface them with tool_search, and load `perform_actions` together with `get_app_state`.

Call `get_app_state` at the start of each assistant turn that uses Computer Use; verify actions from their results, and do not call `get_app_state` after every action.
Results are text-only unless you pass `include_screenshot: true`; take x/y only from the latest screenshot, and prefer `element_index`.
Prefer an app's own plugin or skill when it can do the task.
Work in the background: never disrupt the user or overwrite the clipboard unless asked.
\(appleScriptAvoidanceInstructionLine)
Ask the user before destructive or externally visible actions such as sending, deleting, or purchasing, and when the request is unclear.
"""

/// The base instructions under their original name, for existing callers that compare against the unmodified text.
let computerUseServerInstructions = baseComputerUseServerInstructions

/// The same base instructions for every host: the advisory tool's guidance travels in its own description, so the
/// per-call environment no longer changes this text.
func computerUseServerInstructions(environment _: [String: String]) -> String {
    baseComputerUseServerInstructions
}

public final class StdioMCPServer {
    private let dispatcher: ComputerUseToolDispatcher
    private let service: ComputerUseService
    /// Read per request: in the app agent each MCP line runs under the calling host's environment overrides.
    private let environment: @Sendable () -> [String: String]

    public init(
        service: ComputerUseService = ComputerUseService(),
        environment: @escaping @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }
    ) {
        self.environment = environment
        self.service = service
        self.dispatcher = ComputerUseToolDispatcher(service: service, environment: environment)
    }

    /// Serves standard input to standard output through `LocalChannelRouter`, the same path the `mcp` command takes,
    /// so the opt-in local script tools behave the same for embedders as for the CLI.
    ///
    /// The router reads the local-channel flag from this process's own environment, not from the `environment`
    /// closure given to `init`. That is deliberate: the flag is a security opt-in, and injected state (a test double,
    /// or a host's per-call overrides) must not be able to turn the local script tools on.
    public func run() throws {
        defer { endSession() }
        try LocalChannelRouter().run { self.handle(line: $0) }
    }

    /// Ends this host's session: releases the window pins this server's snapshots took. Pins other sessions of a
    /// shared app agent hold stay in place, and so does the visual cursor, which is process-wide and may belong to
    /// another live session; it is reset at turn end and goes away with the process. The app runtimes call this when
    /// the host's connection or standard input closes. Safe to call more than once.
    public func endSession() {
        service.releaseBackgroundWindowState()
    }

    /// True when `line` is a request whose whole configuration comes from the environment dictionary passed to
    /// `handle(line:environment:)`: today only `tools/call` for `decide_next_action`. Such a request blocks on the
    /// model for seconds, so the app agent runs it without taking its process-wide environment-override lock.
    public static func readsOnlyCallEnvironment(line: String) -> Bool {
        guard let payload = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              payload["method"] as? String == "tools/call",
              let params = payload["params"] as? [String: Any]
        else { return false }
        return params["name"] as? String == ToolDefinitions.decideNextAction.name
    }

    /// True when `line` is a `tools/call` for a tool that may take a screenshot, so the proxy attaches the caller's
    /// screenshot settings to it. Other requests never read them.
    public static func mayCaptureScreenshot(line: String) -> Bool {
        guard let payload = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              payload["method"] as? String == "tools/call",
              let params = payload["params"] as? [String: Any],
              let name = params["name"] as? String
        else { return false }
        return toolMayCaptureScreenshot(named: name)
    }

    /// Every tool except the listing and the advisory one reads app state, and so may take a screenshot.
    static func toolMayCaptureScreenshot(named name: String) -> Bool {
        name != ToolDefinitions.decideNextAction.name && name != "list_apps"
    }

    /// `environment`, when given, is the calling host's per-call environment: it decides whether the advisory tool is
    /// listed (with its cascade guide in the description) and where `decide_next_action` sends its request. When
    /// nil, the injected environment closure is read instead.
    public func handle(line: String, environment callEnvironment: [String: String]? = nil) -> String? {
        let environment = { callEnvironment ?? self.environment() }
        // A line that is not a JSON object gets one parse error, before the id is looked at: it has no usable id.
        let payload: [String: Any]
        do {
            guard let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                return parseErrorResponse()
            }
            payload = object
        } catch {
            return parseErrorResponse()
        }

        let method = payload["method"] as? String
        // A message without an id, or with a null one, is a notification: it never gets a reply, and an id-less
        // request (a `tools/call` included) runs nothing. Turn-end cleanup is the one notification with an effect.
        guard let id = payload["id"], !(id is NSNull) else {
            if method == "notifications/turn-ended" {
                endTurn()
            }
            return nil
        }
        let params = payload["params"] as? [String: Any] ?? [:]

        do {
            switch method {
            case "initialize":
                return try encodeJSONRPCResult(
                    id: id,
                    result: [
                        "protocolVersion": MCPProtocolVersion.negotiateLegacy(requested: params["protocolVersion"]),
                        "serverInfo": [
                            "name": "open-computer-use",
                            "version": openComputerUseVersion,
                        ],
                        "capabilities": [
                            "tools": [
                                "listChanged": false,
                            ],
                        ],
                        "instructions": computerUseServerInstructions(environment: environment()),
                    ]
                )
            case "notifications/initialized":
                return nil
            case "notifications/turn-ended":
                endTurn()
                return nil
            case "ping":
                return try encodeJSONRPCResult(id: id, result: [:])
            case "tools/list":
                return try encodeJSONRPCResult(
                    id: id,
                    result: [
                        "tools": ToolDefinitions.listed(environment: environment()).map(\.asDictionary),
                    ]
                )
            case "tools/call":
                let name = params["name"] as? String ?? ""
                let arguments = params["arguments"] as? [String: Any] ?? [:]
                let result = try dispatcher.callTool(name: name, arguments: arguments, environment: callEnvironment)
                return try encodeJSONRPCResult(
                    id: id,
                    result: result.asDictionary
                )
            default:
                if method == nil {
                    return nil
                }

                return try encodeJSONRPCError(id: id, code: -32601, message: "Method not found: \(method ?? "")")
            }
        } catch let error as ComputerUseError {
            let result = ToolCallResult.text(error.errorDescription ?? String(describing: error), isError: error.toolResultIsError)
            return try? encodeJSONRPCResult(id: id, result: result.asDictionary)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            return try? encodeJSONRPCResult(
                id: id,
                result: [
                    "content": [
                        [
                            "type": "text",
                            "text": message,
                        ],
                    ],
                    "isError": true,
                ]
            )
        }
    }

    /// Resets the visual cursor and records the turn end for the control-activity indicator.
    private func endTurn() {
        VisualCursorSupport.performOnMain {
            SoftwareCursorOverlay.reset()
        }
        Task { @MainActor in
            ControlActivityStore.shared.markTurnEnded(connectionID: nil)
        }
    }

    private func parseErrorResponse() -> String? {
        try? encodeJSONRPCError(id: nil, code: -32700, message: "Invalid JSON-RPC payload")
    }

    private func encodeJSONRPCResult(id: Any?, result: [String: Any]) throws -> String {
        try encode([
            "jsonrpc": "2.0",
            "id": id ?? NSNull(),
            "result": result,
        ])
    }

    private func encodeJSONRPCError(id: Any?, code: Int, message: String) throws -> String {
        try encode([
            "jsonrpc": "2.0",
            "id": id ?? NSNull(),
            "error": [
                "code": code,
                "message": message,
            ],
        ])
    }

    private func encode(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        guard let text = String(data: data, encoding: .utf8) else {
            throw ComputerUseError.message("Failed to encode JSON-RPC response.")
        }

        return text
    }
}
