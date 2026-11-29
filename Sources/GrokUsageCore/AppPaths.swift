import Foundation

/// Files under `~/.grok-usage`, or `GROK_USAGE_HOME` when that variable is set.
public struct AppPaths: Equatable, Sendable {
    public var root: URL

    public init(root: URL) {
        self.root = root
    }

    public var configFile: URL { root.appendingPathComponent("config.json") }
    public var credentialsFile: URL { root.appendingPathComponent("credentials.json") }
    public var cacheFile: URL { root.appendingPathComponent("cache.json") }
    public var probeDirectory: URL { root.appendingPathComponent("probe", isDirectory: true) }
    public var logFile: URL { root.appendingPathComponent("grok-usage.log") }

    public static func live(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AppPaths {
        if let override = environment["GROK_USAGE_HOME"], !override.isEmpty {
            return AppPaths(root: URL(fileURLWithPath: override, isDirectory: true))
        }
        return AppPaths(root: home.appendingPathComponent(".grok-usage", isDirectory: true))
    }
}
