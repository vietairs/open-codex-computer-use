package main

// Unit tests for the MCP era adapter in mcp_era.go. This file is shared byte-for-byte between the Linux and Windows
// modules (scripts/ci.sh checks it with cmp), so it must not reference any app symbol.

import (
	"encoding/json"
	"reflect"
	"sort"
	"strings"
	"testing"
)

const (
	mcpEraTestServerName    = "open-computer-use"
	mcpEraTestServerVersion = "9.9.9-test"
)

// mcpEraTestToolResult stands in for a server's typed tool result, which reaches the adapter as a struct.
type mcpEraTestToolResult struct {
	Content []map[string]any `json:"content"`
	IsError bool             `json:"isError"`
	Count   int64            `json:"count"`
}

// mcpEraTestDownstream records every request handed downstream and answers with reply(request).
type mcpEraTestDownstream struct {
	requests []map[string]any
	reply    func(map[string]any) map[string]any
}

func (d *mcpEraTestDownstream) handle(request map[string]any) map[string]any {
	d.requests = append(d.requests, request)
	if d.reply == nil {
		return nil
	}
	return d.reply(request)
}

func mcpEraTestAdapter(t *testing.T, killSwitch string) *mcpEraAdapter {
	t.Helper()
	var keys []string
	adapter := newMCPEraAdapter(func(key string) string {
		keys = append(keys, key)
		return killSwitch
	}, mcpEraTestServerName, mcpEraTestServerVersion)
	if !reflect.DeepEqual(keys, []string{mcpDisableModernEnvKey}) {
		t.Fatalf("the adapter must read only %s, once; read %q", mcpDisableModernEnvKey, keys)
	}
	return adapter
}

func mcpEraTestModernMeta() map[string]any {
	return map[string]any{
		"io.modelcontextprotocol/protocolVersion":    mcpModernProtocolVersion,
		"io.modelcontextprotocol/clientCapabilities": map[string]any{},
	}
}

func mcpEraTestModernRequest(id any, method string, params map[string]any) map[string]any {
	if params == nil {
		params = map[string]any{}
	}
	params["_meta"] = mcpEraTestModernMeta()
	return map[string]any{"jsonrpc": "2.0", "id": id, "method": method, "params": params}
}

func mcpEraTestResultReply(id any, result any) map[string]any {
	return map[string]any{"jsonrpc": "2.0", "id": id, "result": result}
}

func mcpEraTestSameMap(a, b map[string]any) bool {
	return a != nil && b != nil && reflect.ValueOf(a).Pointer() == reflect.ValueOf(b).Pointer()
}

// mcpEraTestJSON re-encodes a value the way serveMCPLines writes it and decodes it back into plain JSON values, so
// assertions see exactly what reaches stdout.
func mcpEraTestJSON(t *testing.T, value any) map[string]any {
	t.Helper()
	data, err := json.Marshal(value)
	if err != nil {
		t.Fatalf("output does not encode: %v", err)
	}
	var decoded map[string]any
	if err := json.Unmarshal(data, &decoded); err != nil {
		t.Fatalf("output does not decode: %v", err)
	}
	return decoded
}

func mcpEraTestSingle(t *testing.T, replies []map[string]any) map[string]any {
	t.Helper()
	if len(replies) != 1 {
		t.Fatalf("expected exactly one reply, got %d: %v", len(replies), replies)
	}
	return mcpEraTestJSON(t, replies[0])
}

func mcpEraTestErrorCode(t *testing.T, reply map[string]any) float64 {
	t.Helper()
	if _, hasResult := reply["result"]; hasResult {
		t.Fatalf("an error reply must not carry a result: %v", reply)
	}
	errorObject, ok := reply["error"].(map[string]any)
	if !ok {
		t.Fatalf("expected an error object, got %v", reply)
	}
	code, _ := errorObject["code"].(float64)
	return code
}

