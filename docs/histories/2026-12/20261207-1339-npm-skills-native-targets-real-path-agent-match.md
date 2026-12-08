## [2026-12-07 13:39] | Task: ship skills in the npm package, publish native targets, warn about upstream installers, match agent bundles by real path

### 🤖 Execution Context
* **Agent ID**: `fullstack-developer`
* **Base Model**: `claude-opus-5-5`
* **Runtime**: `Claude Code`

### 📥 User Query
> Let an external installer (hak) install the Open Computer Use plugin from the published npm package: the package must carry the skill and say where each native executable lives, the skill must tell agents not to run the upstream installers after such an install, and an agent launched through a symlinked path must still be recognized as the current agent.

### 🛠 Changes Overview
**Scope:** `scripts/npm`, `skills/open-computer-use`, `packages/OpenComputerUseKit`, `apps/OpenComputerUse`, `scripts/ci.sh`

**Key Actions:**
- **Shared package manifest**: moved the runtime target list and the meta package `files` list into the side-effect-free `scripts/npm/package-manifest.mjs`; the build imports them. The `files` list gains `skills/`, the build copies `skills/open-computer-use` into the package, and `package.json` gains `openComputerUse.nativeTargets` (`<os>-<cpu>` to the package-relative executable path, POSIX separators).
- **Installer warning**: `skills/open-computer-use/references/installation.md` now tells agents not to run `install-claude-mcp` or `install-codex-plugin` when hak installed the plugin, and to run `hak update` instead.
- **Real-path agent match**: new `AgentBundlePathMatch.sameBundle` resolves symlinks and standardizes both paths; `MacOSAppAgentProxy.isCurrentAgent` uses it instead of a string compare.
- **Tests and CI**: new `scripts/npm/package-manifest.test.mjs` (target map, files list, build source check, warning line), new `AgentBundlePathMatchTests`, the launcher packaging test fixture now copies `skills/`, and `scripts/ci.sh` runs the new Node test.

### 🧠 Design Intent (Why)
An external installer must read the skill and the native executable layout from the package it resolved, without duplicating the build's target table. The upstream installers would add a duplicate MCP server or remove MCP tables after such an install, so the skill warns against them. Comparing bundle paths as plain strings made two spellings of one bundle (symlinked versus real install directory) restart each other's agent.

### 📁 Files Modified
- `scripts/npm/package-manifest.mjs`
- `scripts/npm/package-manifest.test.mjs`
- `scripts/npm/build-packages.mjs`
- `scripts/ocu-config.test.mjs`
- `scripts/ci.sh`
- `skills/open-computer-use/references/installation.md`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/AgentBundlePathMatch.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/AgentBundlePathMatchTests.swift`
- `apps/OpenComputerUse/Sources/OpenComputerUse/MacOSAppAgentProxy.swift`
