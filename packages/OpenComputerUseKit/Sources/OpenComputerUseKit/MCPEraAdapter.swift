import Foundation

/// Serves MCP 2026-07-28 ("modern", stateless) requests at the stdio edge; every other line goes downstream unchanged.
///
/// The era is decided per request from `params._meta["io.modelcontextprotocol/protocolVersion"]`, never stored. A line
/// is modern only when that value is "2026-07-28". `initialize`, lines without an id, and lines without a version (or
/// with an empty, null or supported legacy one) reach `downstream` as the original string, and its reply comes back
/// untouched. This type is the only code that knows the modern rules: it answers `server/discover` and it decorates
/// every modern result, so a client is never told the server is modern while some modern reply is undecorated.
///
/// The kill switch is read once, from the launch environment given to `init`. When it is set, no line is parsed.
final class MCPEraAdapter {
    static let disableEnvironmentKey = "OPEN_COMPUTER_USE_DISABLE_MODERN_MCP"

    let isModernEnabled: Bool

    private let serverInfo: [String: Any]
    private let serverVersion: String

    private enum MetaKey {
        static let protocolVersion = "io.modelcontextprotocol/protocolVersion"
        static let clientCapabilities = "io.modelcontextprotocol/clientCapabilities"
        static let serverInfo = "io.modelcontextprotocol/serverInfo"
        static let subscriptionId = "io.modelcontextprotocol/subscriptionId"
    }

    /// Written when even a generic internal-error reply cannot be encoded.
    private static let fallbackInternalError = #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Internal error"}}"#

    /// `environment` is the edge process's launch environment; it is read once, here.
    init(
        environment: [String: String],
        serverName: String = "open-computer-use",
        serverVersion: String = openComputerUseVersion
    ) {
        self.isModernEnabled = !LaunchEnvironmentFlag.isTruthy(environment[Self.disableEnvironmentKey])
        self.serverInfo = ["name": serverName, "version": serverVersion]
        self.serverVersion = serverVersion
    }

    /// Output lines without trailing newlines: empty for no output, two only for `subscriptions/listen`.
    /// Never throws on its own; errors thrown by `downstream` propagate unchanged.
    func handle(line: String, downstream: (String) throws -> String?) rethrows -> [String] {
        guard isModernEnabled, let request = ModernRequest(line: line) else {
            return try passThrough(line, downstream: downstream)
        }
        let id = request.id

        switch request.version {
        case .legacy:
            return try passThrough(line, downstream: downstream)
        case .notAString:
            return [errorLine(id: id, code: -32602, message: "Invalid params: _meta \"\(MetaKey.protocolVersion)\" must be a string")]
        case let .unsupported(requested):
            return [errorLine(
                id: id,
                code: -32022,
                message: "Unsupported protocol version",
                data: ["supported": MCPProtocolVersion.supported, "requested": requested]
            )]
        case .modern:
            break
        }

        guard request.meta[MetaKey.clientCapabilities] is [String: Any] else {
            return [errorLine(
                id: id,
                code: -32602,
                message: "Invalid params: _meta \"\(MetaKey.clientCapabilities)\" must be an object"
            )]
        }

        switch request.method {
        case "server/discover":
            return [try discover(id: id, downstream: downstream)]
        case "tools/list":
            if request.params["cursor"] is String {
                // This server never issues a cursor, so any cursor the client sends is one it cannot honour.
                return [errorLine(id: id, code: -32602, message: "Invalid params: unknown cursor")]
            }
            return [decorate(try downstream(line), id: id, method: request.method, cacheable: true)]
        case "tools/call":
            return [decorate(try downstream(line), id: id, method: request.method, cacheable: false)]
        case "subscriptions/listen":
            return listen(id: id)
        default:
            return [errorLine(id: id, code: -32601, message: "Method not found: \(request.method)")]
        }
    }

    // MARK: - Request classification

    /// A line that may be served under the modern rules: a JSON object with a non-null id, a string method other than
    /// `initialize`, and a protocol version in `params._meta`. Every other line is legacy and has no value here.
    private struct ModernRequest {
        enum Version {
            case legacy
            case notAString
            case unsupported(String)
            case modern
        }

        let id: Any
        let method: String
        let params: [String: Any]
        let meta: [String: Any]
        let version: Version

        init?(line: String) {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let id = object["id"], !(id is NSNull),
                  let method = object["method"] as? String,
                  method != "initialize",
                  let params = object["params"] as? [String: Any],
                  let meta = params["_meta"] as? [String: Any],
                  let rawVersion = meta[MetaKey.protocolVersion], !(rawVersion is NSNull)
            else { return nil }

            self.id = id
            self.method = method
            self.params = params
            self.meta = meta
            if let version = rawVersion as? String {
                if version.isEmpty || MCPProtocolVersion.legacySupported.contains(version) {
                    self.version = .legacy
                } else if version == MCPProtocolVersion.modern {
                    self.version = .modern
                } else {
                    self.version = .unsupported(version)
                }
            } else {
                self.version = .notAString
            }
        }
    }

    // MARK: - Methods