func mcpEraTestServerInfo(t *testing.T, result map[string]any) {
	t.Helper()
	meta, _ := result["_meta"].(map[string]any)
	serverInfo, _ := meta["io.modelcontextprotocol/serverInfo"].(map[string]any)
	if serverInfo["name"] != mcpEraTestServerName || serverInfo["version"] != mcpEraTestServerVersion {
		t.Fatalf("result._meta serverInfo = %v, want the adapter's own name and version", meta)
	}
}

func TestMCPEraAdapterLegacyRequestsReachDownstreamAsTheSameMap(t *testing.T) {
	cases := map[string]map[string]any{
		"no _meta": {"jsonrpc": "2.0", "id": 1, "method": "tools/list"},
		"legacy-stamped": {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": map[string]any{
			"_meta": map[string]any{"io.modelcontextprotocol/protocolVersion": "2025-06-18"}}},
		"initialize with modern _meta": {"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": map[string]any{
			"protocolVersion": "2025-11-25", "_meta": mcpEraTestModernMeta()}},
		"empty version": {"jsonrpc": "2.0", "id": 4, "method": "tools/list", "params": map[string]any{
			"_meta": map[string]any{"io.modelcontextprotocol/protocolVersion": ""}}},
		"null version": {"jsonrpc": "2.0", "id": 5, "method": "tools/list", "params": map[string]any{
			"_meta": map[string]any{"io.modelcontextprotocol/protocolVersion": nil}}},
		"non-object _meta": {"jsonrpc": "2.0", "id": 6, "method": "tools/list", "params": map[string]any{
			"_meta": "not-an-object"}},
		"non-object params": {"jsonrpc": "2.0", "id": 7, "method": "tools/list", "params": []any{1}},
		"progress token only": {"jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": map[string]any{
			"name": "x", "_meta": map[string]any{"progressToken": 2}}},
		"no id":             mcpEraTestModernRequest(nil, "server/discover", nil),
		"non-string method": {"jsonrpc": "2.0", "id": 10, "method": 7, "params": map[string]any{"_meta": mcpEraTestModernMeta()}},
		"modern without id": {"jsonrpc": "2.0", "method": "notifications/cancelled", "params": map[string]any{
			"requestId": 15, "_meta": mcpEraTestModernMeta()}},
	}
	for name, request := range cases {
		t.Run(name, func(t *testing.T) {
			downstreamReply := map[string]any{"jsonrpc": "2.0", "id": request["id"], "result": map[string]any{}}
			downstream := &mcpEraTestDownstream{reply: func(map[string]any) map[string]any { return downstreamReply }}
			replies := mcpEraTestAdapter(t, "").handle(request, downstream.handle)
			if len(downstream.requests) != 1 || !mcpEraTestSameMap(downstream.requests[0], request) {
				t.Fatalf("downstream must receive the request map itself, got %v", downstream.requests)
			}
			if len(replies) != 1 || !mcpEraTestSameMap(replies[0], downstreamReply) {
				t.Fatalf("the downstream reply must be returned unchanged, got %v", replies)
			}
			if _, decorated := downstreamReply["result"].(map[string]any)["resultType"]; decorated {
				t.Fatalf("a legacy reply must not be decorated: %v", downstreamReply)
			}
		})
	}
}

func TestMCPEraAdapterLegacyRequestWithoutReplyPrintsNothing(t *testing.T) {
	downstream := &mcpEraTestDownstream{}
	replies := mcpEraTestAdapter(t, "").handle(map[string]any{"jsonrpc": "2.0", "method": "notifications/initialized"}, downstream.handle)
	if len(replies) != 0 || len(downstream.requests) != 1 {
		t.Fatalf("expected no output and one downstream call, got %v and %d calls", replies, len(downstream.requests))
	}
}

