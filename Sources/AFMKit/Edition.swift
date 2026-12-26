/// Which AFM Studio this is. `scripts/build-appstore.sh` sets APP_STORE for the sandboxed Mac App Store
/// edition, which has no afm command, MCP server or GitHub update check, and can read only files you pick.
public enum Edition {
    #if APP_STORE
    public static let isAppStore = true
    #else
    public static let isAppStore = false
    #endif
}
