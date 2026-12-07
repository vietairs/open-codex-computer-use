// Package layout facts shared by the npm build script and by external
// installers that read the published package.json. Kept free of side effects
// so it can be imported by tests and tooling without running a build.

export const APP_BUNDLE_NAME = "Open Computer Use.app";
export const APP_EXECUTABLE_NAME = "OpenComputerUse";

/** Native executable location inside the package for each supported os/cpu pair. */
export const RUNTIME_TARGETS = Object.freeze([
  {
    os: "darwin",
    cpu: "arm64",
    kind: "macos-app",
    executablePath: ["dist", APP_BUNDLE_NAME, "Contents", "MacOS", APP_EXECUTABLE_NAME],
  },
  {
    os: "darwin",
    cpu: "x64",
    kind: "macos-app",
    executablePath: ["dist", APP_BUNDLE_NAME, "Contents", "MacOS", APP_EXECUTABLE_NAME],
  },
  {
    os: "linux",
    cpu: "arm64",
    kind: "binary",
    buildArch: "arm64",
    executablePath: ["dist", "linux", "arm64", "open-computer-use"],
  },
  {
    os: "linux",
    cpu: "x64",
    kind: "binary",
    buildArch: "amd64",
    executablePath: ["dist", "linux", "amd64", "open-computer-use"],
  },
  {
    os: "win32",
    cpu: "arm64",
    kind: "binary",
    buildArch: "arm64",
    executablePath: ["dist", "windows", "arm64", "open-computer-use.exe"],
  },
  {
    os: "win32",
    cpu: "x64",
    kind: "binary",
    buildArch: "amd64",
    executablePath: ["dist", "windows", "amd64", "open-computer-use.exe"],
  },
]);

/**
 * Maps "<os>-<cpu>" to the package-relative native executable path, joined
 * with POSIX separators so the value is stable across build hosts.
 */
export function nativeTargetsMap(targets = RUNTIME_TARGETS) {
  return Object.fromEntries(
    targets.map((target) => [`${target.os}-${target.cpu}`, target.executablePath.join("/")]),
  );
}

/** The `files` list of every published meta package. */
export const META_PACKAGE_FILES = Object.freeze([
  ".agents/plugins/marketplace.json",
  "bin/",
  "dist/Open Computer Use.app/",
  "dist/linux/",
  "dist/windows/",
  "plugins/open-computer-use/.codex-plugin/",
  "plugins/open-computer-use/.mcp.json",
  "plugins/open-computer-use/assets/",
  "plugins/open-computer-use/scripts/",
  "skills/",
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
]);