func TestMCPEraAdapterKillSwitchPassesModernRequestsThrough(t *testing.T) {
	for _, value := range []string{"1", "true", " ON ", "Yes"} {
		t.Run(value, func(t *testing.T) {
			request := mcpEraTestModernRequest("k1", "server/discover", nil)
			downstreamReply := map[string]any{"jsonrpc": "2.0", "id": "k1", "error": map[string]any{"code": -32601, "message": "Method not found: server/discover"}}
			downstream := &mcpEraTestDownstream{reply: func(map[string]any) map[string]any { return downstreamReply }}
			replies := mcpEraTestAdapter(t, value).handle(request, downstream.handle)
			if len(downstream.requests) != 1 || !mcpEraTestSameMap(downstream.requests[0], request) {
				t.Fatalf("with the kill switch set the request must reach downstream unchanged, got %v", downstream.requests)
			}
			if len(replies) != 1 || !mcpEraTestSameMap(replies[0], downstreamReply) {
				t.Fatalf("with the kill switch set the reply must pass through unchanged, got %v", replies)
			}
		})
	}
	for _, value := range []string{"", "0", "false", "off", "no"} {
		t.Run("modern stays on for "+value, func(t *testing.T) {
			downstream := &mcpEraTestDownstream{}
			reply := mcpEraTestSingle(t, mcpEraTestAdapter(t, value).handle(mcpEraTestModernRequest(1, "ping", nil), downstream.handle))
			if code := mcpEraTestErrorCode(t, reply); code != -32601 || len(downstream.requests) != 0 {
				t.Fatalf("modern ping must get -32601 without a downstream call; code %v, calls %d", code, len(downstream.requests))
			}
		})
	}
}

func TestMCPEraAdapterRejectsBadModernRequestsWithoutCallingDownstream(t *testing.T) {
	withMeta := func(id any, method string, meta map[string]any, extra map[string]any) map[string]any {
		params := map[string]any{"_meta": meta}
		for key, value := range extra {
			params[key] = value
		}
		return map[string]any{"jsonrpc": "2.0", "id": id, "method": method, "params": params}
	}
	cases := []struct {
		name    string
		request map[string]any
		code    float64
	}{
		{"non-string version", withMeta(19, "server/discover", map[string]any{
			"io.modelcontextprotocol/protocolVersion": 20260728.0, "io.modelcontextprotocol/clientCapabilities": map[string]any{}}, nil), -32602},
		{"unsupported version", withMeta(17, "server/discover", map[string]any{
			"io.modelcontextprotocol/protocolVersion": "1900-01-01", "io.modelcontextprotocol/clientCapabilities": map[string]any{}}, nil), -32022},
		{"2024-11-05 is not supported", withMeta(18, "tools/list", map[string]any{
			"io.modelcontextprotocol/protocolVersion": "2024-11-05", "io.modelcontextprotocol/clientCapabilities": map[string]any{}}, nil), -32022},
		{"missing client capabilities", withMeta(20, "server/discover", map[string]any{
			"io.modelcontextprotocol/protocolVersion": mcpModernProtocolVersion}, nil), -32602},
		{"null client capabilities", withMeta(21, "tools/list", map[string]any{
			"io.modelcontextprotocol/protocolVersion": mcpModernProtocolVersion, "io.modelcontextprotocol/clientCapabilities": nil}, nil), -32602},
		{"string client capabilities", withMeta(22, "tools/call", map[string]any{
			"io.modelcontextprotocol/protocolVersion": mcpModernProtocolVersion, "io.modelcontextprotocol/clientCapabilities": "none"}, nil), -32602},
		{"empty string cursor", mcpEraTestModernRequest(14, "tools/list", map[string]any{"cursor": ""}), -32602},
		{"string cursor", mcpEraTestModernRequest(23, "tools/list", map[string]any{"cursor": "page-2"}), -32602},
		{"removed ping", mcpEraTestModernRequest(10, "ping", nil), -32601},
		{"removed logging/setLevel", mcpEraTestModernRequest(12, "logging/setLevel", map[string]any{"level": "info"}), -32601},
		{"unknown resources/list", mcpEraTestModernRequest(13, "resources/list", nil), -32601},
		{"initialize-like modern method name", mcpEraTestModernRequest(24, "notifications/initialized", nil), -32601},
	}
	for _, testCase := range cases {
		t.Run(testCase.name, func(t *testing.T) {
			downstream := &mcpEraTestDownstream{}
			reply := mcpEraTestSingle(t, mcpEraTestAdapter(t, "").handle(testCase.request, downstream.handle))
			if len(downstream.requests) != 0 {
				t.Fatalf("a rejected modern request must not reach downstream, got %v", downstream.requests)
			}
			if code := mcpEraTestErrorCode(t, reply); code != testCase.code {
				t.Fatalf("error code = %v, want %v: %v", code, testCase.code, reply)
			}
			if !reflect.DeepEqual(reply["id"], mcpEraTestJSON(t, testCase.request)["id"]) || reply["jsonrpc"] != "2.0" {
				t.Fatalf("an error reply must carry the request id and jsonrpc 2.0: %v", reply)
			}
		})
	}
}

