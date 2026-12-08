import Foundation

/// Decides whether the bundle path an app agent reports names the bundle a proxy expects.
///
/// A plain string compare treats two spellings of one bundle as different agents, for
/// example when one side launched it through a symlinked install directory. Both sides
/// are resolved through symlinks and standardized before comparing.
public enum AgentBundlePathMatch {
    /// True when `reportedPath` and `expected` name the same bundle after resolving symlinks and standardizing.
    public static func sameBundle(reportedPath: String, expected: URL) -> Bool {
        let reported = URL(fileURLWithPath: reportedPath).resolvingSymlinksInPath().standardizedFileURL.path
        let wanted = expected.resolvingSymlinksInPath().standardizedFileURL.path
        return reported == wanted
    }
}
