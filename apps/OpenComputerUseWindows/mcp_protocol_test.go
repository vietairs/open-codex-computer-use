package main

// This file is shared byte-for-byte between the Linux and Windows modules (scripts/ci.sh checks it with cmp).
// It may use only symbols from mcp_protocol.go and the argument helpers both modules define with the same
// signatures (optionalPositiveInt, optionalFloat).

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"strings"
	"testing"
)

func TestEnvFlagIsTruthy(t *testing.T) {
	for _, value := range []string{"1", "true", " YES ", "on", "True", "ON", "\ttrue\n"} {
		if !envFlagIsTruthy(value) {
			t.Errorf("envFlagIsTruthy(%q) = false, want true", value)
		}
	}
	for _, value := range []string{"0", "false", "", "nonsense", "no", "off", "2", "y"} {
		if envFlagIsTruthy(value) {
			t.Errorf("envFlagIsTruthy(%q) = true, want false", value)
		}
	}
}

func TestNegotiateLegacyProtocolVersion(t *testing.T) {
	cases := []struct {
		name   string
		params map[string]any
		want   string
	}{
		{"echoes 2025-11-25", map[string]any{"protocolVersion": "2025-11-25"}, "2025-11-25"},
		{"echoes 2025-06-18", map[string]any{"protocolVersion": "2025-06-18"}, "2025-06-18"},
		{"echoes 2025-03-26", map[string]any{"protocolVersion": "2025-03-26"}, "2025-03-26"},
		{"unknown version gets the newest legacy version", map[string]any{"protocolVersion": "1999-01-01"}, "2025-11-25"},
		{"2024-11-05 is not echoed", map[string]any{"protocolVersion": "2024-11-05"}, "2025-11-25"},
		{"missing version gets the newest legacy version", map[string]any{}, "2025-11-25"},
		{"nil params get the newest legacy version", nil, "2025-11-25"},
		{"non-string version gets the newest legacy version", map[string]any{"protocolVersion": float64(20250618)}, "2025-11-25"},
		{"modern version is never negotiated by initialize", map[string]any{"protocolVersion": "2026-07-28"}, "2025-11-25"},
	}
	for _, testCase := range cases {
		if got := negotiateLegacyProtocolVersion(testCase.params); got != testCase.want {
			t.Errorf("%s: negotiateLegacyProtocolVersion(%v) = %q, want %q", testCase.name, testCase.params, got, testCase.want)
		}
	}

	for _, legacy := range []string{"2025-11-25", "2025-06-18", "2025-03-26"} {
		if !isLegacyProtocolVersion(legacy) {
			t.Errorf("isLegacyProtocolVersion(%q) = false, want true", legacy)
		}
	}
	for _, other := range []string{"2026-07-28", "2024-11-05", "", "2025-11-25 "} {
		if isLegacyProtocolVersion(other) {
			t.Errorf("isLegacyProtocolVersion(%q) = true, want false", other)
		}
	}

	want := []string{"2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26"}
	if strings.Join(mcpSupportedProtocolVersions, ",") != strings.Join(want, ",") {
		t.Errorf("mcpSupportedProtocolVersions = %v, want %v (newest first)", mcpSupportedProtocolVersions, want)
	}
	if mcpModernProtocolVersion != want[0] || mcpLegacyNewestProtocolVersion != want[1] {
		t.Errorf("version constants %q/%q disagree with the supported list %v", mcpModernProtocolVersion, mcpLegacyNewestProtocolVersion, want)
	}
}

func TestServeMCPLinesRequestExpectsReply(t *testing.T) {
	expects := []map[string]any{
		{"id": float64(0), "method": "initialize"},
		{"id": "", "method": "ping"},
		{"id": "abc", "method": "ping"},
		{"id": float64(7), "method": "tools/call"},
	}
	for _, request := range expects {
		if !mcpRequestExpectsReply(request) {
			t.Errorf("mcpRequestExpectsReply(%v) = false, want true", request)
		}
	}
	notifications := []map[string]any{
		{"method": "notifications/initialized"},
		{"id": nil, "method": "tools/call"},
		{},
	}
	for _, request := range notifications {
		if mcpRequestExpectsReply(request) {
			t.Errorf("mcpRequestExpectsReply(%v) = true, want false", request)
		}
	}
}