func TestMCPEraAdapterUnsupportedVersionListsSupportedVersions(t *testing.T) {
	request := map[string]any{"jsonrpc": "2.0", "id": 17, "method": "tools/list", "params": map[string]any{"_meta": map[string]any{
		"io.modelcontextprotocol/protocolVersion": "2027-01-01", "io.modelcontextprotocol/clientCapabilities": map[string]any{}}}}
	reply := mcpEraTestSingle(t, mcpEraTestAdapter(t, "").handle(request, (&mcpEraTestDownstream{}).handle))
	want := map[string]any{
		"code":    -32022.0,
		"message": "Unsupported protocol version",
		"data": map[string]any{
			"supported": []any{"2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26"},
			"requested": "2027-01-01",
		},
	}
	if !reflect.DeepEqual(reply["error"], want) {
		t.Fatalf("error = %v, want %v", reply["error"], want)
	}
}

func TestMCPEraAdapterToolsListCursor(t *testing.T) {
	for name, params := range map[string]map[string]any{
		"absent cursor": {},
		"null cursor":   {"cursor": nil},
	} {
		t.Run(name, func(t *testing.T) {
			request := mcpEraTestModernRequest(16, "tools/list", params)
			downstream := &mcpEraTestDownstream{reply: func(r map[string]any) map[string]any {
				return mcpEraTestResultReply(r["id"], map[string]any{"tools": []any{}})
			}}
			reply := mcpEraTestSingle(t, mcpEraTestAdapter(t, "").handle(request, downstream.handle))
			if len(downstream.requests) != 1 || !mcpEraTestSameMap(downstream.requests[0], request) {
				t.Fatalf("modern tools/list must forward the original request map, got %v", downstream.requests)
			}
			result, _ := reply["result"].(map[string]any)
			if result["resultType"] != "complete" || result["ttlMs"] != 0.0 || result["cacheScope"] != "private" || result["tools"] == nil {
				t.Fatalf("tools/list result is not decorated as a cacheable complete result: %v", reply)
			}
			mcpEraTestServerInfo(t, result)
		})
	}
}

func TestMCPEraAdapterDecoratesAStructToolResult(t *testing.T) {
	request := mcpEraTestModernRequest(3, "tools/call", map[string]any{"name": "list_apps", "arguments": map[string]any{}})
	downstream := &mcpEraTestDownstream{reply: func(r map[string]any) map[string]any {
		return mcpEraTestResultReply(r["id"], mcpEraTestToolResult{
			Content: []map[string]any{{"type": "text", "text": "<b>&</b>"}},
			IsError: true,
			Count:   9007199254740993,
		})
	}}
	replies := mcpEraTestAdapter(t, "").handle(request, downstream.handle)
	if len(replies) != 1 {
		t.Fatalf("expected one reply, got %v", replies)
	}
	encoded, err := json.Marshal(replies[0])
	if err != nil {
		t.Fatalf("decorated reply does not encode: %v", err)
	}
	if !strings.Contains(string(encoded), `"count":9007199254740993`) {
		t.Fatalf("integers inside a struct result must survive decoration exactly: %s", encoded)
	}
	reply := mcpEraTestJSON(t, replies[0])
	result, _ := reply["result"].(map[string]any)
	if reply["id"] != 3.0 || reply["jsonrpc"] != "2.0" || result["resultType"] != "complete" || result["isError"] != true {
		t.Fatalf("tools/call result is not decorated: %v", reply)
	}
	if _, cacheable := result["ttlMs"]; cacheable {
		t.Fatalf("a tools/call result carries no caching hints: %v", result)
	}
	content, _ := result["content"].([]any)
	if len(content) != 1 || content[0].(map[string]any)["text"] != "<b>&</b>" {
		t.Fatalf("content changed during decoration: %v", result["content"])
	}
	mcpEraTestServerInfo(t, result)
}

