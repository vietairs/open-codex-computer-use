package main

// This file is shared byte-for-byte between the Linux and Windows modules (scripts/ci.sh checks it with cmp), so it
// must not reference any app symbol. It holds the MCP era adapter: the only code that knows the stateless 2026-07-28
// rules. It sits between the stdio line reader and the legacy request handler and decides the era per request from
// params._meta. Legacy requests reach the handler unchanged; modern requests are validated here, forwarded when the
// handler can serve them, and every modern result is decorated before it leaves. Because server/discover is answered
// only here, a client is never told the modern path works unless this layer also decorates the replies.

import (
	"bytes"
	"encoding/json"
)

const (
	mcpMetaProtocolVersionKey    = "io.modelcontextprotocol/protocolVersion"
	mcpMetaClientCapabilitiesKey = "io.modelcontextprotocol/clientCapabilities"
	mcpMetaServerInfoKey         = "io.modelcontextprotocol/serverInfo"
	mcpMetaSubscriptionIDKey     = "io.modelcontextprotocol/subscriptionId"
	mcpEraAdapterClientName      = "open-computer-use-era-adapter"
)

// mcpEraAdapter serves MCP 2026-07-28 requests in front of a legacy (initialize-based) request handler.
type mcpEraAdapter struct {
	modernEnabled bool
	serverName    string
	serverVersion string
}

// newMCPEraAdapter reads the kill switch once, through getenv (os.Getenv in production). The adapter never reads the
// environment again, so a request cannot turn the modern path on or off.
func newMCPEraAdapter(getenv func(string) string, serverName, serverVersion string) *mcpEraAdapter {
	return &mcpEraAdapter{
		modernEnabled: !envFlagIsTruthy(getenv(mcpDisableModernEnvKey)),
		serverName:    serverName,
		serverVersion: serverVersion,
	}
}

// handle answers one decoded request. downstream is the legacy handler; it returns nil when it has no reply. The
// result is the list of messages to write: none, one, or two (only for subscriptions/listen).
func (a *mcpEraAdapter) handle(request map[string]any, downstream func(map[string]any) map[string]any) []map[string]any {
	if !a.modernEnabled {
		return mcpEraWrap(downstream(request))
	}
	// A message without an id is a notification; the downstream handler drops it, whatever its _meta says.
	if !mcpRequestExpectsReply(request) {
		return mcpEraWrap(downstream(request))
	}
	method, isString := request["method"].(string)
	if !isString || method == "initialize" {
		return mcpEraWrap(downstream(request))
	}
	params, _ := request["params"].(map[string]any)
	meta, _ := params["_meta"].(map[string]any)
	rawVersion := meta[mcpMetaProtocolVersionKey]
	if rawVersion == nil || rawVersion == "" {
		return mcpEraWrap(downstream(request))
	}

	id := request["id"]
	version, isString := rawVersion.(string)
	if !isString {
		return mcpEraOne(mcpErrorResponse(id, -32602, "Invalid params: _meta "+mcpMetaProtocolVersionKey+" must be a string", nil))
	}
	if isLegacyProtocolVersion(version) {
		return mcpEraWrap(downstream(request))
	}
	if version != mcpModernProtocolVersion {
		return mcpEraOne(mcpErrorResponse(id, -32022, "Unsupported protocol version", map[string]any{
			"supported": mcpSupportedProtocolVersions,
			"requested": version,
		}))
	}
	if clientCapabilities, isObject := meta[mcpMetaClientCapabilitiesKey].(map[string]any); !isObject || clientCapabilities == nil {
		return mcpEraOne(mcpErrorResponse(id, -32602, "Invalid params: _meta "+mcpMetaClientCapabilitiesKey+" must be an object", nil))
	}

	switch method {
	case "server/discover":
		return mcpEraOne(a.discover(id, downstream))
	case "tools/list":
		if _, isString := params["cursor"].(string); isString {
			// The server never issues a cursor, so any cursor the client sends is invalid.
			return mcpEraOne(mcpErrorResponse(id, -32602, "Invalid params: unknown cursor", nil))
		}
		return mcpEraOne(a.decorate(id, downstream(request), map[string]any{"ttlMs": 0, "cacheScope": "private"}))
	case "tools/call":
		return mcpEraOne(a.decorate(id, downstream(request), nil))
	case "subscriptions/listen":
		return a.listen(id)
	default:
		return mcpEraOne(mcpErrorResponse(id, -32601, "Method not found: "+method, nil))
	}
}