// mcpProtocolTestServe runs serveMCPLines over input with a handler that records every request and answers each one
// with {"id": <id>} (or nothing when the request has no id).
func mcpProtocolTestServe(t *testing.T, input string) (string, []map[string]any) {
	t.Helper()
	var captured []map[string]any
	var output bytes.Buffer
	err := serveMCPLines(strings.NewReader(input), &output, func(request map[string]any) []map[string]any {
		captured = append(captured, request)
		if !mcpRequestExpectsReply(request) {
			return nil
		}
		return []map[string]any{{"id": request["id"]}}
	})
	if err != nil {
		t.Fatalf("serveMCPLines returned an error: %v", err)
	}
	return output.String(), captured
}

const mcpProtocolTestParseError = `{"error":{"code":-32700,"message":"Invalid JSON-RPC payload"},"id":null,"jsonrpc":"2.0"}` + "\n"

func TestServeMCPLinesMalformedLineKeepsTodaysBytes(t *testing.T) {
	output, captured := mcpProtocolTestServe(t, "garbage\n{\"id\":1}\n")
	if want := mcpProtocolTestParseError + `{"id":1}` + "\n"; output != want {
		t.Errorf("output = %q, want %q", output, want)
	}
	if len(captured) != 1 {
		t.Errorf("handler saw %d requests, want 1", len(captured))
	}

	var encoded bytes.Buffer
	if err := json.NewEncoder(&encoded).Encode(mcpErrorResponse(nil, -32700, "Invalid JSON-RPC payload", nil)); err != nil {
		t.Fatal(err)
	}
	if encoded.String() != mcpProtocolTestParseError {
		t.Errorf("mcpErrorResponse without data encodes to %q, want %q", encoded.String(), mcpProtocolTestParseError)
	}
}

func TestServeMCPLinesErrorResponseCarriesData(t *testing.T) {
	response := mcpErrorResponse("r1", -32022, "Unsupported protocol version", map[string]any{"requested": "x"})
	encoded, err := json.Marshal(response)
	if err != nil {
		t.Fatal(err)
	}
	want := `{"error":{"code":-32022,"data":{"requested":"x"},"message":"Unsupported protocol version"},"id":"r1","jsonrpc":"2.0"}`
	if string(encoded) != want {
		t.Errorf("mcpErrorResponse with data = %s, want %s", encoded, want)
	}
}

func TestServeMCPLinesFraming(t *testing.T) {
	cases := []struct {
		name     string
		input    string
		want     string
		requests int
	}{
		{"blank and whitespace lines are skipped", "\n   \t \n\r\n{\"id\":1}\n\n", `{"id":1}` + "\n", 1},
		{"CRLF line", "{\"id\":2}\r\n", `{"id":2}` + "\n", 1},
		{"final line without newline is served", "{\"id\":1}\n{\"id\":3}", `{"id":1}` + "\n" + `{"id":3}` + "\n", 2},
		{"two objects on one line are one parse error", "{\"id\":1}{\"id\":2}\n{\"id\":4}\n", mcpProtocolTestParseError + `{"id":4}` + "\n", 1},
		{"trailing garbage after an object is a parse error", "{\"id\":1} x\n", mcpProtocolTestParseError, 0},
		{"stray closing brace after an object is a parse error", "{\"id\":1}}\n", mcpProtocolTestParseError, 0},
		{"trailing spaces after an object are accepted", "{\"id\":5}   \n", `{"id":5}` + "\n", 1},
		{"JSON null is a parse error", "null\n", mcpProtocolTestParseError, 0},
		{"batch array is a parse error", "[{\"id\":1}]\n{\"id\":6}\n", mcpProtocolTestParseError + `{"id":6}` + "\n", 1},
		{"pretty-printed JSON is one parse error per line", "{\n\"id\":1\n}\n", strings.Repeat(mcpProtocolTestParseError, 3), 0},
		{"notification gets no output", "{\"method\":\"notifications/initialized\"}\n", "", 1},
		{"empty input", "", "", 0},
	}
	for _, testCase := range cases {
		output, captured := mcpProtocolTestServe(t, testCase.input)
		if output != testCase.want {
			t.Errorf("%s: output = %q, want %q", testCase.name, output, testCase.want)
		}
		if len(captured) != testCase.requests {
			t.Errorf("%s: handler saw %d requests, want %d", testCase.name, len(captured), testCase.requests)
		}
	}
}