func TestMCPEraAdapterMergesServerInfoIntoAnExistingResultMeta(t *testing.T) {
	downstreamMeta := map[string]any{"example/key": "kept"}
	downstreamResult := map[string]any{"content": []any{}, "_meta": downstreamMeta}
	downstream := &mcpEraTestDownstream{reply: func(r map[string]any) map[string]any {
		return mcpEraTestResultReply(r["id"], downstreamResult)
	}}
	reply := mcpEraTestSingle(t, mcpEraTestAdapter(t, "").handle(mcpEraTestModernRequest(5, "tools/call", map[string]any{"name": "x"}), downstream.handle))
	result, _ := reply["result"].(map[string]any)
	meta, _ := result["_meta"].(map[string]any)
	if meta["example/key"] != "kept" {
		t.Fatalf("existing result._meta keys must be kept: %v", meta)
	}
	mcpEraTestServerInfo(t, result)
	if len(downstreamMeta) != 1 || len(downstreamResult) != 2 {
		t.Fatalf("decoration must not mutate the downstream reply: result %v, meta %v", downstreamResult, downstreamMeta)
	}
}

func TestMCPEraAdapterBrokenDownstreamRepliesBecomeInternalErrors(t *testing.T) {
	cases := map[string]func(map[string]any) map[string]any{
		"nil reply":                   func(map[string]any) map[string]any { return nil },
		"neither result nor error":    func(r map[string]any) map[string]any { return map[string]any{"jsonrpc": "2.0", "id": r["id"]} },
		"null result":                 func(r map[string]any) map[string]any { return mcpEraTestResultReply(r["id"], nil) },
		"typed nil map result":        func(r map[string]any) map[string]any { return mcpEraTestResultReply(r["id"], map[string]any(nil)) },
		"string result":               func(r map[string]any) map[string]any { return mcpEraTestResultReply(r["id"], "done") },
		"array result":                func(r map[string]any) map[string]any { return mcpEraTestResultReply(r["id"], []any{1}) },
		"result that does not encode": func(r map[string]any) map[string]any { return mcpEraTestResultReply(r["id"], make(chan int)) },
		"non-object error, no result": func(r map[string]any) map[string]any {
			return map[string]any{"jsonrpc": "2.0", "id": r["id"], "error": "boom"}
		},
		"non-object result _meta": func(r map[string]any) map[string]any {
			return mcpEraTestResultReply(r["id"], map[string]any{"content": []any{}, "_meta": "x"})
		},
	}
	for name, reply := range cases {
		t.Run(name, func(t *testing.T) {
			output := mcpEraTestSingle(t, mcpEraTestAdapter(t, "").handle(mcpEraTestModernRequest("c1", "tools/call", map[string]any{"name": "x"}), (&mcpEraTestDownstream{reply: reply}).handle))
			if code := mcpEraTestErrorCode(t, output); code != -32603 || output["id"] != "c1" {
				t.Fatalf("expected -32603 with the request id, got %v", output)
			}
		})
	}
}

