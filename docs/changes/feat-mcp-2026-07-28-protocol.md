# feat/mcp-2026-07-28-protocol

**Changed:** The macOS, Linux and Windows MCP servers serve protocol 2026-07-28 (stateless `server/discover`, `_meta` version per request, `resultType`, `ttlMs`/`cacheScope`, `-32022`) beside legacy `initialize`, through one adapter at each stdio edge. Legacy fixes: unknown or missing version answers `2025-11-25`, id-less messages get no reply, one `-32700` per malformed line, Go reads one message per line. Swift encodes the replies its adapter builds with sorted keys, so repeated `tools/list` and `server/discover` replies are byte-identical; downstream error replies pass through unchanged.

**Why:** Claude Code 2.1.292+ probes every stdio server with `server/discover`; serving it moves clients to the modern protocol without changing the tool code.

**Invariant:** The server answers `server/discover` only when every modern result is decorated; a decoration failure returns `-32603`. `initialize` is always legacy. The shared Go `mcp_era.go` stays byte-identical across modules (`scripts/ci.sh` cmp).

**Deferred:** Real-client checks passed on the macOS relay and a cold app agent. The Codex (C6) and Linux/Windows desktop (C9) checks were not run; the owner waived both in writing on 2026-12-08 before merge. Also deferred: CI steps for `GOOS=windows` vet and `gofmt`; shape check on modern `tools/list` results; no per-line length cap on stdin in either server (only the launching host can send it; not a regression). Rollback: `OPEN_COMPUTER_USE_DISABLE_MODERN_MCP=1`, or a hotfix that hard-disables the modern path.