func TestServeMCPLinesReadsLinesLongerThanAScannerBuffer(t *testing.T) {
	text := strings.Repeat("x", 1<<20)
	input := `{"id":1,"params":{"text":"` + text + `"}}` + "\n" + `{"id":2}` + "\n"
	output, captured := mcpProtocolTestServe(t, input)
	if output != `{"id":1}`+"\n"+`{"id":2}`+"\n" {
		t.Errorf("output = %.200q, want two replies", output)
	}
	if len(captured) != 2 {
		t.Fatalf("handler saw %d requests, want 2", len(captured))
	}
	params, _ := captured[0]["params"].(map[string]any)
	if got, _ := params["text"].(string); got != text {
		t.Errorf("1 MB string arrived with length %d, want %d", len(got), len(text))
	}
}

func TestServeMCPLinesWritesEachReturnedMapAsOneLine(t *testing.T) {
	var output bytes.Buffer
	err := serveMCPLines(strings.NewReader("{\"id\":1}\n"), &output, func(request map[string]any) []map[string]any {
		return []map[string]any{
			{"method": "first", "params": map[string]any{"html": "<a&b>"}},
			{"id": request["id"], "result": map[string]any{}},
		}
	})
	if err != nil {
		t.Fatalf("serveMCPLines returned an error: %v", err)
	}
	// Default encoder settings, as today: sorted keys and HTML escaping.
	want := `{"method":"first","params":{"html":"` + "\\u003ca\\u0026b\\u003e" + `"}}` + "\n" + `{"id":1,"result":{}}` + "\n"
	if output.String() != want {
		t.Errorf("output = %q, want %q", output.String(), want)
	}
}

type mcpProtocolTestFailingReader struct{ err error }

func (r mcpProtocolTestFailingReader) Read([]byte) (int, error) { return 0, r.err }

type mcpProtocolTestFailingWriter struct{ err error }

func (w mcpProtocolTestFailingWriter) Write([]byte) (int, error) { return 0, w.err }

func TestServeMCPLinesReturnsReadAndWriteErrors(t *testing.T) {
	readErr := errors.New("read failed")
	err := serveMCPLines(mcpProtocolTestFailingReader{err: readErr}, io.Discard, func(map[string]any) []map[string]any {
		t.Error("handler must not run when the first read fails")
		return nil
	})
	if !errors.Is(err, readErr) {
		t.Errorf("read error: serveMCPLines returned %v, want %v", err, readErr)
	}

	writeErr := errors.New("write failed")
	err = serveMCPLines(strings.NewReader("{\"id\":1}\n{\"id\":2}\n"), mcpProtocolTestFailingWriter{err: writeErr}, func(request map[string]any) []map[string]any {
		return []map[string]any{{"id": request["id"]}}
	})
	if !errors.Is(err, writeErr) {
		t.Errorf("write error: serveMCPLines returned %v, want %v", err, writeErr)
	}
}

// Tool arguments must keep today's float64 decoding, so whole numbers written as 5.0 or 1e3 keep working.
func TestServeMCPLinesKeepsArgumentNumberSemantics(t *testing.T) {
	cases := []struct {
		literal string
		want    int
		wantErr bool
	}{
		{"5", 5, false},
		{"5.0", 5, false},
		{"1e3", 1000, false},
		{"1.5", 0, true},
		{"0", 0, true},
	}
	for _, testCase := range cases {
		line := `{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"get_app_state","arguments":{"max_tree_nodes":` + testCase.literal + `}}}` + "\n"
		_, captured := mcpProtocolTestServe(t, line)
		if len(captured) != 1 {
			t.Fatalf("%s: handler saw %d requests, want 1", testCase.literal, len(captured))
		}
		params, _ := captured[0]["params"].(map[string]any)
		arguments, _ := params["arguments"].(map[string]any)
		got, err := optionalPositiveInt(arguments, "max_tree_nodes")
		switch {
		case testCase.wantErr && err == nil:
			t.Errorf("%s: optionalPositiveInt accepted the value as %d, want an error", testCase.literal, *got)
		case !testCase.wantErr && err != nil:
			t.Errorf("%s: optionalPositiveInt returned %v, want %d", testCase.literal, err, testCase.want)
		case !testCase.wantErr && (got == nil || *got != testCase.want):
			t.Errorf("%s: optionalPositiveInt = %v, want %d", testCase.literal, got, testCase.want)
		}
	}

	_, captured := mcpProtocolTestServe(t, `{"id":1,"params":{"arguments":{"x":5.0}}}`+"\n")
	params, _ := captured[0]["params"].(map[string]any)
	arguments, _ := params["arguments"].(map[string]any)
	if got := optionalFloat(arguments, "x"); got == nil || *got != 5 {
		t.Errorf("optionalFloat of decoded 5.0 = %v, want 5", got)
	}
}