func TestMCPEraAdapterPassesDownstreamErrorsThroughUnchanged(t *testing.T) {
	downstreamReply := map[string]any{"jsonrpc": "2.0", "id": "c2", "error": map[string]any{"code": -32603, "message": "agent down"}}
	downstream := &mcpEraTestDownstream{reply: func(map[string]any) map[string]any { return downstreamReply }}
	for _, method := range []string{"tools/call", "tools/list", "server/discover"} {
		replies := mcpEraTestAdapter(t, "").handle(mcpEraTestModernRequest("c2", method, nil), downstream.handle)
		if len(replies) != 1 || !mcpEraTestSameMap(replies[0], downstreamReply) {
			t.Fatalf("%s: a downstream JSON-RPC error must pass through unchanged, got %v", method, replies)
		}
	}
}

func TestMCPEraAdapterDecoratesAResultBesideANullError(t *testing.T) {
	downstream := &mcpEraTestDownstream{reply: func(r map[string]any) map[string]any {
		return map[string]any{"jsonrpc": "2.0", "id": r["id"], "error": nil, "result": map[string]any{"content": []any{}}}
	}}
	reply := mcpEraTestSingle(t, mcpEraTestAdapter(t, "").handle(mcpEraTestModernRequest(6, "tools/call", map[string]any{"name": "x"}), downstream.handle))
	result, _ := reply["result"].(map[string]any)
	if result["resultType"] != "complete" {
		t.Fatalf("a result beside a null error must be decorated: %v", reply)
	}
	if _, hasError := reply["error"]; hasError {
		t.Fatalf("the decorated reply must not carry an error key: %v", reply)
	}
	mcpEraTestServerInfo(t, result)
}

func TestMCPEraAdapterDiscoverIsBuiltFromASyntheticInitialize(t *testing.T) {
	downstream := &mcpEraTestDownstream{reply: func(r map[string]any) map[string]any {
		return mcpEraTestResultReply(r["id"], map[string]any{
			"protocolVersion": "2025-11-25",
			"serverInfo":      map[string]any{"name": "downstream", "version": "0.0.1"},
			"capabilities":    map[string]any{"tools": map[string]any{"listChanged": false}},
			"instructions":    "Use the tools.",
		})
	}}
	reply := mcpEraTestSingle(t, mcpEraTestAdapter(t, "").handle(mcpEraTestModernRequest("d1", "server/discover", nil), downstream.handle))

	if len(downstream.requests) != 1 {
		t.Fatalf("discover must send exactly one request downstream, got %v", downstream.requests)
	}
	synthetic := mcpEraTestJSON(t, downstream.requests[0])
	wantSynthetic := map[string]any{
		"jsonrpc": "2.0",
		"id":      "d1",
		"method":  "initialize",
		"params": map[string]any{
			"protocolVersion": "2025-11-25",
			"capabilities":    map[string]any{},
			"clientInfo":      map[string]any{"name": "open-computer-use-era-adapter", "version": mcpEraTestServerVersion},
		},
	}
	if !reflect.DeepEqual(synthetic, wantSynthetic) {
		t.Fatalf("synthetic initialize = %v, want %v", synthetic, wantSynthetic)
	}

	if reply["id"] != "d1" || reply["jsonrpc"] != "2.0" {
		t.Fatalf("discover reply must carry the request id: %v", reply)
	}
	result, _ := reply["result"].(map[string]any)
	wantKeys := []string{"_meta", "cacheScope", "capabilities", "instructions", "resultType", "supportedVersions", "ttlMs"}
	gotKeys := make([]string, 0, len(result))
	for key := range result {
		gotKeys = append(gotKeys, key)
	}
	if !reflect.DeepEqual(mcpEraTestSorted(gotKeys), wantKeys) {
		t.Fatalf("discover result keys = %v, want %v (no protocolVersion or serverInfo from initialize)", mcpEraTestSorted(gotKeys), wantKeys)
	}
	if result["resultType"] != "complete" || result["ttlMs"] != 0.0 || result["cacheScope"] != "private" || result["instructions"] != "Use the tools." {
		t.Fatalf("discover result = %v", result)
	}
	if !reflect.DeepEqual(result["supportedVersions"], []any{"2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26"}) {
		t.Fatalf("supportedVersions = %v", result["supportedVersions"])
	}
	if !reflect.DeepEqual(result["capabilities"], map[string]any{"tools": map[string]any{"listChanged": false}}) {
		t.Fatalf("capabilities = %v", result["capabilities"])
	}
	mcpEraTestServerInfo(t, result)
}