// discover builds a DiscoverResult from a synthetic legacy initialize, so the downstream handler's capabilities and
// instructions (including any patching on the way) are what the client sees. A downstream error passes up
// unchanged: it is not a modern error, so the client falls back to initialize.
func (a *mcpEraAdapter) discover(id any, downstream func(map[string]any) map[string]any) map[string]any {
	reply := downstream(map[string]any{
		"jsonrpc": "2.0",
		"id":      id,
		"method":  "initialize",
		"params": map[string]any{
			"protocolVersion": mcpLegacyNewestProtocolVersion,
			"capabilities":    map[string]any{},
			"clientInfo":      map[string]any{"name": mcpEraAdapterClientName, "version": a.serverVersion},
		},
	})
	if mcpEraIsErrorReply(reply) {
		return reply
	}
	initializeResult, ok := mcpEraResultObject(reply)
	if !ok {
		return mcpEraInternalError(id)
	}
	capabilities, isObject := initializeResult["capabilities"].(map[string]any)
	if !isObject || capabilities == nil {
		return mcpEraInternalError(id)
	}
	result := map[string]any{
		"resultType":        "complete",
		"supportedVersions": mcpSupportedProtocolVersions,
		"capabilities":      capabilities,
		"_meta":             map[string]any{mcpMetaServerInfoKey: a.serverInfo()},
		"ttlMs":             0,
		"cacheScope":        "private",
	}
	if instructions, isString := initializeResult["instructions"].(string); isString {
		result["instructions"] = instructions
	}
	return map[string]any{"jsonrpc": "2.0", "id": id, "result": result}
}

// decorate turns a downstream reply into a modern reply: a JSON-RPC error passes through unchanged; a result gains
// resultType, the server's own serverInfo in _meta (merged with any existing _meta) and the extra keys. Anything
// else becomes -32603, so an undecorated modern result never reaches the client.
func (a *mcpEraAdapter) decorate(id any, reply map[string]any, extra map[string]any) map[string]any {
	if mcpEraIsErrorReply(reply) {
		return reply
	}
	downstreamResult, ok := mcpEraResultObject(reply)
	if !ok {
		return mcpEraInternalError(id)
	}
	meta := map[string]any{}
	if existing, present := downstreamResult["_meta"]; present && existing != nil {
		existingMeta, isObject := existing.(map[string]any)
		if !isObject {
			return mcpEraInternalError(id)
		}
		for key, value := range existingMeta {
			meta[key] = value
		}
	}
	meta[mcpMetaServerInfoKey] = a.serverInfo()

	result := make(map[string]any, len(downstreamResult)+len(extra)+2)
	for key, value := range downstreamResult {
		result[key] = value
	}
	for key, value := range extra {
		result[key] = value
	}
	result["resultType"] = "complete"
	result["_meta"] = meta
	return map[string]any{"jsonrpc": "2.0", "id": id, "result": result}
}

// listen answers subscriptions/listen. The server agrees to no notification type, so it acknowledges with an empty
// notifications set and completes the request at once.
func (a *mcpEraAdapter) listen(id any) []map[string]any {
	acknowledgement := map[string]any{
		"jsonrpc": "2.0",
		"method":  "notifications/subscriptions/acknowledged",
		"params": map[string]any{
			"_meta":         map[string]any{mcpMetaSubscriptionIDKey: id},
			"notifications": map[string]any{},
		},
	}
	completion := map[string]any{
		"jsonrpc": "2.0",
		"id":      id,
		"result": map[string]any{
			"resultType": "complete",
			"_meta":      map[string]any{mcpMetaSubscriptionIDKey: id, mcpMetaServerInfoKey: a.serverInfo()},
		},
	}
	return []map[string]any{acknowledgement, completion}
}

func (a *mcpEraAdapter) serverInfo() map[string]any {
	return map[string]any{"name": a.serverName, "version": a.serverVersion}
}

// mcpEraIsErrorReply is true only when the reply carries a JSON-RPC error object; "error": null does not count.
func mcpEraIsErrorReply(reply map[string]any) bool {
	errorObject, isObject := reply["error"].(map[string]any)
	return isObject && errorObject != nil
}

// mcpEraResultObject returns the reply's result as a JSON object. A map is used as is; any other value (such as a
// typed tool result struct) goes through JSON and is decoded with UseNumber, so numbers inside it keep their exact
// text. A missing reply, a result that is not an object, or one that does not encode gives false.
func mcpEraResultObject(reply map[string]any) (map[string]any, bool) {
	if reply == nil {
		return nil, false
	}
	switch result := reply["result"].(type) {
	case nil:
		return nil, false
	case map[string]any:
		return result, result != nil
	default:
		data, err := json.Marshal(result)
		if err != nil {
			return nil, false
		}
		decoder := json.NewDecoder(bytes.NewReader(data))
		decoder.UseNumber()
		var object map[string]any
		if err := decoder.Decode(&object); err != nil || object == nil {
			return nil, false
		}
		return object, true
	}
}

func mcpEraInternalError(id any) map[string]any {
	return mcpErrorResponse(id, -32603, "Internal error: the server returned no usable result", nil)
}

// mcpEraWrap turns a downstream reply into the output list: nothing for nil, else the reply itself.
func mcpEraWrap(reply map[string]any) []map[string]any {
	if reply == nil {
		return nil
	}
	return []map[string]any{reply}
}

func mcpEraOne(reply map[string]any) []map[string]any {
	return []map[string]any{reply}
}
