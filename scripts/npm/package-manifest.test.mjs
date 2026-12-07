import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { META_PACKAGE_FILES, RUNTIME_TARGETS, nativeTargetsMap } from "./package-manifest.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, "..", "..");

test("native target map names one executable per platform with POSIX separators", () => {
  const map = nativeTargetsMap();
  assert.equal(map["darwin-arm64"], "dist/Open Computer Use.app/Contents/MacOS/OpenComputerUse");
  assert.equal(map["linux-x64"], "dist/linux/amd64/open-computer-use");
  assert.equal(map["win32-arm64"], "dist/windows/arm64/open-computer-use.exe");
  assert.equal(Object.keys(map).length, 6);
  assert.equal(RUNTIME_TARGETS.length, 6);
});

test("meta package files keep every published entry and add the skills directory", () => {
  const previousFiles = [
    ".agents/plugins/marketplace.json",
    "bin/",
    "dist/Open Computer Use.app/",
    "dist/linux/",
    "dist/windows/",
    "plugins/open-computer-use/.codex-plugin/",
    "plugins/open-computer-use/.mcp.json",
    "plugins/open-computer-use/assets/",
    "plugins/open-computer-use/scripts/",
    "scripts/install-claude-mcp.sh",
    "scripts/install-gemini-mcp.sh",
    "scripts/install-config-helper.mjs",
    "scripts/ocu-config.mjs",
    "scripts/install-codex-mcp.sh",
    "scripts/install-opencode-mcp.sh",
    "scripts/install-codex-plugin.sh",
    "scripts/postinstall.mjs",
    "README.md",
    "LICENSE",
  ];
  assert.ok(META_PACKAGE_FILES.includes("skills/"));
  for (const entry of previousFiles) {
    assert.ok(META_PACKAGE_FILES.includes(entry), `missing ${entry}`);
  }
});

test("build script imports the shared target list and stages the skills directory", () => {
  const source = readFileSync(path.join(here, "build-packages.mjs"), "utf8");
  assert.ok(!source.includes("const runtimeTargets = ["), "runtime targets are still declared inline");
  assert.ok(source.includes("RUNTIME_TARGETS"));
  assert.ok(source.includes('cpSync(path.join(repoRoot, "skills"'));
});

test("installation guide warns against upstream installers after a hak install", () => {
  const guide = readFileSync(path.join(repoRoot, "skills", "open-computer-use", "references", "installation.md"), "utf8");
  const line = guide.split("\n").find((candidate) => candidate.startsWith("If hak installed the `open-computer-use` plugin"));
  assert.ok(line, "warning line is missing");
  assert.ok(line.includes("install-claude-mcp"));
  assert.ok(line.includes("install-codex-plugin"));
});