func TestMCPEraAdapterDiscoverOmitsNonStringInstructions(t *testing.T) {
	downstream := &mcpEraTestDownstream{reply: func(r map[string]any) map[string]any {
		return mcpEraTestResultReply(r["id"], map[string]any{"capabilities": map[string]any{}, "instructions": 7})
	}}
	reply := mcpEraTestSingle(t, mcpEraTestAdapter(t, "").handle(mcpEraTestModernRequest("d2", "server/discover", nil), downstream.handle))
	result, _ := reply["result"].(map[string]any)
	if _, present := result["instructions"]; present || result["resultType"] != "complete" {
		t.Fatalf("non-string instructions must be omitted from a decorated result: %v", reply)
	}
}

func TestMCPEraAdapterDiscoverWithoutObjectCapabilitiesIsAnInternalError(t *testing.T) {
	for name, result := range map[string]map[string]any{
		"missing capabilities": {"content": []any{}, "isError": true},
		"null capabilities":    {"capabilities": nil},
		"string capabilities":  {"capabilities": "tools"},
	} {
		t.Run(name, func(t *testing.T) {
			downstream := &mcpEraTestDownstream{reply: func(r map[string]any) map[string]any { return mcpEraTestResultReply(r["id"], result) }}
			reply := mcpEraTestSingle(t, mcpEraTestAdapter(t, "").handle(mcpEraTestModernRequest("d3", "server/discover", nil), downstream.handle))
			if code := mcpEraTestErrorCode(t, reply); code != -32603 || reply["id"] != "d3" {
				t.Fatalf("discover without object capabilities must be -32603, got %v", reply)
			}
		})
	}
}

func TestMCPEraAdapterSubscriptionsListenAcknowledgesThenCompletes(t *testing.T) {
	downstream := &mcpEraTestDownstream{}
	request := mcpEraTestModernRequest(15, "subscriptions/listen", map[string]any{"notifications": map[string]any{"toolsListChanged": true}})
	replies := mcpEraTestAdapter(t, "").handle(request, downstream.handle)
	if len(downstream.requests) != 0 {
		t.Fatalf("subscriptions/listen must not reach downstream, got %v", downstream.requests)
	}
	if len(replies) != 2 {
		t.Fatalf("subscriptions/listen must produce two lines, got %v", replies)
	}
	acknowledgement := mcpEraTestJSON(t, replies[0])
	wantAcknowledgement := map[string]any{
		"jsonrpc": "2.0",
		"method":  "notifications/subscriptions/acknowledged",
		"params": map[string]any{
			"_meta":         map[string]any{"io.modelcontextprotocol/subscriptionId": 15.0},
			"notifications": map[string]any{},
		},
	}
	if !reflect.DeepEqual(acknowledgement, wantAcknowledgement) {
		t.Fatalf("acknowledgement = %v, want %v", acknowledgement, wantAcknowledgement)
	}
	completion := mcpEraTestJSON(t, replies[1])
	result, _ := completion["result"].(map[string]any)
	meta, _ := result["_meta"].(map[string]any)
	if completion["id"] != 15.0 || completion["jsonrpc"] != "2.0" || result["resultType"] != "complete" || meta["io.modelcontextprotocol/subscriptionId"] != 15.0 {
		t.Fatalf("completion = %v", completion)
	}
	mcpEraTestServerInfo(t, result)
}

func mcpEraTestSorted(values []string) []string {
	sorted := append([]string(nil), values...)
	sort.Strings(sorted)
	return sorted
}