    /// Builds the discover result from a legacy `initialize` sent downstream, so whatever the downstream path adds to
    /// `initialize` (the relay's instruction patch) also reaches discover. A downstream error is passed up unchanged:
    /// it is not a modern error, so a dual-era client falls back to `initialize`.
    private func discover(id: Any, downstream: (String) throws -> String?) rethrows -> String {
        let initialize: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "method": "initialize",
            "params": [
                "protocolVersion": MCPProtocolVersion.legacyNewest,
                "capabilities": [String: Any](),
                "clientInfo": ["name": "open-computer-use-era-adapter", "version": serverVersion],
            ],
        ]
        guard let initializeLine = Self.encode(initialize) else {
            return internalError(id: id, method: "server/discover", reason: "the discover request could not be encoded")
        }
        let reply = try downstream(initializeLine)

        switch Self.classify(reply) {
        case let .failed(reason):
            return internalError(id: id, method: "server/discover", reason: reason)
        case let .error(original):
            return original
        case let .result(_, initializeResult):
            guard let capabilities = initializeResult["capabilities"] as? [String: Any] else {
                return internalError(id: id, method: "server/discover", reason: "the server reported no capabilities")
            }
            var result: [String: Any] = [
                "resultType": "complete",
                "supportedVersions": MCPProtocolVersion.supported,
                "capabilities": capabilities,
                "_meta": [MetaKey.serverInfo: serverInfo],
                "ttlMs": 0,
                "cacheScope": "private",
            ]
            if let instructions = initializeResult["instructions"] as? String {
                result["instructions"] = instructions
            }
            return Self.encode(["jsonrpc": "2.0", "id": id, "result": result])
                ?? internalError(id: id, method: "server/discover", reason: "the reply could not be encoded")
        }
    }

    /// The server agrees to no notification type, so the stream is acknowledged and completed at once.
    private func listen(id: Any) -> [String] {
        let acknowledgement: [String: Any] = [
            "jsonrpc": "2.0",
            "method": "notifications/subscriptions/acknowledged",
            "params": [
                "_meta": [MetaKey.subscriptionId: id],
                "notifications": [String: Any](),
            ],
        ]
        let completion: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "result": [
                "resultType": "complete",
                "_meta": [MetaKey.subscriptionId: id, MetaKey.serverInfo: serverInfo],
            ],
        ]
        guard let acknowledgementLine = Self.encode(acknowledgement), let completionLine = Self.encode(completion) else {
            return [internalError(id: id, method: "subscriptions/listen", reason: "the reply could not be encoded")]
        }
        return [acknowledgementLine, completionLine]
    }

    // MARK: - Replies

    private enum DownstreamReply {
        /// A JSON-RPC error reply, passed to the client unchanged as the original string.
        case error(String)
        /// A reply whose `result` is an object.
        case result(reply: [String: Any], result: [String: Any])
        /// Anything that is neither; the reason says what was wrong.
        case failed(String)
    }

    private static func classify(_ reply: String?) -> DownstreamReply {
        guard let reply else { return .failed("the server returned no reply") }
        guard let object = (try? JSONSerialization.jsonObject(with: Data(reply.utf8))) as? [String: Any] else {
            return .failed("the server returned an unreadable reply")
        }
        if object["error"] is [String: Any] {
            return .error(reply)
        }
        guard let result = object["result"] as? [String: Any] else {
            return .failed("the server returned a reply without a result")
        }
        return .result(reply: object, result: result)
    }

    /// Adds `resultType` and this server's identity to a modern result, plus the caching hints on list results. An
    /// error reply passes through unchanged; anything that cannot be decorated becomes an internal error, so no modern
    /// result ever reaches the client without `resultType`.
    private func decorate(_ reply: String?, id: Any, method: String, cacheable: Bool) -> String {
        switch Self.classify(reply) {
        case let .failed(reason):
            return internalError(id: id, method: method, reason: reason)
        case let .error(original):
            return original
        case .result(var object, var result):
            var meta: [String: Any] = [:]
            if let existing = result["_meta"], !(existing is NSNull) {
                // A non-object `_meta` cannot be merged with this server's identity without losing data.
                guard let existingMeta = existing as? [String: Any] else {
                    return internalError(id: id, method: method, reason: "the server returned a result with a malformed _meta")
                }
                meta = existingMeta
            }
            result["resultType"] = "complete"
            meta[MetaKey.serverInfo] = serverInfo
            result["_meta"] = meta
            if cacheable {
                result["ttlMs"] = 0
                result["cacheScope"] = "private"
            }
            object["result"] = result
            // The reply answers the client's request, whatever id the downstream server echoed.
            object["id"] = id
            // A reply carries either a result or an error; a null or malformed `error` beside a result is dropped.
            object.removeValue(forKey: "error")
            return Self.encode(object) ?? internalError(id: id, method: method, reason: "the reply could not be encoded")
        }
    }

    private func internalError(id: Any, method: String, reason: String) -> String {
        var message = "Internal error: \(reason)."
        if method == "tools/call" {
            message += " The tool call may have run; check with get_app_state before retrying."
        }
        return errorLine(id: id, code: -32603, message: message)
    }

    private func errorLine(id: Any, code: Int, message: String, data: [String: Any]? = nil) -> String {
        var error: [String: Any] = ["code": code, "message": message]
        if let data {
            error["data"] = data
        }
        return Self.encode(["jsonrpc": "2.0", "id": id, "error": error]) ?? Self.fallbackInternalError
    }

    private func passThrough(_ line: String, downstream: (String) throws -> String?) rethrows -> [String] {
        guard let reply = try downstream(line) else { return [] }
        return [reply]
    }

    /// Encodes without escaping slashes and with sorted keys, so identical results give identical bytes. Nil when the object is not valid JSON.
    private static func encode(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes, .sortedKeys])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
