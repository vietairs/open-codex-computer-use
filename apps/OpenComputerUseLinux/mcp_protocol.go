package main

// This file is shared byte-for-byte between the Linux and Windows modules (scripts/ci.sh checks it with cmp), so it
// must not reference any app symbol. It holds the MCP protocol constants, the legacy negotiation helpers and the
// stdio line reader.

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"strings"
)

const (
	// mcpModernProtocolVersion is the stateless MCP revision served per request.
	mcpModernProtocolVersion = "2026-07-28"
	// mcpLegacyNewestProtocolVersion answers an initialize whose requested version is not supported.
	mcpLegacyNewestProtocolVersion = "2025-11-25"
	// mcpDisableModernEnvKey turns the modern path off when truthy in the server's launch environment.
	mcpDisableModernEnvKey = "OPEN_COMPUTER_USE_DISABLE_MODERN_MCP"
)

// mcpSupportedProtocolVersions lists every supported version, newest first. It is both server/discover's
// supportedVersions and the data.supported of an unsupported-version error.
var mcpSupportedProtocolVersions = []string{"2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26"}

// envFlagIsTruthy accepts "1", "true", "yes" and "on", trimmed and case-insensitive, the same values the
// OPEN_COMPUTER_USE_ENABLE_SCRIPTING flag accepts.
func envFlagIsTruthy(value string) bool {
	switch strings.ToLower(strings.TrimSpace(value)) {
	case "1", "true", "yes", "on":
		return true
	default:
		return false
	}
}

// isLegacyProtocolVersion reports whether version is a supported legacy (initialize-based) revision.
func isLegacyProtocolVersion(version string) bool {
	switch version {
	case "2025-11-25", "2025-06-18", "2025-03-26":
		return true
	default:
		return false
	}
}

// negotiateLegacyProtocolVersion echoes the version an initialize request asks for when it is a supported legacy
// version, and otherwise answers the newest legacy version.
func negotiateLegacyProtocolVersion(params map[string]any) string {
	if requested, ok := params["protocolVersion"].(string); ok && isLegacyProtocolVersion(requested) {
		return requested
	}
	return mcpLegacyNewestProtocolVersion
}

// mcpRequestExpectsReply is false when "id" is absent or JSON null: such a message is a notification and gets no
// reply. Any other id, including 0 and "", expects one.
func mcpRequestExpectsReply(request map[string]any) bool {
	id, ok := request["id"]
	return ok && id != nil
}

// mcpErrorResponse builds a JSON-RPC error reply. "data" is omitted when nil, so a reply without data keeps the
// bytes the servers have always written.
func mcpErrorResponse(id any, code int, message string, data any) map[string]any {
	errorObject := map[string]any{"code": code, "message": message}
	if data != nil {
		errorObject["data"] = data
	}
	return map[string]any{"jsonrpc": "2.0", "id": id, "error": errorObject}
}

// serveMCPLines reads one JSON-RPC message per line from stdin and writes every map handle returns as one line on
// stdout. Blank lines are skipped and a trailing "\r" is ignored. A line that is not exactly one JSON object gets
// one -32700 reply and reading continues. A final line without "\n" is still served. Numbers decode as float64.
func serveMCPLines(stdin io.Reader, stdout io.Writer, handle func(map[string]any) []map[string]any) error {
	reader := bufio.NewReader(stdin)
	encoder := json.NewEncoder(stdout)
	for {
		line, readErr := reader.ReadBytes('\n')
		if readErr != nil && !errors.Is(readErr, io.EOF) {
			return readErr
		}
		if trimmed := bytes.TrimSpace(line); len(trimmed) > 0 {
			replies := []map[string]any{mcpErrorResponse(nil, -32700, "Invalid JSON-RPC payload", nil)}
			if request, ok := decodeMCPLine(trimmed); ok {
				replies = handle(request)
			}
			for _, reply := range replies {
				if err := encoder.Encode(reply); err != nil {
					return err
				}
			}
		}
		if readErr != nil {
			return nil
		}
	}
}

// decodeMCPLine decodes a line that must hold exactly one JSON object and nothing else.
func decodeMCPLine(line []byte) (map[string]any, bool) {
	decoder := json.NewDecoder(bytes.NewReader(line))
	var request map[string]any
	if err := decoder.Decode(&request); err != nil || request == nil {
		return nil, false
	}
	if _, err := decoder.Token(); !errors.Is(err, io.EOF) {
		return nil, false
	}
	return request, true
}
