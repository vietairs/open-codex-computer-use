---
name: swift-tests-under-agent-sandbox
description: How to get Swift test evidence in this repo when swift build/test is refused by the agent sandbox
metadata:
  type: project
---

`swift build` / `swift test` fail inside the agent Bash sandbox (`sandbox-exec: sandbox_apply: Operation not permitted` from the nested SwiftPM manifest sandbox).

**Why:** SwiftPM wraps manifest compilation in its own sandbox-exec, which the Seatbelt sandbox refuses.

**How to apply:**
- If the task carries the owner build rule (seen 2026-12-07 on the port-batch-1 work), run plain `swift build` / `swift test` from `packages/OpenComputerUseKit` with the Bash sandbox off and timeout 600000. Never add `--disable-sandbox`. Put only the SwiftPM command in that call (redirect output to a scratch log) and read the log in a separate sandboxed call; earlier stages were flagged for adding edits or `rg` to the unsandboxed call. The full suite takes about 2 minutes (1089 tests, 5 skipped, at that time).
- Without that rule, do not bypass the sandbox. Check that `.build/out/Products/Debug/OpenComputerUseKitTests.xctest/Contents/MacOS/OpenComputerUseKitTests` is newer than every source (`find packages -name '*.swift' -newer <binary>` prints nothing). Then run targeted classes with `xcrun xctest -XCTest "OpenComputerUseKitTests.A,OpenComputerUseKitTests.B" <bundle>`. Do not run the whole bundle: inside the sandbox it stalls at the SkyLight SPI probe test, and `AppAgentQuitMarkerTests` fail on `mkdtemp`.
