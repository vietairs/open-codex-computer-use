import Foundation

/// MCP protocol revisions this server speaks, newest first.
///
/// `initialize` answers with the client's requested revision when it is one of the legacy revisions listed here, and
/// with the newest legacy revision otherwise, as MCP's version negotiation asks.
enum MCPProtocolVersion {
    /// The stateless revision, selected per request through `_meta`.
    static let modern = "2026-07-28"
    /// The answer to an `initialize` whose requested revision is missing or not supported.
    static let legacyNewest = "2025-11-25"
    /// Revisions served through the `initialize` handshake.
    static let legacySupported: Set<String> = ["2025-11-25", "2025-06-18", "2025-03-26"]
    /// Every supported revision, newest first: discover's `supportedVersions` and the unsupported-version error's
    /// `data.supported`.
    static let supported = ["2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26"]

    /// Echoes a supported requested legacy revision; anything else (missing, not a string, unknown, or the modern
    /// revision, which `initialize` never selects) gets the newest legacy revision.
    static func negotiateLegacy(requested: Any?) -> String {
        guard let requested = requested as? String, legacySupported.contains(requested) else {
            return legacyNewest
        }
        return requested
    }
}

/// Parses an opt-in launch-environment flag: "1", "true", "yes" or "on", trimmed and case-insensitive. Anything else,
/// including an unset variable, is false.
enum LaunchEnvironmentFlag {
    static func isTruthy(_ raw: String?) -> Bool {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return ["1", "true", "yes", "on"].contains(value)
    }
}
