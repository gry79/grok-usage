import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum AppCommand {
    case run
    case help

    static func parse(_ arguments: [String]) -> AppCommand {
        let flags = Set(arguments.dropFirst())
        if flags.contains("--help") || flags.contains("-h") { return .help }
        return .run
    }
}

@main
enum GrokUsageMain {
    static func main() {
        switch AppCommand.parse(CommandLine.arguments) {
        case .help:
            print(HelpText.text)
        case .run:
            #if canImport(AppKit)
            MainActor.assumeIsolated {
                MenuBarApp.start()
            }
            #else
            fputs(
                L.tr(
                    "Grok Usage is a macOS menu bar app. Build it on macOS with ./build.sh.",
                    comment: "Printed when the executable is started on a platform other than macOS."
                ) + "\n",
                stderr
            )
            exit(1)
            #endif
        }
    }
}
