# MCP conformance fixtures

These files describe what every open-computer-use stdio MCP server must print for a given input, in a form that does
not depend on the implementation language. The servers are dual-era: they serve MCP revision `2026-07-28` ("modern",
stateless, selected per request by `params._meta["io.modelcontextprotocol/protocolVersion"]`) and keep the legacy
`initialize` handshake.

Runners:

- Swift: `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/MCPConformanceFixtureTests.swift` feeds each step
  through `LocalChannelRouter.run(input:output:forward:)` with `StdioMCPServer.handle(line:)` as the forward path, the
  same loop the `mcp` command uses.
- Go: `apps/OpenComputerUseLinux/mcp_conformance_test.go` and `apps/OpenComputerUseWindows/mcp_conformance_test.go`
  (byte-identical) feed each step to `runMCP`.

Run them with:

```bash
swift test --filter MCPConformanceFixtureTests
(cd apps/OpenComputerUseLinux && go test -run TestMCPConformance ./...)
(cd apps/OpenComputerUseWindows && go test -run TestMCPConformance ./...)
```

## Files

| File | Concern |
|---|---|
| `legacy.json` | `initialize` version negotiation and requests that must stay on the legacy path, including legacy-stamped `_meta` |
| `notifications.json` | messages without an id, or with a `null` id, get no output at all |
| `framing.json` | one JSON-RPC message per line, parse errors, blank lines, CRLF |
| `modern.json` | `server/discover`, decorated `tools/list` and `tools/call`, version and capability errors, removed methods, `subscriptions/listen` |
| `kill-switch.json` | `OPEN_COMPUTER_USE_DISABLE_MODERN_MCP` turns the modern path off |

## Format

Each file is a JSON object `{"cases": [...]}`. A case:

```json
{
  "name": "modern-discover-returns-a-decorated-result",
  "spec": "SE §3, §5, §6",
  "platforms": ["swift", "go"],
  "environment": { "OPEN_COMPUTER_USE_DISABLE_MODERN_MCP": "" },
  "steps": [
    {
      "send": {"jsonrpc":"2.0","id":"d1","method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}},
      "expect": [
        {
          "match": {"id":"d1","result":{"resultType":"complete","ttlMs":0,"cacheScope":"private"}},
          "present": [["result","capabilities","tools"],["result","_meta","io.modelcontextprotocol/serverInfo","version"]],
          "absent": [["error"]]
        }
      ]
    }
  ]
}
```

- `name`: unique within the file; runners report failures under it.
- `spec`: the spec sections the expectation comes from, as `SE §N` (see "Spec references" below).
- `platforms`: which runners execute the case, `"swift"` and/or `"go"`. Defaults to `["swift","go"]`.
- `environment`: launch environment for the server, as string values. Defaults to `{}`. Runners start from an
  environment where `OPEN_COMPUTER_USE_DISABLE_MODERN_MCP` is empty, so the developer's shell cannot leak in.
- `steps`: run in order. Each step feeds its input to a fresh read loop and collects everything printed.

A step has exactly one of:

- `send`: a JSON object or array, serialized on one line, followed by `\n`.
- `raw`: a string written as-is. It may hold several lines or have no trailing newline.

`expect` lists one matcher per output line, in order. `[]` means the step must print nothing. Every output line must
end in `\n` and contain no other newline [SE §7]. A matcher may combine these keys:

- `match`: the output object must contain the expected value as a subset. Objects match when every expected key
  exists and its value matches recursively; extra keys are allowed. Arrays and scalars must be equal. Numbers compare
  by value, and booleans never equal numbers. `"id": null` requires the key to exist with value `null`.
- `equals`: a list of `{"path": [...], "value": <json>}`. The value at the path must equal `value` exactly, so
  `{"path":["result"],"value":{}}` requires an empty object, which subset matching cannot express.
- `present` / `absent`: lists of paths. A path is an array of object keys; keys may contain `.` and `/`, so dotted
  paths are not used. A key whose value is `null` counts as present.
- `passthrough: true`: the line must be the downstream server's own reply, byte for byte. The Swift runner compares it
  with the reply `StdioMCPServer.handle` returned for that step. The Go runner runs the same step again with
  `OPEN_COMPUTER_USE_DISABLE_MODERN_MCP=1` and requires identical output bytes.

## Rules for writing cases

- Never pin tool counts (Swift lists 11 tools, Go 9), instruction text or the build version.
- `tools/call` cases use the tool name `conformance_unknown_tool`. It runs no accessibility, AT-SPI or PowerShell work
  on any platform and always yields a result with `isError: true` (on macOS a locked-session error can come first; it
  is also `isError: true`).
- `MV` in descriptions means the modern request `_meta`:
  `{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}` [SE §4].
- Never change an expectation to match an implementation. If a case looks wrong, check it against the cited spec
  section first.

## Spec references

`SE §N` names a topic of MCP revision `2026-07-28`. Pages are relative to
`https://modelcontextprotocol.io/specification/2026-07-28/`; the schema is `schema/2026-07-28/schema.ts` in the
`modelcontextprotocol/modelcontextprotocol` repository.

| Ref | Topic | Source |
|---|---|---|
| SE §1 | Versioning, `-32022` UnsupportedProtocolVersionError, dual-era behaviour | `basic/versioning` |
| SE §2 | Changes from the previous revision (stateless requests, removed methods, `resultType`) | `changelog` |
| SE §3 | `server/discover` | `server/discover` |
| SE §4 | Per-request `_meta` keys; a missing required key is `-32602` | `basic/index`, `schema.ts` |
| SE §5 | `resultType` on every result | `basic/index`, `schema.ts` |
| SE §6 | `tools/list`, `tools/call`, `ttlMs` / `cacheScope`, cursors | `server/tools`, `utilities/caching`, pagination |
| SE §7 | stdio framing, notifications, cancellation, the `server/discover` probe and legacy fallback | `basic/transports/stdio` |
| SE §8 | Removed methods (`ping`, `logging/setLevel`) answered with `-32601` | `changelog`, `schema.ts` |
| SE §9 | Legacy `initialize` version negotiation | `https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle` |
| SE §12 | `subscriptions/listen`: acknowledgement, then a completion result | `basic/patterns/subscriptions` |
