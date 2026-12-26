#if !APP_STORE   // the App Store edition has no afm command
import Foundation

/// The stable `~/.local/bin/afm` link to the CLI inside the app bundle.
public enum CLILink {
    /// Honors $HOME so linking can be exercised against a sandbox home.
    static var home: String { ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory() }

    public static var path: String { home + "/.local/bin/afm" }

    /// True for an app in /Applications or ~/Applications. Only those copies relink afm on launch,
    /// so a test or downloaded copy opened elsewhere can't take it over.
    public static func isInstalledApp(_ bundle: URL) -> Bool {
        let p = bundle.resolvingSymlinksInPath().standardizedFileURL.path
        let roots = ["/Applications", URL(fileURLWithPath: home + "/Applications").resolvingSymlinksInPath().path]
        return bundle.pathExtension == "app" && roots.contains { p.hasPrefix($0 + "/") }
    }

    /// Points ~/.local/bin/afm at `binary` (the copy inside the app bundle).
    public static func link(to binary: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let current = try? fm.destinationOfSymbolicLink(atPath: path)
        if current == binary { return }
        if current != nil || fm.fileExists(atPath: path) { try fm.removeItem(atPath: path) }
        try fm.createSymbolicLink(atPath: path, withDestinationPath: binary)
    }

    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

/// How to register the MCP server with an MCP client. AFM Studio only shows these; it never edits another app's settings.
public enum MCPSetup {
    public static func claudeCodeCommand(cli: String) -> String { "claude mcp add --scope user afm -- \(CLILink.shellQuote(cli)) mcp" }
    public static func clientJSON(cli: String) -> String {
        JSONSchemaConverter.jsonText(["mcpServers": ["afm": ["command": cli, "args": ["mcp"]]]])
    }
}
#endif
